-- Additive upgrade. Existing payments, lines and frozen closing reports are preserved.
lock table public.caisse_orders,public.caisse_order_lines,public.caisse_payments in share row exclusive mode;
create temporary table caisse_v4_before on commit drop as select
 (select md5(coalesce(jsonb_agg(to_jsonb(p) order by id)::text,'')) from public.caisse_payments p) payments,
 (select md5(coalesce(jsonb_agg(to_jsonb(c) order by service_id)::text,'')) from public.caisse_service_closures c) closures;
alter table public.caisse_orders add column tip_cents integer not null default 0 check(tip_cents between 0 and 1000000000),add column closed_at timestamptz,add column closed_by uuid references auth.users(id);
alter table public.caisse_order_lines alter column product_id drop not null;
alter table public.caisse_order_lines add column line_kind text not null default 'catalog' check(line_kind in('catalog','free'));
alter table public.caisse_order_lines drop constraint caisse_order_lines_accounting_group_check;
alter table public.caisse_order_lines add constraint caisse_order_lines_accounting_group_check check(accounting_group in('food','non_alcohol','alcohol','other'));
create or replace function caisse_private.snapshot_line_classification() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='UPDATE' and new.product_id is distinct from old.product_id then new.category_snapshot:=null;new.reporting_kind:=null;end if;
 if new.product_id is null then new.line_kind:='free';new.category_snapshot:='custom';new.reporting_kind:='other';return new;end if;
 select coalesce(new.category_snapshot,p.category),coalesce(new.reporting_kind,case when p.reporting_kind<>'other' then p.reporting_kind when p.category='cocktails' then 'cocktail' else 'other' end) into new.category_snapshot,new.reporting_kind from public.caisse_products p where p.id=new.product_id;return new;
end $$;
alter table public.caisse_order_lines add constraint caisse_line_kind_product check((line_kind='free')=(product_id is null));

create table public.caisse_table_order(service_id uuid primary key references public.caisse_services(id),table_ids uuid[] not null default '{}',version integer not null default 1,updated_at timestamptz not null default now());
alter table public.caisse_table_order enable row level security;
revoke all on public.caisse_table_order from public,anon,authenticated;
grant select on public.caisse_table_order to anon,authenticated;
create policy caisse_read on public.caisse_table_order for select to anon,authenticated using((select caisse_private.my_role()) is not null);
alter publication supabase_realtime add table public.caisse_table_order;
insert into public.caisse_table_order(service_id,table_ids) select service_id,array_agg(id order by label,id) from public.caisse_tables where service_id is not null and active and coalesce(external_table_id,'') not like 'dipsy-tables:%' group by service_id;
create function caisse_private.append_table_order() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.service_id is not null and new.active and coalesce(new.external_table_id,'') not like 'dipsy-tables:%' then
  insert into public.caisse_table_order(service_id,table_ids) values(new.service_id,array[new.id]) on conflict(service_id) do update set table_ids=case when new.id=any(caisse_table_order.table_ids) then caisse_table_order.table_ids else caisse_table_order.table_ids||new.id end,version=caisse_table_order.version+1,updated_at=now();
 end if;return null;
end $$;
revoke all on function caisse_private.append_table_order() from public,anon,authenticated;
create trigger caisse_append_table_order after insert on public.caisse_tables for each row execute function caisse_private.append_table_order();

create function caisse_private.order_target(oid uuid) returns bigint language sql stable set search_path='' as $$select coalesce((select sum(total_cents) from public.caisse_order_lines where order_id=oid),0)+coalesce((select tip_cents from public.caisse_orders where id=oid),0)$$;
revoke all on function caisse_private.order_target(uuid) from public,anon,authenticated;
create function caisse_private.guard_final_ticket() returns trigger language plpgsql security definer set search_path='' as $$
declare oid uuid;metadata_only boolean:=false;begin
 if tg_table_name='caisse_orders' then
  if tg_op='UPDATE' and old.closed_at is not null then
   metadata_only:=new.reservation_id is not null and (to_jsonb(new)-array['table_id','label','reservation_visit_date','version','updated_at'])=(to_jsonb(old)-array['table_id','label','reservation_visit_date','version','updated_at']);
   if not metadata_only then raise exception 'ORDER_CLOSED';end if;
  elsif tg_op='DELETE' and old.closed_at is not null then raise exception 'ORDER_CLOSED';end if;
 else
  oid:=case when tg_op='DELETE' then old.order_id else new.order_id end;
  if exists(select 1 from public.caisse_orders where id=oid and closed_at is not null) then raise exception 'ORDER_CLOSED';end if;
  if tg_op='UPDATE' and new.order_id<>old.order_id and exists(select 1 from public.caisse_orders where id=old.order_id and closed_at is not null) then raise exception 'ORDER_CLOSED';end if;
 end if;
 if tg_op='DELETE' then return old;else return new;end if;
end $$;
revoke all on function caisse_private.guard_final_ticket() from public,anon,authenticated;
create trigger caisse_final_ticket before update or delete on public.caisse_orders for each row execute function caisse_private.guard_final_ticket();
create trigger caisse_final_ticket before insert or update or delete on public.caisse_order_lines for each row execute function caisse_private.guard_final_ticket();
create trigger caisse_final_ticket before insert on public.caisse_payments for each row execute function caisse_private.guard_final_ticket();
create trigger caisse_final_ticket before insert on public.caisse_payment_reversals for each row execute function caisse_private.guard_final_ticket();

alter function caisse_private.cash_service_report(uuid) rename to cash_service_report_before_editable;
revoke all on function caisse_private.cash_service_report_before_editable(uuid) from public,anon,authenticated;
create function caisse_private.cash_service_report(sid uuid) returns jsonb language sql stable security definer set search_path='' as $$
 with r as(select caisse_private.cash_service_report_before_editable(sid) b),t as(select coalesce(sum(tip_cents) filter(where status='paid'),0) tips from public.caisse_orders where service_id=sid)
 select jsonb_set(b||jsonb_build_object('schema_version',2),'{summary}',b->'summary'||jsonb_build_object('tips',tips,'tips_requested',tips,'receipts',coalesce((b#>>'{summary,card}')::bigint,0)+coalesce((b#>>'{summary,cash}')::bigint,0),'target',(b#>>'{summary,gross}')::bigint+tips)) from r,t
$$;
revoke all on function caisse_private.cash_service_report(uuid) from public,anon,authenticated;

-- Keep payment corrections append-only, while taking the separate tip into account.
do $$declare definition text;anchor text:='select coalesce(sum(total_cents),0) into total from public.caisse_order_lines where order_id=entity;';begin
 select pg_get_functiondef('caisse_private.professional_operation(jsonb,uuid)'::regprocedure) into definition;
 if position(anchor in definition)=0 then raise exception 'CORRECTION_TOTAL_ANCHOR_MISSING';end if;
 execute replace(definition,anchor,'total:=caisse_private.order_target(entity);');
end $$;

create function caisse_private.apply_service_v4(op jsonb,requested_service uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=coalesce(auth.uid(),caisse_private.public_actor());role_name text:=caisse_private.my_role();
 opid uuid:=(op->>'id')::uuid;entity uuid:=(op->>'entityId')::uuid;k text:=op->>'kind';p jsonb:=op->'payload';expected integer:=(op->>'baseVersion')::integer;
 prior public.caisse_operations;parent public.caisse_operations;dep jsonb;o public.caisse_orders;s public.caisse_services;t public.caisse_tables;x public.caisse_table_sessions;
 ord public.caisse_table_order;ids uuid[];allids uuid[];ln jsonb;oldline public.caisse_order_lines;prod public.caisse_products;pid uuid;lid uuid;tid uuid;sid uuid;tip integer;
 total bigint;paid bigint;added bigint;pay jsonb;result_value jsonb;before_value jsonb;after_value jsonb;report_value jsonb;st text;previous_context text:=current_setting('caisse.service_id',true);
begin
 if actor is null or role_name is null then raise exception 'ACCESS_DENIED' using errcode='42501';end if;
 if opid is null or entity is null or k is null or p is null or expected is null then raise exception 'INVALID_OPERATION';end if;
 perform pg_advisory_xact_lock(hashtextextended(opid::text,0));select * into prior from public.caisse_operations where id=opid;
 if found then
  if prior.actor_id<>actor or prior.body<>op then raise exception 'IDEMPOTENCY_KEY_REUSED';end if;
  if requested_service is not null and prior.service_id is not null and prior.service_id<>requested_service then raise exception 'SERVICE_MISMATCH';end if;return prior.result;
 end if;
 if op?'dependsOn' then
  if jsonb_typeof(op->'dependsOn')<>'array' or jsonb_array_length(op->'dependsOn')>120 then raise exception 'INVALID_DEPENDENCY';end if;
  for dep in select value from jsonb_array_elements(op->'dependsOn') loop
   select * into parent from public.caisse_operations where id=(dep#>>'{}')::uuid;
   if parent.id is null then raise exception 'DEPENDENCY_PENDING';end if;
   if parent.actor_id<>actor or coalesce(parent.body->>'deviceId','')<>coalesce(op->>'deviceId','') then raise exception 'INVALID_DEPENDENCY';end if;
   if parent.body->>'entityId'=op->>'entityId' and (parent.body->>'kind' in('save_order','pay','correct_line') and k in('save_order','pay','correct_line','close_order') or parent.body->>'kind'='reorder_tables' and k='reorder_tables') and expected is distinct from (parent.result->>'version')::integer then raise exception 'VERSION_CONFLICT';end if;
  end loop;
 end if;
 if k not in('save_order','pay','correct_line','close_order','reorder_tables','close_service') then
  if k in('transfer_items','transfer_order','merge_order') and exists(select 1 from public.caisse_orders where id=entity and tip_cents<>0) then raise exception 'TIP_TRANSFER_REQUIRES_REVIEW';end if;
  return caisse_private.apply_cash_service_operation(op,requested_service);
 end if;
 if k in('reorder_tables','close_service') then sid:=entity;else select * into o from public.caisse_orders where id=entity;sid:=coalesce(o.service_id,requested_service,nullif(p->>'service_id','')::uuid);end if;
 if sid is null then raise exception 'SERVICE_REQUIRED';end if;
 if requested_service is not null and requested_service<>sid or nullif(p->>'service_id','') is not null and (p->>'service_id')::uuid<>sid then raise exception 'SERVICE_MISMATCH';end if;
 perform pg_advisory_xact_lock(hashtextextended(sid::text,22));select * into s from public.caisse_services where id=sid for update;
 if s.id is null then raise exception 'SERVICE_NOT_FOUND';end if;if s.status<>'open' then raise exception 'SERVICE_CLOSED';end if;
 perform set_config('caisse.service_id',sid::text,true);
 if k='reorder_tables' then
  if role_name<>'admin' then raise exception 'ADMIN_REQUIRED';end if;
  if jsonb_typeof(p->'table_ids') is distinct from 'array' then raise exception 'INVALID_TABLE_ORDER';end if;
  select coalesce(array_agg((v#>>'{}')::uuid order by n),'{}'::uuid[]) into ids from jsonb_array_elements(p->'table_ids') with ordinality a(v,n);
  select coalesce(array_agg(id order by id),'{}'::uuid[]) into allids from public.caisse_tables where service_id=sid and active and coalesce(external_table_id,'') not like 'dipsy-tables:%';
  if cardinality(ids)<>(select count(distinct v) from unnest(ids)v) or (select array_agg(v order by v) from unnest(ids)v) is distinct from (select array_agg(v order by v) from unnest(allids)v) then raise exception 'TABLE_LIST_CHANGED';end if;
  select * into ord from public.caisse_table_order where service_id=sid for update;if coalesce(ord.version,0)<>expected then raise exception 'VERSION_CONFLICT';end if;
  before_value:=to_jsonb(ord);insert into public.caisse_table_order(service_id,table_ids) values(sid,ids) on conflict(service_id) do update set table_ids=excluded.table_ids,version=caisse_table_order.version+1,updated_at=now();
  select to_jsonb(z) into after_value from public.caisse_table_order z where service_id=sid;result_value:=jsonb_build_object('id',sid,'version',after_value->'version');
 elsif k='close_service' then
  if role_name<>'admin' then raise exception 'ADMIN_REQUIRED';end if;if s.version<>expected then raise exception 'VERSION_CONFLICT';end if;
  if lower(trim(coalesce(p->>'confirmation',''))) not in('clôturer','cloturer') then raise exception 'SERVICE_CONFIRMATION_REQUIRED';end if;
  if exists(select 1 from public.caisse_orders z where service_id=sid and status<>'cancelled' and caisse_private.order_target(z.id)<>(select coalesce(sum(amount_cents),0) from caisse_private.cash_payments() where order_id=z.id)) then raise exception 'SERVICE_HAS_OPEN_ORDERS';end if;
  before_value:=to_jsonb(s);
  update public.caisse_orders set status='paid',closed_at=now(),closed_by=actor,version=version+1,updated_at=now() where service_id=sid and status<>'cancelled' and closed_at is null;
  if p?'initial_float_cents' then update public.caisse_services set initial_float_cents=nullif(p->>'initial_float_cents','')::integer where id=sid;end if;
  report_value:=caisse_private.cash_service_report(sid);
  report_value:=report_value||jsonb_build_object('cash_control',jsonb_build_object('initial_float_cents',s.initial_float_cents,'cash_received_cents',(report_value#>>'{summary,cash}')::bigint,'expected_cents',case when s.initial_float_cents is null then null else s.initial_float_cents+(report_value#>>'{summary,cash}')::bigint end,'counted_cents',nullif(p->>'counted_cash_cents','')::integer,'difference_cents',case when s.initial_float_cents is null or nullif(p->>'counted_cash_cents','') is null then null else (p->>'counted_cash_cents')::integer-s.initial_float_cents-(report_value#>>'{summary,cash}')::bigint end));
  if nullif(p->>'counted_cash_cents','') is not null and (p->>'counted_cash_cents')::bigint not between 0 and 1000000000 then raise exception 'INVALID_CASH_COUNT';end if;
  report_value:=jsonb_set(report_value,'{service}',to_jsonb(s)||jsonb_build_object('status','closed','closed_at',now(),'closed_by',actor,'version',s.version+1));
  insert into public.caisse_service_closures(service_id,operation_id,report,sha256,closed_by) values(sid,opid,report_value,encode(sha256(convert_to(report_value::text,'UTF8')),'hex'),actor);
  update public.caisse_services set status='closed',closed_at=now(),closed_by=actor,version=version+1 where id=sid returning * into s;
  after_value:=jsonb_build_object('report_sha256',encode(sha256(convert_to(report_value::text,'UTF8')),'hex'),'summary',report_value->'summary');result_value:=jsonb_build_object('id',sid,'version',s.version);
 else
  perform pg_advisory_xact_lock(hashtextextended(entity::text,1));select * into o from public.caisse_orders where id=entity for update;
  if o.id is null and(k<>'save_order' or expected<>0) then raise exception 'ORDER_NOT_FOUND';end if;
  if o.id is not null and o.version<>expected then raise exception 'VERSION_CONFLICT';end if;
  if o.closed_at is not null then raise exception 'ORDER_CLOSED';end if;if o.status='cancelled' then raise exception 'ORDER_LOCKED';end if;
  if o.reservation_id is not null and not caisse_private.bridge_member() then raise exception 'BRIDGE_AUTH_REQUIRED';end if;
  before_value:=jsonb_build_object('order',to_jsonb(o),'lines',(select coalesce(jsonb_agg(l),'[]') from public.caisse_order_lines l where order_id=entity),'payments',(select coalesce(jsonb_agg(z),'[]') from caisse_private.cash_payments() z where order_id=entity));
  if k='save_order' then
   tid:=nullif(p->>'table_id','')::uuid;if o.legacy_table_id=tid then tid:=o.table_id;end if;
   if o.id is not null and o.table_id is distinct from tid and exists(select 1 from public.caisse_table_sessions where order_id=entity) then raise exception 'TABLE_ORDER_MOVE_BLOCKED';end if;
   if o.reservation_id is not null and (tid is distinct from o.table_id or nullif(p->>'client_id','')::uuid is distinct from o.client_id or coalesce(p->>'label','')<>o.label) then raise exception 'RESERVATION_USE_BRIDGE';end if;
   if o.reservation_id is null and exists(select 1 from public.caisse_clients where id=nullif(p->>'client_id','')::uuid and reservation_id is not null) then raise exception 'RESERVATION_USE_BRIDGE';end if;
   if tid is not null then
    perform pg_advisory_xact_lock(hashtextextended(tid::text,9));select * into t from public.caisse_tables where id=tid;
    if t.id is null then raise exception 'TABLE_NOT_FOUND';end if;if not t.active or o.reservation_id is null and t.service_id is distinct from sid then raise exception 'SERVICE_TABLE_MISMATCH';end if;
    if o.reservation_id is null and coalesce(t.external_table_id,'') like 'dipsy-tables:%' then raise exception 'RESERVATION_USE_BRIDGE';end if;
    if o.id is null and exists(select 1 from public.caisse_table_sessions where table_id=tid and released_at is null) then raise exception 'TABLE_BUSY';end if;
   end if;
   if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines')>100 then raise exception 'INVALID_LINE';end if;
   if (select count(*) from jsonb_array_elements(p->'lines'))<>(select count(distinct v->>'id') from jsonb_array_elements(p->'lines')v) then raise exception 'DUPLICATE_LINE';end if;
   tip:=coalesce((p->>'tip_cents')::integer,o.tip_cents,0);if tip not between 0 and 1000000000 then raise exception 'INVALID_TIP';end if;
   if coalesce(p->>'status','open') not in('open','due') then raise exception 'INVALID_STATUS';end if;
   if o.id is null then insert into public.caisse_orders(id,table_id,client_id,label,status,created_by,service_id,tip_cents) values(entity,tid,nullif(p->>'client_id','')::uuid,coalesce(p->>'label',''),'open',actor,sid,tip);
   else update public.caisse_orders set client_id=nullif(p->>'client_id','')::uuid,label=coalesce(p->>'label',''),tip_cents=tip,version=version+1,updated_at=now() where id=entity;end if;
   for ln in select value from jsonb_array_elements(p->'lines') loop
    lid:=(ln->>'id')::uuid;pid:=nullif(ln->>'product_id','')::uuid;select * into oldline from public.caisse_order_lines where id=lid;
    if oldline.id is not null and oldline.order_id<>entity then raise exception 'INVALID_LINE';end if;
    if oldline.id is not null and oldline.product_id is distinct from pid then raise exception 'LINE_PRODUCT_CHANGED';end if;
    if pid is null then
     if length(trim(coalesce(ln->>'name',''))) not between 1 and 120 or coalesce((ln->>'unit_price_cents')::integer,0) not between 1 and 1000000 or coalesce((ln->>'vat_bps')::integer,-1) not between 0 and 10000 then raise exception 'INVALID_LINE';end if;
     insert into public.caisse_order_lines(id,order_id,product_id,line_kind,name,reference,quantity,unit_price_cents,vat_bps,accounting_group) values(lid,entity,null,'free',trim(ln->>'name'),coalesce(ln->>'reference',''),(ln->>'quantity')::integer,(ln->>'unit_price_cents')::integer,(ln->>'vat_bps')::integer,coalesce(ln->>'accounting_group','other')) on conflict(id) do update set name=excluded.name,reference=excluded.reference,quantity=excluded.quantity,unit_price_cents=excluded.unit_price_cents,vat_bps=excluded.vat_bps,accounting_group=excluded.accounting_group;
    elsif oldline.id is null then
     select * into prod from public.caisse_products where id=pid and active;if prod.id is null then raise exception 'PRODUCT_UNAVAILABLE';end if;
     insert into public.caisse_order_lines(id,order_id,product_id,name,reference,quantity,unit_price_cents,vat_bps,accounting_group) values(lid,entity,pid,prod.name,prod.reference,(ln->>'quantity')::integer,prod.price_cents,prod.vat_bps,prod.accounting_group);
    else update public.caisse_order_lines set quantity=(ln->>'quantity')::integer where id=lid;end if;
   end loop;
   delete from public.caisse_order_lines where order_id=entity and id not in(select (v->>'id')::uuid from jsonb_array_elements(p->'lines')v);
  elsif k='correct_line' then
   if role_name<>'admin' then raise exception 'ADMIN_REQUIRED';end if;
   select * into oldline from public.caisse_order_lines where id=(p->>'line_id')::uuid and order_id=entity;if oldline.id is null then raise exception 'LINE_NOT_FOUND';end if;
   pid:=nullif(p->>'product_id','')::uuid;if pid is not null and not exists(select 1 from public.caisse_products where id=pid and(active or id=oldline.product_id)) then raise exception 'PRODUCT_UNAVAILABLE';end if;
   if length(trim(coalesce(p->>'name',''))) not between 1 and 120 then raise exception 'INVALID_LINE';end if;
   update public.caisse_order_lines set product_id=pid,line_kind=case when pid is null then 'free' else 'catalog' end,name=trim(p->>'name'),reference=coalesce(p->>'reference',oldline.reference),quantity=(p->>'quantity')::integer,unit_price_cents=(p->>'unit_price_cents')::integer,vat_bps=coalesce((p->>'vat_bps')::integer,oldline.vat_bps),accounting_group=coalesce(p->>'accounting_group',oldline.accounting_group) where id=oldline.id;
   update public.caisse_orders set version=version+1,updated_at=now() where id=entity;
  elsif k='pay' then
   total:=caisse_private.order_target(entity);select coalesce(sum(amount_cents),0) into paid from caisse_private.cash_payments() where order_id=entity;
   if jsonb_typeof(p->'payments') is distinct from 'array' or jsonb_array_length(p->'payments') not between 1 and 2 then raise exception 'INVALID_PAYMENT';end if;
   select sum((v->>'amount_cents')::bigint) into added from jsonb_array_elements(p->'payments')v;if added is null or added<=0 or added>total-paid then raise exception 'PAYMENT_EXCEEDS_BALANCE';end if;
   for pay in select value from jsonb_array_elements(p->'payments') loop insert into public.caisse_payments(id,order_id,operation_id,method,amount_cents,created_by,service_id) values((pay->>'id')::uuid,entity,opid,pay->>'method',(pay->>'amount_cents')::integer,actor,sid);end loop;
   update public.caisse_orders set version=version+1,updated_at=now() where id=entity;
  elsif k='close_order' then
   total:=caisse_private.order_target(entity);select coalesce(sum(amount_cents),0) into paid from caisse_private.cash_payments() where order_id=entity;
   if paid<>total then raise exception 'ORDER_NOT_BALANCED';end if;
   update public.caisse_orders set closed_at=now(),closed_by=actor,status='paid',version=version+1,updated_at=now() where id=entity;
  end if;
  if k<>'close_order' then
   total:=caisse_private.order_target(entity);select coalesce(sum(amount_cents),0) into paid from caisse_private.cash_payments() where order_id=entity;
   st:=case when total=paid and total>0 then 'paid' when paid>0 then 'due' else coalesce(p->>'status',case when o.status='due' then 'due' else 'open' end) end;
   update public.caisse_orders set status=st where id=entity;
   if k='save_order' and tid is not null and o.reservation_id is null then
    select * into x from public.caisse_table_sessions where order_id=entity;
    if x.id is null then insert into public.caisse_table_sessions(table_id,order_id,created_by,service_id,launched_at) values(tid,entity,actor,sid,case when st='due' then now() else null end);
    elsif o.status='paid' and st<>'paid' and x.released_at is not null and not coalesce(t.manual_occupied,false) and(t.occupancy_marked_at is null or t.occupancy_marked_at<=x.released_at) and not exists(select 1 from public.caisse_table_sessions where table_id=tid and released_at is null) then update public.caisse_table_sessions set released_at=null,version=version+1,updated_at=now() where id=x.id;end if;
   end if;
  end if;
  select jsonb_build_object('order',to_jsonb(z),'lines',(select coalesce(jsonb_agg(l),'[]') from public.caisse_order_lines l where order_id=entity),'payments',(select coalesce(jsonb_agg(q),'[]') from caisse_private.cash_payments()q where order_id=entity),'terminal_confirmation',p->'terminal_confirmation') into after_value from public.caisse_orders z where id=entity;
  result_value:=jsonb_build_object('id',entity,'version',after_value#>'{order,version}');
 end if;
 insert into public.caisse_operations(id,actor_id,body,result,service_id) values(opid,actor,op,result_value,sid);
 insert into public.caisse_events(operation_id,order_id,actor_id,kind,service_id,before_state,after_state) values(opid,case when k in('reorder_tables','close_service') then null else entity end,actor,k,sid,before_value,after_value);
 perform set_config('caisse.service_id',coalesce(previous_context,''),true);return result_value;
end $$;
revoke all on function caisse_private.apply_service_v4(jsonb,uuid) from public;
grant execute on function caisse_private.apply_service_v4(jsonb,uuid) to anon,authenticated;
create or replace function public.caisse_apply_service_operation(op jsonb,service_id uuid) returns jsonb language sql security invoker set search_path='' as $$select caisse_private.apply_service_v4(op,service_id)$$;
create or replace function public.caisse_apply_operation(op jsonb) returns jsonb language sql security invoker set search_path='' as $$select caisse_private.apply_service_v4(op,null)$$;
do $$declare definition text;begin
 select pg_get_functiondef('public.caisse_snapshot()'::regprocedure) into definition;
 if position('''schema_version'',3,' in definition)=0 then raise exception 'SNAPSHOT_V4_ANCHOR_MISSING';end if;
 execute replace(definition,'''schema_version'',3,','''schema_version'',4,''table_order'',(select coalesce(jsonb_agg(z),''[]'') from public.caisse_table_order z),');
 if (select payments from caisse_v4_before) is distinct from(select md5(coalesce(jsonb_agg(to_jsonb(p) order by id)::text,'')) from public.caisse_payments p) or (select closures from caisse_v4_before) is distinct from(select md5(coalesce(jsonb_agg(to_jsonb(c) order by service_id)::text,'')) from public.caisse_service_closures c) then raise exception 'HISTORICAL_FINANCES_CHANGED';end if;
end $$;
