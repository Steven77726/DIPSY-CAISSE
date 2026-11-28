-- Additive operations only: historical payments and closed-service reports remain untouched.
lock table public.caisse_orders,public.caisse_order_lines,public.caisse_payments,public.caisse_services in share row exclusive mode;
create temporary table caisse_professional_before on commit drop as select
 (select md5(coalesce(jsonb_agg(to_jsonb(p) order by id)::text,'')) from public.caisse_payments p) payments,
 (select md5(coalesce(jsonb_agg(to_jsonb(o) order by id)::text,'')) from public.caisse_orders o) orders,
 (select md5(coalesce(jsonb_agg(to_jsonb(l) order by id)::text,'')) from public.caisse_order_lines l) lines,
 (select md5(coalesce(jsonb_agg(to_jsonb(c) order by service_id)::text,'')) from public.caisse_service_closures c) closures;
alter table public.caisse_services add column initial_float_cents integer check(initial_float_cents between 0 and 1000000000);
alter table public.caisse_orders add column transferred_to uuid;
alter table public.caisse_orders add constraint caisse_transfer_service_destination foreign key(transferred_to,service_id) references public.caisse_orders(id,service_id) deferrable initially deferred;
create index caisse_orders_transfer_service_idx on public.caisse_orders(transferred_to,service_id);
alter table public.caisse_products add column reporting_kind text not null default 'other' check(reporting_kind in('other','menu','cocktail','bottle'));
alter table public.caisse_order_lines add column category_snapshot text;
alter table public.caisse_order_lines add column reporting_kind text;
create table public.caisse_payment_reversals(
 id uuid primary key, payment_id uuid not null unique references public.caisse_payments(id),
 replacement_id uuid unique references public.caisse_payments(id) deferrable initially deferred,
 order_id uuid not null,service_id uuid not null,
 operation_id uuid not null unique references public.caisse_operations(id) deferrable initially deferred,
 reason text not null check(length(trim(reason)) between 3 and 500),
 created_by uuid not null references auth.users(id),created_at timestamptz not null default now(),
 foreign key(order_id,service_id) references public.caisse_orders(id,service_id)
);
create index caisse_reversals_order_service_idx on public.caisse_payment_reversals(order_id,service_id);
create index caisse_reversals_service_idx on public.caisse_payment_reversals(service_id);
create index caisse_reversals_actor_idx on public.caisse_payment_reversals(created_by);
alter table public.caisse_payment_reversals enable row level security;
revoke all on public.caisse_payment_reversals from public,anon,authenticated;
grant select on public.caisse_payment_reversals to anon,authenticated;
create policy caisse_read on public.caisse_payment_reversals for select to anon,authenticated using((select caisse_private.my_role()) is not null);
alter publication supabase_realtime add table public.caisse_payment_reversals;
create function caisse_private.cash_payments() returns setof public.caisse_payments language sql stable security invoker set search_path='' as $$
 select p.* from public.caisse_payments p where not exists(select 1 from public.caisse_payment_reversals r where r.payment_id=p.id)
$$;
revoke all on function caisse_private.cash_payments() from public;
grant execute on function caisse_private.cash_payments() to anon,authenticated;
create function caisse_private.guard_payment_reversal() returns trigger language plpgsql security definer set search_path='' as $$
declare p public.caisse_payments;s text;begin
 if tg_op<>'INSERT' then raise exception 'PAYMENT_CORRECTION_IMMUTABLE';end if;
 select * into p from public.caisse_payments where id=new.payment_id;
 if p.id is null or p.order_id<>new.order_id or p.service_id<>new.service_id then raise exception 'SERVICE_MISMATCH';end if;
 perform pg_advisory_xact_lock(hashtextextended(new.service_id::text,22));
 select status into s from public.caisse_services where id=new.service_id;if s<>'open' then raise exception 'SERVICE_CLOSED';end if;return new;
end $$;
revoke all on function caisse_private.guard_payment_reversal() from public,anon,authenticated;
create trigger caisse_reversal_immutable before insert or update or delete on public.caisse_payment_reversals for each row execute function caisse_private.guard_payment_reversal();
create function caisse_private.snapshot_line_classification() returns trigger language plpgsql security definer set search_path='' as $$
begin
 select coalesce(new.category_snapshot,p.category),coalesce(new.reporting_kind,case when p.reporting_kind<>'other' then p.reporting_kind when p.category='cocktails' then 'cocktail' else 'other' end) into new.category_snapshot,new.reporting_kind from public.caisse_products p where p.id=new.product_id;
 return new;
end $$;
revoke all on function caisse_private.snapshot_line_classification() from public,anon,authenticated;
create trigger caisse_line_classification before insert on public.caisse_order_lines for each row execute function caisse_private.snapshot_line_classification();
-- The operation key, both ticket versions and the service lock are verified in one transaction.
create function caisse_private.professional_operation(op jsonb,requested_service uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=coalesce(auth.uid(),caisse_private.public_actor());role_name text:=caisse_private.my_role();
 opid uuid:=(op->>'id')::uuid;entity uuid:=(op->>'entityId')::uuid;k text:=op->>'kind';p jsonb:=op->'payload';expected integer:=(op->>'baseVersion')::integer;
 prior public.caisse_operations;source public.caisse_orders;target public.caisse_orders;s public.caisse_services;t public.caisse_tables;
 original public.caisse_payments;l public.caisse_order_lines;item jsonb;items jsonb;qty integer;new_id uuid;target_id uuid;
 total bigint;paid bigint;replacement integer;before_state jsonb;after_state jsonb;result_value jsonb;sid uuid;
 old_context text:=current_setting('caisse.service_id',true);old_transfer text:=current_setting('caisse.transfer',true);
begin
 if actor is null or role_name is null then raise exception 'ACCESS_DENIED' using errcode='42501';end if;
 if opid is null or entity is null or p is null or k not in('transfer_items','transfer_order','merge_order','correct_payment','save_cash_control') then raise exception 'INVALID_OPERATION';end if;
 perform pg_advisory_xact_lock(hashtextextended(opid::text,0));
 select * into prior from public.caisse_operations where id=opid;
 if found then
  if prior.actor_id<>actor or prior.body<>op then raise exception 'IDEMPOTENCY_KEY_REUSED';end if;
  if requested_service is not null and prior.service_id is distinct from requested_service then raise exception 'SERVICE_MISMATCH';end if;return prior.result;
 end if;
 if k='save_cash_control' then sid:=entity;else select * into source from public.caisse_orders where id=entity;if not found then raise exception 'ORDER_NOT_FOUND';end if;sid:=source.service_id;end if;
 if requested_service is not null and requested_service<>sid then raise exception 'SERVICE_MISMATCH';end if;
 perform pg_advisory_xact_lock(hashtextextended(sid::text,22));select * into s from public.caisse_services where id=sid for update;
 if not found then raise exception 'SERVICE_NOT_FOUND';end if;if s.status<>'open' then raise exception 'SERVICE_CLOSED';end if;
 perform set_config('caisse.service_id',sid::text,true);
 if k='save_cash_control' then
  if role_name<>'admin' then raise exception 'ADMIN_REQUIRED';end if;if s.version is distinct from expected then raise exception 'VERSION_CONFLICT';end if;
  before_state:=to_jsonb(s);update public.caisse_services set initial_float_cents=nullif(p->>'initial_float_cents','')::integer,version=version+1 where id=sid;
  select to_jsonb(z) into after_state from public.caisse_services z where id=sid;result_value:=jsonb_build_object('id',sid,'version',(after_state->>'version')::integer);
 else
  select * into source from public.caisse_orders where id=entity for update;
  if source.version is distinct from expected then raise exception 'VERSION_CONFLICT';end if;
  before_state:=jsonb_build_object('source',jsonb_build_object('order',to_jsonb(source),'lines',(select coalesce(jsonb_agg(x),'[]') from public.caisse_order_lines x where order_id=entity),'payments',(select coalesce(jsonb_agg(x),'[]') from caisse_private.cash_payments() x where order_id=entity)));
  if k='correct_payment' then
   if role_name<>'admin' then raise exception 'ADMIN_REQUIRED';end if;
   if source.status='cancelled' then raise exception 'ORDER_LOCKED';end if;
   if length(trim(coalesce(p->>'reason',''))) not between 3 and 500 then raise exception 'CORRECTION_REASON_REQUIRED';end if;
   select * into original from public.caisse_payments where id=(p->>'payment_id')::uuid and order_id=entity;
   if not found then raise exception 'PAYMENT_NOT_FOUND';end if;
   if exists(select 1 from public.caisse_payment_reversals where payment_id=original.id) then raise exception 'PAYMENT_ALREADY_CORRECTED';end if;
   replacement:=(p->>'amount_cents')::integer;
   if replacement is null or replacement<0 or replacement>1000000000 or replacement>0 and coalesce(p->>'method','') not in('card','cash') then raise exception 'INVALID_PAYMENT';end if;
   select coalesce(sum(total_cents),0) into total from public.caisse_order_lines where order_id=entity;
   select coalesce(sum(amount_cents),0) into paid from caisse_private.cash_payments() where order_id=entity and id<>original.id;
   if paid+replacement>total then raise exception 'PAYMENT_EXCEEDS_BALANCE';end if;
   new_id:=case when replacement>0 then (p->>'replacement_id')::uuid else null end;
   if replacement>0 and new_id is null then raise exception 'INVALID_PAYMENT';end if;
   insert into public.caisse_payment_reversals(id,payment_id,replacement_id,order_id,service_id,operation_id,reason,created_by)
    values(opid,original.id,new_id,entity,sid,opid,trim(p->>'reason'),actor);
   if replacement>0 then insert into public.caisse_payments(id,order_id,operation_id,method,amount_cents,created_by,service_id) values(new_id,entity,opid,p->>'method',replacement,actor,sid);end if;
   update public.caisse_orders set status=case when paid+replacement=total then 'paid' else 'due' end,version=version+1,updated_at=now() where id=entity;
   after_state:=jsonb_build_object('original_payment',to_jsonb(original),'correction',(select to_jsonb(r) from public.caisse_payment_reversals r where r.id=opid),'replacement',(select to_jsonb(z) from public.caisse_payments z where z.id=new_id),'paid_cents',paid+replacement,'remaining_cents',total-paid-replacement);
  else
   if source.status not in('open','due') then raise exception 'ORDER_LOCKED';end if;
   if exists(select 1 from public.caisse_payments where order_id=entity) then raise exception 'ORDER_HAS_PAYMENTS';end if;
   select * into t from public.caisse_tables where id=(p->>'target_table_id')::uuid for update;
   if t.id is null or not t.active or t.service_id is distinct from sid or coalesce(t.external_table_id,'') like 'dipsy-tables:%' then raise exception 'SERVICE_TABLE_MISMATCH';end if;
   if t.id=source.table_id then raise exception 'TRANSFER_SAME_TABLE';end if;
   select o.* into target from public.caisse_table_sessions x join public.caisse_orders o on o.id=x.order_id where x.table_id=t.id and x.released_at is null for update of o;
   target_id:=(p->>'target_order_id')::uuid;
   if target_id is null or target_id=entity then raise exception 'INVALID_TRANSFER';end if;
   if target.id is not null then
    if target.id<>target_id or target.version is distinct from (p->>'target_version')::integer then raise exception 'VERSION_CONFLICT';end if;
    if target.status not in('open','due') or exists(select 1 from public.caisse_payments where order_id=target.id) then raise exception 'ORDER_HAS_PAYMENTS';end if;
   elsif coalesce((p->>'target_version')::integer,0)<>0 or exists(select 1 from public.caisse_orders where id=target_id) then raise exception 'TABLE_BUSY';end if;
   before_state:=before_state||jsonb_build_object('destination',jsonb_build_object('order',to_jsonb(target),'lines',(select coalesce(jsonb_agg(x),'[]') from public.caisse_order_lines x where order_id=target_id)));
   if k in('transfer_order','merge_order') then select jsonb_agg(jsonb_build_object('line_id',id,'quantity',quantity)) into items from public.caisse_order_lines where order_id=entity;else items:=p->'items';end if;
   if items is null or jsonb_typeof(items)<>'array' or jsonb_array_length(items) not between 1 and 100 then raise exception 'INVALID_TRANSFER';end if;
   if (select count(*) from jsonb_array_elements(items))<>(select count(distinct x->>'line_id') from jsonb_array_elements(items)x) then raise exception 'INVALID_TRANSFER';end if;
   if target.id is null then
    insert into public.caisse_orders(id,table_id,label,status,created_by,service_id) values(target_id,t.id,'',source.status,actor,sid);
    insert into public.caisse_table_sessions(table_id,order_id,created_by,launched_at,service_id) values(t.id,target_id,actor,case when source.status='due' then now() else null end,sid);
   end if;
   perform set_config('caisse.transfer','on',true);
   for item in select x from jsonb_array_elements(items)x loop
    select * into l from public.caisse_order_lines where id=(item->>'line_id')::uuid and order_id=entity for update;
    qty:=(item->>'quantity')::integer;if l.id is null or qty is null or qty<1 or qty>l.quantity then raise exception 'INVALID_TRANSFER_QUANTITY';end if;
    if qty=l.quantity then update public.caisse_order_lines set order_id=target_id where id=l.id;
    else
     new_id:=(item->>'split_id')::uuid;if new_id is null then raise exception 'INVALID_TRANSFER';end if;
     update public.caisse_order_lines set quantity=quantity-qty where id=l.id;
     insert into public.caisse_order_lines(id,order_id,product_id,name,quantity,unit_price_cents,vat_bps,accounting_group,reference,category_snapshot,reporting_kind)
      values(new_id,target_id,l.product_id,l.name,qty,l.unit_price_cents,l.vat_bps,l.accounting_group,l.reference,l.category_snapshot,l.reporting_kind);
    end if;
   end loop;
   update public.caisse_orders set transferred_to=case when exists(select 1 from public.caisse_order_lines where order_id=entity) then null else target_id end,status=case when exists(select 1 from public.caisse_order_lines where order_id=entity) then status else 'cancelled' end,version=version+1,updated_at=now() where id=entity;
   if target.id is not null then update public.caisse_orders set status=case when source.status='due' then 'due' else status end,version=version+1,updated_at=now() where id=target_id;end if;
   update public.caisse_table_sessions set released_at=now(),version=version+1,updated_at=now() where order_id=entity and released_at is null and not exists(select 1 from public.caisse_order_lines where order_id=entity);
   update public.caisse_table_sessions set launched_at=coalesce(launched_at,now()),updated_at=now() where order_id=target_id and released_at is null and exists(select 1 from public.caisse_orders where id=target_id and status='due');
   perform set_config('caisse.transfer',coalesce(old_transfer,''),true);
   after_state:=jsonb_build_object('source',jsonb_build_object('order',(select to_jsonb(x) from public.caisse_orders x where id=entity),'lines',(select coalesce(jsonb_agg(x),'[]') from public.caisse_order_lines x where order_id=entity)),'destination',jsonb_build_object('order',(select to_jsonb(x) from public.caisse_orders x where id=target_id),'lines',(select coalesce(jsonb_agg(x),'[]') from public.caisse_order_lines x where order_id=target_id)));
  end if;
  select jsonb_build_object('id',id,'version',version,'target_order_id',target_id) into result_value from public.caisse_orders where id=entity;
 end if;
 insert into public.caisse_operations(id,actor_id,body,result,service_id) values(opid,actor,op,result_value,sid);
 insert into public.caisse_events(operation_id,order_id,actor_id,kind,service_id,before_state,after_state) values(opid,case when k='save_cash_control' then null else entity end,actor,k,sid,before_state,after_state);
 perform set_config('caisse.service_id',coalesce(old_context,''),true);return result_value;
end $$;
revoke all on function caisse_private.professional_operation(jsonb,uuid) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION caisse_private.apply_operation(op jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 actor uuid:=coalesce(auth.uid(),caisse_private.public_actor());
 opid uuid:=(op->>'id')::uuid; kind text:=op->>'kind'; entity uuid:=(op->>'entityId')::uuid;
 p jsonb:=op->'payload'; expected integer:=(op->>'baseVersion')::integer;
 existing public.caisse_operations; o public.caisse_orders; t public.caisse_tables; s public.caisse_table_sessions;
 tid uuid; own_table boolean:=false; before_value jsonb; after_value jsonb; result_value jsonb;
 total bigint; paid bigint;
begin
 if actor is null or caisse_private.my_role() is null then raise exception 'ACCESS_DENIED' using errcode='42501'; end if;
 if opid is null or entity is null or kind is null or p is null then raise exception 'INVALID_OPERATION'; end if;
 if kind not in ('save_table','save_order','pay','cancel_order','correct_line','launch_service','release_table') then return caisse_private.apply_operation_before_room(op); end if;
 perform pg_advisory_xact_lock(hashtextextended(opid::text,0));
 select * into existing from public.caisse_operations where id=opid;
 if found then
  if existing.actor_id<>actor or existing.body<>op then raise exception 'IDEMPOTENCY_KEY_REUSED'; end if;
  return existing.result;
 end if;
 if kind='release_table' then
  select * into s from public.caisse_table_sessions where id=entity;
  if not found then raise exception 'TABLE_SESSION_NOT_FOUND'; end if;
  tid:=s.table_id;
 elsif kind='save_table' then tid:=entity;
 else
  select * into o from public.caisse_orders where id=entity;
  tid:=case when kind='save_order' then nullif(p->>'table_id','')::uuid else o.table_id end;
  if kind='save_order' and o.id is not null and o.table_id is distinct from tid
   and exists(select 1 from public.caisse_table_sessions where order_id=o.id) then raise exception 'TABLE_ORDER_MOVE_BLOCKED'; end if;
 end if;
 if tid is not null then
  perform pg_advisory_xact_lock(hashtextextended(tid::text,9));
  select * into t from public.caisse_tables where id=tid;
  own_table:=t.id is not null and coalesce(t.external_table_id,'') not like 'dipsy-tables:%';
 end if;
 if kind='save_table' then
  if p->>'active'='false' and exists(select 1 from public.caisse_table_sessions where table_id=tid and released_at is null) then raise exception 'TABLE_OCCUPIED'; end if;
  return caisse_private.apply_operation_before_room(op);
 end if;
 if kind='release_table' then
  perform pg_advisory_xact_lock(hashtextextended(s.order_id::text,1));
  select * into s from public.caisse_table_sessions where id=entity for update;
  select * into o from public.caisse_orders where id=s.order_id for update;
  if expected is distinct from s.version or (p->>'order_version')::integer is distinct from o.version then raise exception 'VERSION_CONFLICT'; end if;
  if s.released_at is not null then raise exception 'TABLE_ALREADY_RELEASED'; end if;
  select coalesce(sum(total_cents),0) into total from public.caisse_order_lines where order_id=o.id;
  select coalesce(sum(amount_cents),0) into paid from public.caisse_payments where order_id=o.id;
  if o.status<>'paid' or total<=0 or paid<>total then raise exception 'TABLE_NOT_SETTLED'; end if;
  before_value:=to_jsonb(s);
  update public.caisse_table_sessions set released_at=now(),version=version+1,updated_at=now() where id=s.id returning to_jsonb(caisse_table_sessions) into after_value;
  result_value:=jsonb_build_object('id',s.id,'version',after_value->'version');
 elsif kind='launch_service' then
  if not own_table then raise exception 'INDEPENDENT_TABLE_REQUIRED'; end if;
  perform pg_advisory_xact_lock(hashtextextended(entity::text,1));
  select * into o from public.caisse_orders where id=entity for update;
  select * into s from public.caisse_table_sessions where order_id=entity and released_at is null for update;
  if s.id is null then raise exception 'TABLE_SESSION_NOT_FOUND'; end if;
  if expected is distinct from o.version then raise exception 'VERSION_CONFLICT'; end if;
  if o.status in ('paid','cancelled') then raise exception 'ORDER_LOCKED'; end if;
  if not exists(select 1 from public.caisse_order_lines where order_id=entity) then raise exception 'EMPTY_ORDER'; end if;
  before_value:=jsonb_build_object('order',to_jsonb(o),'session',to_jsonb(s));
  update public.caisse_orders set status='due',version=version+1,updated_at=now() where id=entity;
  update public.caisse_table_sessions set launched_at=coalesce(launched_at,now()),version=version+1,updated_at=now() where id=s.id;
  select jsonb_build_object('order',to_jsonb(x),'session',(select to_jsonb(z) from public.caisse_table_sessions z where z.id=s.id)) into after_value from public.caisse_orders x where x.id=entity;
  result_value:=jsonb_build_object('id',entity,'version',after_value->'order'->'version');
 else
  if own_table and kind='save_order' and o.reservation_id is null then
   if not t.active then raise exception 'TABLE_UNAVAILABLE'; end if;
   select * into s from public.caisse_table_sessions where table_id=tid and released_at is null;
   if s.id is not null and s.order_id<>entity then raise exception 'TABLE_BUSY'; end if;
   if exists(select 1 from public.caisse_table_sessions where order_id=entity and released_at is not null) then raise exception 'TABLE_ALREADY_RELEASED'; end if;
  end if;
  -- Removing the final article is a valid automatic save of an unpaid draft.
  if kind='save_order' and o.id is not null and o.reservation_id is null and jsonb_typeof(p->'lines')='array' and jsonb_array_length(p->'lines')=0 then
   perform pg_advisory_xact_lock(hashtextextended(entity::text,1));
   select * into o from public.caisse_orders where id=entity for update;
   if expected is distinct from o.version then raise exception 'VERSION_CONFLICT'; end if;
   if o.status in ('paid','cancelled') then raise exception 'ORDER_LOCKED'; end if;
   if exists(select 1 from public.caisse_payments where order_id=entity) then raise exception 'ORDER_HAS_PAYMENTS'; end if;
   if coalesce(p->>'status','open') not in ('open','due') then raise exception 'INVALID_STATUS'; end if;
   if tid is not null and not own_table then raise exception 'RESERVATION_USE_BRIDGE'; end if;
   if exists(select 1 from public.caisse_clients where id=nullif(p->>'client_id','')::uuid and reservation_id is not null) then raise exception 'RESERVATION_USE_BRIDGE'; end if;
   before_value:=jsonb_build_object('order',to_jsonb(o),'lines',(select jsonb_agg(l) from public.caisse_order_lines l where order_id=entity));
   delete from public.caisse_order_lines where order_id=entity;
   update public.caisse_orders set table_id=tid,client_id=nullif(p->>'client_id','')::uuid,label=coalesce(p->>'label',''),status=p->>'status',version=version+1,updated_at=now() where id=entity;
   select jsonb_build_object('order',to_jsonb(x),'lines','[]'::jsonb) into after_value from public.caisse_orders x where id=entity;
   result_value:=jsonb_build_object('id',entity,'version',after_value->'order'->'version');
  else
   result_value:=caisse_private.apply_operation_before_room(op);
  end if;
  if own_table and kind='save_order' and o.reservation_id is null and s.id is null then
   insert into public.caisse_table_sessions(table_id,order_id,created_by,launched_at)
    values(tid,entity,actor,case when p->>'status'='due' then now() end);
  elsif own_table and kind='save_order' and p->>'status'='due' then
   update public.caisse_table_sessions set launched_at=coalesce(launched_at,now()),updated_at=now() where order_id=entity and released_at is null;
  elsif own_table and kind='cancel_order' then
   update public.caisse_table_sessions set released_at=now(),version=version+1,updated_at=now() where order_id=entity and released_at is null;
  end if;
  -- Delegated financial operations have already stored their immutable journal.
  if before_value is null then return result_value; end if;
 end if;
 insert into public.caisse_operations(id,actor_id,body,result) values(opid,actor,op,result_value);
 insert into public.caisse_events(operation_id,order_id,actor_id,kind,before_state,after_state)
  values(opid,case when kind='release_table' then s.order_id else entity end,actor,kind,before_value,after_value);
 return result_value;
end $function$
;

CREATE OR REPLACE FUNCTION caisse_private.guard_cash_row()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare sid uuid; oldsid uuid; oid uuid; tid uuid; tsid uuid; st text; metadata_only boolean:=false;
begin
 if tg_table_name='caisse_tables' then
  if tg_op='DELETE' then sid:=old.service_id;else
   if coalesce(new.external_table_id,'') like 'dipsy-tables:%' then return new;end if;
   new.service_id:=coalesce(new.service_id,nullif(current_setting('caisse.service_id',true),'')::uuid);sid:=new.service_id;
   if tg_op='UPDATE' and new.service_id is distinct from old.service_id then raise exception 'SERVICE_IMMUTABLE';end if;
  end if;
 elsif tg_table_name='caisse_orders' then
  if tg_op='DELETE' then sid:=old.service_id;else
   new.service_id:=coalesce(new.service_id,nullif(current_setting('caisse.service_id',true),'')::uuid);
   if new.service_id is null and new.table_id is not null then select service_id into new.service_id from public.caisse_tables where id=new.table_id;end if;
   if new.service_id is null and new.reservation_id is not null then new.service_id:=caisse_private.reservation_cash_service(new.reservation_visit_date);end if;
   sid:=new.service_id;
   if tg_op='UPDATE' then
    if new.service_id<>old.service_id then raise exception 'SERVICE_IMMUTABLE';end if;
    metadata_only:=new.reservation_id is not null and
     (to_jsonb(new)-array['table_id','label','reservation_visit_date','version','updated_at'])=(to_jsonb(old)-array['table_id','label','reservation_visit_date','version','updated_at']);
   end if;
   select service_id into tsid from public.caisse_tables where id=new.table_id;
   if tsid is not null and tsid<>sid then raise exception 'SERVICE_TABLE_MISMATCH';end if;
  end if;
 elsif tg_table_name in ('caisse_order_lines','caisse_payments','caisse_table_sessions') then
  oid:=case when tg_op='DELETE' then old.order_id else new.order_id end;
  select service_id,table_id into sid,tid from public.caisse_orders where id=oid;
  if tg_op='UPDATE' and new.order_id<>old.order_id then
   if tg_table_name<>'caisse_order_lines' or current_setting('caisse.transfer',true) is distinct from 'on' then raise exception 'SERVICE_IMMUTABLE';end if;
   select service_id into oldsid from public.caisse_orders where id=old.order_id;
   if oldsid is distinct from sid then raise exception 'SERVICE_MISMATCH';end if;
   if exists(select 1 from public.caisse_payments where order_id in(old.order_id,new.order_id)) then raise exception 'ORDER_HAS_PAYMENTS';end if;
  end if;
  if tg_table_name='caisse_payments' then
   if tg_op<>'INSERT' then raise exception 'PAYMENT_IMMUTABLE';end if;
   if new.service_id is not null and new.service_id<>sid then raise exception 'SERVICE_MISMATCH';end if;new.service_id:=sid;
  elsif tg_table_name='caisse_table_sessions' and tg_op<>'DELETE' then
   if new.service_id is not null and new.service_id<>sid then raise exception 'SERVICE_MISMATCH';end if;new.service_id:=sid;
   if new.table_id is distinct from tid then raise exception 'SERVICE_TABLE_MISMATCH';end if;
  end if;
 end if;
 if sid is null then raise exception 'SERVICE_REQUIRED';end if;
 -- Bridge-only contact/table metadata may follow its source. Frozen closing reports never change.
 if metadata_only then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended(sid::text,22));
 select status into st from public.caisse_services where id=sid;
 if st is null then raise exception 'SERVICE_NOT_FOUND';end if;
 if st='closed' then raise exception 'SERVICE_CLOSED';end if;
 if tg_op='DELETE' then return old;else return new;end if;
end $function$
;

CREATE OR REPLACE FUNCTION caisse_private.apply_cash_service_operation(op jsonb, requested_service uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor uuid:=coalesce(auth.uid(),caisse_private.public_actor());role_name text:=caisse_private.my_role();
 opid uuid:=(op->>'id')::uuid;entity uuid:=(op->>'entityId')::uuid;kind text:=op->>'kind';p jsonb:=op->'payload';
 expected integer:=(op->>'baseVersion')::integer;existing public.caisse_operations;s public.caisse_services;
 sid uuid;known_sid uuid;table_sid uuid;result_value jsonb;report_value jsonb;before_value jsonb;x public.caisse_table_sessions;o public.caisse_orders;
 delegated_op jsonb:=op;
 previous_context text:=current_setting('caisse.service_id',true);date_value date;
begin
 if actor is null or role_name is null then raise exception 'ACCESS_DENIED' using errcode='42501';end if;
 if opid is null or entity is null or kind is null or p is null then raise exception 'INVALID_OPERATION';end if;
 if kind in('transfer_items','transfer_order','merge_order','correct_payment','save_cash_control') then return caisse_private.professional_operation(op,requested_service);end if;
 perform pg_advisory_xact_lock(hashtextextended(opid::text,0));
 select * into existing from public.caisse_operations where id=opid;
 if found then
  if existing.actor_id<>actor or existing.body<>op then raise exception 'IDEMPOTENCY_KEY_REUSED';end if;
  if requested_service is not null and existing.service_id is distinct from requested_service then raise exception 'SERVICE_MISMATCH';end if;
  return existing.result;
 end if;
 if kind='create_service' then
  if role_name<>'admin' then raise exception 'ADMIN_REQUIRED' using errcode='42501';end if;
  if expected is distinct from 0 or length(trim(coalesce(p->>'name',''))) not between 1 and 80 or coalesce(p->>'business_date','')!~'^\d{4}-\d{2}-\d{2}$' then raise exception 'INVALID_SERVICE';end if;
  if requested_service is not null and requested_service<>entity then raise exception 'SERVICE_MISMATCH';end if;
  date_value:=(p->>'business_date')::date;
  insert into public.caisse_services(id,business_date,name,created_by,initial_float_cents) values(entity,date_value,trim(p->>'name'),actor,nullif(p->>'initial_float_cents','')::integer);
  perform set_config('caisse.service_id',entity::text,true);
  if nullif(p->>'copy_from','') is not null then
   if not exists(select 1 from public.caisse_services where id=(p->>'copy_from')::uuid) then raise exception 'SERVICE_NOT_FOUND';end if;
   insert into public.caisse_tables(id,label,seats,service_id,origin_table_id)
    select gen_random_uuid(),label,seats,entity,id from public.caisse_tables where service_id=(p->>'copy_from')::uuid and active and coalesce(external_table_id,'') not like 'dipsy-tables:%';
  end if;
  select jsonb_build_object('id',id,'version',version) into result_value from public.caisse_services where id=entity;
  insert into public.caisse_operations(id,actor_id,body,result,service_id) values(opid,actor,op,result_value,entity);
  insert into public.caisse_events(operation_id,actor_id,kind,service_id,after_state) values(opid,actor,kind,entity,(select to_jsonb(z) from public.caisse_services z where id=entity));
  perform set_config('caisse.service_id',coalesce(previous_context,''),true);return result_value;
 end if;
 if kind in ('save_order','pay','cancel_order','correct_line','launch_service') then select service_id into known_sid from public.caisse_orders where id=entity;
 elsif kind in ('save_table','archive_table') then select service_id into known_sid from public.caisse_tables where id=entity;
 elsif kind='release_table' then select service_id into known_sid from public.caisse_table_sessions where id=entity;
 elsif kind='close_service' then known_sid:=entity;
 end if;
 if kind in ('save_order','pay','cancel_order','correct_line','launch_service','save_table','archive_table','release_table','close_service') then
  if known_sid is not null and requested_service is not null and known_sid<>requested_service then raise exception 'SERVICE_MISMATCH';end if;
  sid:=coalesce(known_sid,requested_service);
  if sid is null then raise exception 'SERVICE_REQUIRED';end if;
  if nullif(p->>'service_id','') is not null and (p->>'service_id')::uuid<>sid then raise exception 'SERVICE_MISMATCH';end if;
  perform pg_advisory_xact_lock(hashtextextended(sid::text,22));
  select * into s from public.caisse_services where id=sid for update;
  if s.id is null then raise exception 'SERVICE_NOT_FOUND';end if;
  if s.status='closed' then raise exception 'SERVICE_CLOSED';end if;
  if kind='save_order' and nullif(p->>'table_id','') is not null then
   select service_id into table_sid from public.caisse_tables where id=(p->>'table_id')::uuid;
   if table_sid is not null and table_sid<>sid and not exists(select 1 from public.caisse_orders z where z.id=entity and z.legacy_table_id=(p->>'table_id')::uuid and z.service_id=sid) then raise exception 'SERVICE_TABLE_MISMATCH';end if;
  end if;
  perform set_config('caisse.service_id',sid::text,true);
 end if;
 if kind='close_service' then
  if role_name<>'admin' then raise exception 'ADMIN_REQUIRED' using errcode='42501';end if;
  if lower(trim(coalesce(p->>'confirmation',''))) not in ('clôturer','cloturer') then raise exception 'SERVICE_CONFIRMATION_REQUIRED';end if;
  if expected is distinct from s.version then raise exception 'VERSION_CONFLICT';end if;
  if exists(select 1 from public.caisse_orders where service_id=sid and status in('open','due')) then raise exception 'SERVICE_HAS_OPEN_ORDERS';end if;
  if exists(select 1 from public.caisse_orders z where z.service_id=sid and z.status='paid' and
   (select coalesce(sum(total_cents),0) from public.caisse_order_lines where order_id=z.id)<>(select coalesce(sum(amount_cents),0) from caisse_private.cash_payments() where order_id=z.id)) then raise exception 'SERVICE_UNBALANCED';end if;
  before_value:=to_jsonb(s);
  if p?'initial_float_cents' then
   s.initial_float_cents:=nullif(p->>'initial_float_cents','')::integer;
   update public.caisse_services set initial_float_cents=s.initial_float_cents where id=sid;
  end if;
  report_value:=caisse_private.cash_service_report(sid);
  if nullif(p->>'counted_cash_cents','') is not null and ((p->>'counted_cash_cents')::bigint<0 or (p->>'counted_cash_cents')::bigint>1000000000) then raise exception 'INVALID_CASH_COUNT';end if;
  report_value:=report_value||jsonb_build_object('cash_control',jsonb_build_object('initial_float_cents',s.initial_float_cents,'cash_received_cents',(report_value#>>'{summary,cash}')::bigint,'expected_cents',s.initial_float_cents+(report_value#>>'{summary,cash}')::bigint,'counted_cents',nullif(p->>'counted_cash_cents','')::bigint,'difference_cents',nullif(p->>'counted_cash_cents','')::bigint-s.initial_float_cents-(report_value#>>'{summary,cash}')::bigint));
  report_value:=jsonb_set(report_value,'{service}',to_jsonb(s)||jsonb_build_object('status','closed','closed_at',now(),'closed_by',actor,'version',s.version+1));
  insert into public.caisse_service_closures(service_id,operation_id,report,sha256,closed_by) values(sid,opid,report_value,encode(sha256(convert_to(report_value::text,'UTF8')),'hex'),actor);
  update public.caisse_services set status='closed',closed_at=now(),closed_by=actor,version=version+1 where id=sid returning jsonb_build_object('id',id,'version',version) into result_value;
  insert into public.caisse_operations(id,actor_id,body,result,service_id) values(opid,actor,op,result_value,sid);
  insert into public.caisse_events(operation_id,actor_id,kind,service_id,before_state,after_state) values(opid,actor,kind,sid,coalesce(before_value,to_jsonb(s)),jsonb_build_object('report_sha256',encode(sha256(convert_to(report_value::text,'UTF8')),'hex'),'summary',report_value->'summary'));
 elsif kind='release_table' then
  select * into x from public.caisse_table_sessions where id=entity for update;select * into o from public.caisse_orders where id=x.order_id for update;
  if expected is distinct from x.version or (p->>'order_version')::integer is distinct from o.version then raise exception 'VERSION_CONFLICT';end if;
  if x.released_at is not null then raise exception 'TABLE_ALREADY_RELEASED';end if;
  if o.status<>'paid' then raise exception 'TABLE_NOT_SETTLED';end if;
  before_value:=to_jsonb(x);update public.caisse_table_sessions set released_at=now(),version=version+1,updated_at=now() where id=entity returning jsonb_build_object('id',id,'version',version) into result_value;
  insert into public.caisse_operations(id,actor_id,body,result,service_id) values(opid,actor,op,result_value,sid);
  insert into public.caisse_events(operation_id,order_id,actor_id,kind,service_id,before_state,after_state) values(opid,o.id,actor,kind,sid,before_value,(select to_jsonb(z) from public.caisse_table_sessions z where id=entity));
 else
  if kind='save_order' then
   select * into o from public.caisse_orders where id=entity;
   if o.legacy_table_id is not null and nullif(p->>'table_id','')::uuid=o.legacy_table_id and o.table_id<>o.legacy_table_id then
    delegated_op:=jsonb_set(op,'{payload,table_id}',to_jsonb(o.table_id));
   end if;
  end if;
  if kind='reorder_products' then result_value:=caisse_private.reorder_products(op);
  elsif kind in ('archive_table','save_table') then result_value:=caisse_private.table_visibility_operation(op);
  else result_value:=caisse_private.apply_operation(delegated_op);end if;
  if kind='save_product' then
   if p?'reporting_kind' then update public.caisse_products set reporting_kind=p->>'reporting_kind' where id=entity;end if;
   update public.caisse_events set after_state=(select to_jsonb(z) from public.caisse_products z where id=entity) where operation_id=opid;
  end if;
  update public.caisse_operations set service_id=sid,body=op where id=opid;
  update public.caisse_events set service_id=sid where operation_id=opid;
 end if;
 perform set_config('caisse.service_id',coalesce(previous_context,''),true);return result_value;
end $function$
;

CREATE OR REPLACE FUNCTION caisse_private.auto_release_paid_table()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if new.status='paid' and old.status is distinct from 'paid'
 and (select coalesce(sum(total_cents),0) from public.caisse_order_lines where order_id=new.id)>0
 and (select coalesce(sum(total_cents),0) from public.caisse_order_lines where order_id=new.id)=(select coalesce(sum(amount_cents),0) from caisse_private.cash_payments() where order_id=new.id) then
  update public.caisse_table_sessions set released_at=now(),version=version+1,updated_at=now() where order_id=new.id and released_at is null;
 end if;return null;
end $function$
;

CREATE OR REPLACE FUNCTION caisse_private.cash_service_report(sid uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 with orders as (select * from public.caisse_orders where service_id=sid),
 lines as (select l.* from public.caisse_order_lines l join orders o on o.id=l.order_id),
 payments as (select * from caisse_private.cash_payments() where service_id=sid),
 sold as (select l.* from lines l join orders o on o.id=l.order_id where o.status='paid'),
 rates as (select vat_bps,sum(net_cents) net,sum(total_cents-net_cents) vat,sum(total_cents) gross from sold group by vat_bps),
 groups as (select accounting_group,sum(net_cents) net,sum(total_cents-net_cents) vat,sum(total_cents) gross from sold group by accounting_group)
 select jsonb_build_object('schema_version',1,'service',(select to_jsonb(s) from public.caisse_services s where s.id=sid),
 'summary',jsonb_build_object('net',(select coalesce(sum(net_cents),0) from sold),'vat',(select coalesce(sum(total_cents-net_cents),0) from sold),'gross',(select coalesce(sum(total_cents),0) from sold),
 'card',(select coalesce(sum(amount_cents),0) from payments where method='card'),'cash',(select coalesce(sum(amount_cents),0) from payments where method='cash'),
 'orders',(select count(*) from orders),'paid_orders',(select count(*) from orders where status='paid'),'cancelled_orders',(select count(*) from orders where status='cancelled' and transferred_to is null),
 'cancelled_gross',(select coalesce(sum(total_cents),0) from lines where order_id in(select id from orders where status='cancelled' and transferred_to is null)),
 'mixed_orders',(select count(*) from(select order_id from payments group by order_id having count(distinct method)>1)x),
 'rates',(select coalesce(jsonb_agg(r order by vat_bps),'[]') from rates r),'groups',(select coalesce(jsonb_agg(g),'[]') from groups g)),
 'data',jsonb_build_object('orders',(select coalesce(jsonb_agg(o order by number),'[]') from orders o),'lines',(select coalesce(jsonb_agg(l),'[]') from lines l),
 'payments',(select coalesce(jsonb_agg(p order by created_at,id),'[]') from payments p),
 'tables',(select coalesce(jsonb_agg(t),'[]') from public.caisse_tables t where t.service_id=sid or t.id in(select table_id from orders)),
 'products',(select coalesce(jsonb_agg(z),'[]') from public.caisse_products z where z.id in(select product_id from lines)),
 'table_sessions',(select coalesce(jsonb_agg(z),'[]') from public.caisse_table_sessions z where z.service_id=sid),
 'payment_history',(select coalesce(jsonb_agg(z),'[]') from public.caisse_payments z where z.service_id=sid),
 'payment_reversals',(select coalesce(jsonb_agg(z),'[]') from public.caisse_payment_reversals z where z.service_id=sid),
 'clients',(select coalesce(jsonb_agg(c),'[]') from public.caisse_clients c where c.id in(select client_id from orders))))
$function$
;

CREATE OR REPLACE FUNCTION public.caisse_snapshot()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select jsonb_build_object('schema_version',3,
 'services',(select coalesce(jsonb_agg(s order by business_date desc,created_at desc),'[]') from public.caisse_services s),
 'service_closures',(select coalesce(jsonb_agg(c order by closed_at desc),'[]') from public.caisse_service_closures c),
 'products',(select coalesce(jsonb_agg(p order by name),'[]') from public.caisse_products p),
 'product_order',(select coalesce(jsonb_agg(p order by category),'[]') from public.caisse_product_order p),
 'tables',(select coalesce(jsonb_agg(t order by label),'[]') from public.caisse_tables t),
 'clients',(select coalesce(jsonb_agg(c order by name),'[]') from public.caisse_clients c),
 'orders',(select coalesce(jsonb_agg(o order by created_at desc),'[]') from public.caisse_orders o),
 'lines',(select coalesce(jsonb_agg(l),'[]') from public.caisse_order_lines l),
 'payments',(select coalesce(jsonb_agg(p order by created_at desc),'[]') from caisse_private.cash_payments() p),
 'payment_history',(select coalesce(jsonb_agg(p order by created_at desc),'[]') from public.caisse_payments p),
 'payment_reversals',(select coalesce(jsonb_agg(p order by created_at desc),'[]') from public.caisse_payment_reversals p),
 'events',(select coalesce(jsonb_agg(e order by created_at desc),'[]') from public.caisse_events e),
 'access',(select coalesce(jsonb_agg(a order by email),'[]') from public.caisse_access a),
 'table_sessions',(select coalesce(jsonb_agg(s order by created_at desc),'[]') from public.caisse_table_sessions s),'server_time',now()) where (select caisse_private.my_role()) is not null
$function$
;

do $$ declare b record;begin select * into b from caisse_professional_before;
 if b.payments is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(p) order by id)::text,'')) from public.caisse_payments p)
 or b.orders is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(o)-'transferred_to' order by id)::text,'')) from public.caisse_orders o)
 or b.lines is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(l)-array['category_snapshot','reporting_kind'] order by id)::text,'')) from public.caisse_order_lines l)
 or b.closures is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(c) order by service_id)::text,'')) from public.caisse_service_closures c) then raise exception 'HISTORICAL_FINANCIAL_DATA_CHANGED';end if;
end $$;

-- Keep every existing payment path consistent with append-only corrections.
CREATE OR REPLACE FUNCTION caisse_private.apply_operation_base(op jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 actor uuid := coalesce(auth.uid(),caisse_private.public_actor()); role_name text; op_id uuid := (op->>'id')::uuid;
 kind text := op->>'kind'; entity uuid := (op->>'entityId')::uuid;
 expected integer := coalesce((op->>'baseVersion')::integer,0); p jsonb := op->'payload';
 existing public.caisse_operations; o public.caisse_orders; prod public.caisse_products;
 ln jsonb; pay jsonb; old_line public.caisse_order_lines; previous jsonb; after_value jsonb; result_value jsonb;
 total bigint; paid bigint; added bigint; current_version integer; email_value text;
begin
 role_name:=caisse_private.my_role();
 if actor is null or role_name is null then raise exception 'ACCESS_DENIED' using errcode='42501'; end if;
 if op_id is null or entity is null or kind is null or p is null then raise exception 'INVALID_OPERATION'; end if;
 perform pg_advisory_xact_lock(hashtextextended(op_id::text,0));
 select * into existing from public.caisse_operations where id=op_id;
 if found then
  if existing.actor_id<>actor or existing.body<>op then raise exception 'IDEMPOTENCY_KEY_REUSED'; end if;
  return existing.result;
 end if;
 if kind in ('save_order','pay','cancel_order') then
  -- Serialize creation and mutations of the same order, including simultaneous devices.
  perform pg_advisory_xact_lock(hashtextextended(entity::text,1));
  select * into o from public.caisse_orders where id=entity for update;
  if found then
   if o.version<>expected then raise exception 'VERSION_CONFLICT'; end if;
   previous:=jsonb_build_object('order',to_jsonb(o),'lines',(select coalesce(jsonb_agg(to_jsonb(l)),'[]') from public.caisse_order_lines l where order_id=entity),'payments',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from public.caisse_payments x where order_id=entity));
  elsif kind<>'save_order' or expected<>0 then raise exception 'ORDER_NOT_FOUND';
  end if;
  if kind='save_order' then
   if o.status in ('paid','cancelled') then raise exception 'ORDER_LOCKED'; end if;
   if exists(select 1 from public.caisse_payments where order_id=entity) then raise exception 'ORDER_HAS_PAYMENTS'; end if;
   if coalesce(jsonb_typeof(p->'lines'),'')<>'array' or jsonb_array_length(p->'lines') not between 1 and 100 then raise exception 'EMPTY_OR_OVERSIZED_ORDER'; end if;
   if coalesce(p->>'status','open') not in ('open','due') then raise exception 'INVALID_STATUS'; end if;
   if o.id is null then
    insert into public.caisse_orders(id,table_id,client_id,label,status,created_by)
    values(entity,nullif(p->>'table_id','')::uuid,nullif(p->>'client_id','')::uuid,coalesce(p->>'label',''),coalesce(p->>'status','open'),actor);
   else
    update public.caisse_orders set table_id=nullif(p->>'table_id','')::uuid,client_id=nullif(p->>'client_id','')::uuid,label=coalesce(p->>'label',''),status=coalesce(p->>'status','open'),version=version+1,updated_at=now() where id=entity;
   end if;
   -- Preserve the price and VAT already agreed on each existing line.
   for ln in select value from jsonb_array_elements(p->'lines') loop
    select * into prod from public.caisse_products where id=(ln->>'product_id')::uuid and active;
    select * into old_line from public.caisse_order_lines where id=(ln->>'id')::uuid and order_id=entity;
    if old_line.id is null then
     if prod.id is null then raise exception 'PRODUCT_UNAVAILABLE'; end if;
     insert into public.caisse_order_lines(id,order_id,product_id,name,reference,quantity,unit_price_cents,vat_bps,accounting_group)
     values((ln->>'id')::uuid,entity,prod.id,prod.name,prod.reference,(ln->>'quantity')::integer,prod.price_cents,prod.vat_bps,prod.accounting_group);
    else
     if old_line.product_id<>(ln->>'product_id')::uuid then raise exception 'LINE_PRODUCT_CHANGED'; end if;
     update public.caisse_order_lines set quantity=(ln->>'quantity')::integer where id=old_line.id;
    end if;
   end loop;
   if (select count(*) from jsonb_array_elements(p->'lines'))<>(select count(distinct value->>'id') from jsonb_array_elements(p->'lines')) then raise exception 'DUPLICATE_LINE'; end if;
   delete from public.caisse_order_lines where order_id=entity and id not in (select (value->>'id')::uuid from jsonb_array_elements(p->'lines'));
  elsif kind='pay' then
   if o.status in ('paid','cancelled') then raise exception 'ORDER_LOCKED'; end if;
   select coalesce(sum(total_cents),0) into total from public.caisse_order_lines where order_id=entity;
   select coalesce(sum(amount_cents),0) into paid from caisse_private.cash_payments() where order_id=entity;
   if coalesce(jsonb_typeof(p->'payments'),'')<>'array' or jsonb_array_length(p->'payments') not between 1 and 2 then raise exception 'INVALID_PAYMENT'; end if;
   select sum((value->>'amount_cents')::bigint) into added from jsonb_array_elements(p->'payments');
   if added is null or added<=0 or added>total-paid then raise exception 'PAYMENT_EXCEEDS_BALANCE'; end if;
   for pay in select value from jsonb_array_elements(p->'payments') loop
    insert into public.caisse_payments(id,order_id,operation_id,method,amount_cents,created_by)
    values((pay->>'id')::uuid,entity,op_id,pay->>'method',(pay->>'amount_cents')::integer,actor);
   end loop;
   update public.caisse_orders set status=case when paid+added=total then 'paid' else 'due' end,version=version+1,updated_at=now() where id=entity;
  elsif kind='cancel_order' then
   if o.status in ('paid','cancelled') then raise exception 'ORDER_LOCKED'; end if;
   if exists(select 1 from public.caisse_payments where order_id=entity) then raise exception 'ORDER_HAS_PAYMENTS'; end if;
   update public.caisse_orders set status='cancelled',version=version+1,updated_at=now() where id=entity;
  end if;
  select jsonb_build_object('order',to_jsonb(x),'lines',(select coalesce(jsonb_agg(to_jsonb(l)),'[]') from public.caisse_order_lines l where order_id=entity),'payments',(select coalesce(jsonb_agg(to_jsonb(z)),'[]') from public.caisse_payments z where order_id=entity)) into after_value from public.caisse_orders x where id=entity;
  result_value:=jsonb_build_object('id',entity,'version',after_value->'order'->'version');
 elsif kind='save_client' then
  perform pg_advisory_xact_lock(hashtextextended(entity::text,2));
  select version,to_jsonb(c) into current_version,previous from public.caisse_clients c where id=entity for update;
  if coalesce(current_version,0)<>expected then raise exception 'VERSION_CONFLICT'; end if;
  insert into public.caisse_clients(id,name,phone) values(entity,trim(p->>'name'),coalesce(p->>'phone',''))
  on conflict(id) do update set name=excluded.name,phone=excluded.phone,version=caisse_clients.version+1,updated_at=now();
  select to_jsonb(c) into after_value from public.caisse_clients c where id=entity;
  result_value:=jsonb_build_object('id',entity,'version',after_value->'version');
 elsif kind='save_product' then
  if role_name<>'admin' then raise exception 'ADMIN_REQUIRED' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended(entity::text,3));
  select version,to_jsonb(c) into current_version,previous from public.caisse_products c where id=entity for update;
  if coalesce(current_version,0)<>expected then raise exception 'VERSION_CONFLICT'; end if;
  insert into public.caisse_products(id,name,reference,category,price_cents,vat_bps,accounting_group,active)
  values(entity,trim(p->>'name'),coalesce(p->>'reference',''),p->>'category',(p->>'price_cents')::integer,(p->>'vat_bps')::integer,p->>'accounting_group',coalesce((p->>'active')::boolean,true))
  on conflict(id) do update set name=excluded.name,reference=case when p ? 'reference' then excluded.reference else caisse_products.reference end,category=excluded.category,price_cents=excluded.price_cents,vat_bps=excluded.vat_bps,accounting_group=excluded.accounting_group,active=excluded.active,version=caisse_products.version+1,updated_at=now();
  select to_jsonb(c) into after_value from public.caisse_products c where id=entity;
  result_value:=jsonb_build_object('id',entity,'version',after_value->'version');
 elsif kind='save_table' then
  if role_name<>'admin' then raise exception 'ADMIN_REQUIRED' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended(entity::text,4));
  select version,to_jsonb(c) into current_version,previous from public.caisse_tables c where id=entity for update;
  if coalesce(current_version,0)<>expected then raise exception 'VERSION_CONFLICT'; end if;
  insert into public.caisse_tables(id,label,seats,active) values(entity,trim(p->>'label'),(p->>'seats')::integer,coalesce((p->>'active')::boolean,true))
  on conflict(id) do update set label=excluded.label,seats=excluded.seats,active=excluded.active,version=caisse_tables.version+1,updated_at=now();
  select to_jsonb(c) into after_value from public.caisse_tables c where id=entity;
  result_value:=jsonb_build_object('id',entity,'version',after_value->'version');
 elsif kind='save_access' then
  if auth.uid() is null then raise exception 'AUTHENTICATED_ADMIN_REQUIRED' using errcode='42501'; end if;
  if role_name<>'admin' then raise exception 'ADMIN_REQUIRED' using errcode='42501'; end if;
  email_value:=lower(trim(p->>'email'));
  -- Serialize access changes to preserve the final active administrator.
  perform pg_advisory_xact_lock(4135271);
  select version,to_jsonb(a) into current_version,previous from public.caisse_access a where email=email_value for update;
  if coalesce(current_version,0)<>expected then raise exception 'VERSION_CONFLICT'; end if;
  if previous->>'role'='admin' and (p->>'role'<>'admin' or not coalesce((p->>'active')::boolean,true)) and not exists(select 1 from public.caisse_access where role='admin' and active and email<>email_value) then raise exception 'LAST_ADMIN'; end if;
  insert into public.caisse_access(email,name,role,active) values(email_value,coalesce(p->>'name',''),p->>'role',coalesce((p->>'active')::boolean,true))
  on conflict(email) do update set name=excluded.name,role=excluded.role,active=excluded.active,version=caisse_access.version+1,updated_at=now();
  select to_jsonb(a) into after_value from public.caisse_access a where email=email_value;
  result_value:=jsonb_build_object('id',entity,'version',after_value->'version');
 else raise exception 'UNKNOWN_OPERATION';
 end if;
 insert into public.caisse_operations(id,actor_id,body,result) values(op_id,actor,op,result_value);
 insert into public.caisse_events(operation_id,order_id,actor_id,kind,before_state,after_state)
 values(op_id,case when kind in ('save_order','pay','cancel_order') then entity else null end,actor,kind,previous,after_value);
 return result_value;
end $function$
;
CREATE OR REPLACE FUNCTION caisse_private.apply_operation(op jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 actor uuid:=coalesce(auth.uid(),caisse_private.public_actor());
 opid uuid:=(op->>'id')::uuid; kind text:=op->>'kind'; entity uuid:=(op->>'entityId')::uuid;
 p jsonb:=op->'payload'; expected integer:=(op->>'baseVersion')::integer;
 existing public.caisse_operations; o public.caisse_orders; t public.caisse_tables; s public.caisse_table_sessions;
 tid uuid; own_table boolean:=false; before_value jsonb; after_value jsonb; result_value jsonb;
 total bigint; paid bigint;
begin
 if actor is null or caisse_private.my_role() is null then raise exception 'ACCESS_DENIED' using errcode='42501'; end if;
 if opid is null or entity is null or kind is null or p is null then raise exception 'INVALID_OPERATION'; end if;
 if kind not in ('save_table','save_order','pay','cancel_order','correct_line','launch_service','release_table') then return caisse_private.apply_operation_before_room(op); end if;
 perform pg_advisory_xact_lock(hashtextextended(opid::text,0));
 select * into existing from public.caisse_operations where id=opid;
 if found then
  if existing.actor_id<>actor or existing.body<>op then raise exception 'IDEMPOTENCY_KEY_REUSED'; end if;
  return existing.result;
 end if;
 if kind='release_table' then
  select * into s from public.caisse_table_sessions where id=entity;
  if not found then raise exception 'TABLE_SESSION_NOT_FOUND'; end if;
  tid:=s.table_id;
 elsif kind='save_table' then tid:=entity;
 else
  select * into o from public.caisse_orders where id=entity;
  tid:=case when kind='save_order' then nullif(p->>'table_id','')::uuid else o.table_id end;
  if kind='save_order' and o.id is not null and o.table_id is distinct from tid
   and exists(select 1 from public.caisse_table_sessions where order_id=o.id) then raise exception 'TABLE_ORDER_MOVE_BLOCKED'; end if;
 end if;
 if tid is not null then
  perform pg_advisory_xact_lock(hashtextextended(tid::text,9));
  select * into t from public.caisse_tables where id=tid;
  own_table:=t.id is not null and coalesce(t.external_table_id,'') not like 'dipsy-tables:%';
 end if;
 if kind='save_table' then
  if p->>'active'='false' and exists(select 1 from public.caisse_table_sessions where table_id=tid and released_at is null) then raise exception 'TABLE_OCCUPIED'; end if;
  return caisse_private.apply_operation_before_room(op);
 end if;
 if kind='release_table' then
  perform pg_advisory_xact_lock(hashtextextended(s.order_id::text,1));
  select * into s from public.caisse_table_sessions where id=entity for update;
  select * into o from public.caisse_orders where id=s.order_id for update;
  if expected is distinct from s.version or (p->>'order_version')::integer is distinct from o.version then raise exception 'VERSION_CONFLICT'; end if;
  if s.released_at is not null then raise exception 'TABLE_ALREADY_RELEASED'; end if;
  select coalesce(sum(total_cents),0) into total from public.caisse_order_lines where order_id=o.id;
  select coalesce(sum(amount_cents),0) into paid from caisse_private.cash_payments() where order_id=o.id;
  if o.status<>'paid' or total<=0 or paid<>total then raise exception 'TABLE_NOT_SETTLED'; end if;
  before_value:=to_jsonb(s);
  update public.caisse_table_sessions set released_at=now(),version=version+1,updated_at=now() where id=s.id returning to_jsonb(caisse_table_sessions) into after_value;
  result_value:=jsonb_build_object('id',s.id,'version',after_value->'version');
 elsif kind='launch_service' then
  if not own_table then raise exception 'INDEPENDENT_TABLE_REQUIRED'; end if;
  perform pg_advisory_xact_lock(hashtextextended(entity::text,1));
  select * into o from public.caisse_orders where id=entity for update;
  select * into s from public.caisse_table_sessions where order_id=entity and released_at is null for update;
  if s.id is null then raise exception 'TABLE_SESSION_NOT_FOUND'; end if;
  if expected is distinct from o.version then raise exception 'VERSION_CONFLICT'; end if;
  if o.status in ('paid','cancelled') then raise exception 'ORDER_LOCKED'; end if;
  if not exists(select 1 from public.caisse_order_lines where order_id=entity) then raise exception 'EMPTY_ORDER'; end if;
  before_value:=jsonb_build_object('order',to_jsonb(o),'session',to_jsonb(s));
  update public.caisse_orders set status='due',version=version+1,updated_at=now() where id=entity;
  update public.caisse_table_sessions set launched_at=coalesce(launched_at,now()),version=version+1,updated_at=now() where id=s.id;
  select jsonb_build_object('order',to_jsonb(x),'session',(select to_jsonb(z) from public.caisse_table_sessions z where z.id=s.id)) into after_value from public.caisse_orders x where x.id=entity;
  result_value:=jsonb_build_object('id',entity,'version',after_value->'order'->'version');
 else
  if own_table and kind='save_order' and o.reservation_id is null then
   if not t.active then raise exception 'TABLE_UNAVAILABLE'; end if;
   select * into s from public.caisse_table_sessions where table_id=tid and released_at is null;
   if s.id is not null and s.order_id<>entity then raise exception 'TABLE_BUSY'; end if;
   if exists(select 1 from public.caisse_table_sessions where order_id=entity and released_at is not null) then raise exception 'TABLE_ALREADY_RELEASED'; end if;
  end if;
  -- Removing the final article is a valid automatic save of an unpaid draft.
  if kind='save_order' and o.id is not null and o.reservation_id is null and jsonb_typeof(p->'lines')='array' and jsonb_array_length(p->'lines')=0 then
   perform pg_advisory_xact_lock(hashtextextended(entity::text,1));
   select * into o from public.caisse_orders where id=entity for update;
   if expected is distinct from o.version then raise exception 'VERSION_CONFLICT'; end if;
   if o.status in ('paid','cancelled') then raise exception 'ORDER_LOCKED'; end if;
   if exists(select 1 from public.caisse_payments where order_id=entity) then raise exception 'ORDER_HAS_PAYMENTS'; end if;
   if coalesce(p->>'status','open') not in ('open','due') then raise exception 'INVALID_STATUS'; end if;
   if tid is not null and not own_table then raise exception 'RESERVATION_USE_BRIDGE'; end if;
   if exists(select 1 from public.caisse_clients where id=nullif(p->>'client_id','')::uuid and reservation_id is not null) then raise exception 'RESERVATION_USE_BRIDGE'; end if;
   before_value:=jsonb_build_object('order',to_jsonb(o),'lines',(select jsonb_agg(l) from public.caisse_order_lines l where order_id=entity));
   delete from public.caisse_order_lines where order_id=entity;
   update public.caisse_orders set table_id=tid,client_id=nullif(p->>'client_id','')::uuid,label=coalesce(p->>'label',''),status=p->>'status',version=version+1,updated_at=now() where id=entity;
   select jsonb_build_object('order',to_jsonb(x),'lines','[]'::jsonb) into after_value from public.caisse_orders x where id=entity;
   result_value:=jsonb_build_object('id',entity,'version',after_value->'order'->'version');
  else
   result_value:=caisse_private.apply_operation_before_room(op);
  end if;
  if own_table and kind='save_order' and o.reservation_id is null and s.id is null then
   insert into public.caisse_table_sessions(table_id,order_id,created_by,launched_at)
    values(tid,entity,actor,case when p->>'status'='due' then now() end);
  elsif own_table and kind='save_order' and p->>'status'='due' then
   update public.caisse_table_sessions set launched_at=coalesce(launched_at,now()),updated_at=now() where order_id=entity and released_at is null;
  elsif own_table and kind='cancel_order' then
   update public.caisse_table_sessions set released_at=now(),version=version+1,updated_at=now() where order_id=entity and released_at is null;
  end if;
  -- Delegated financial operations have already stored their immutable journal.
  if before_value is null then return result_value; end if;
 end if;
 insert into public.caisse_operations(id,actor_id,body,result) values(opid,actor,op,result_value);
 insert into public.caisse_events(operation_id,order_id,actor_id,kind,before_state,after_state)
  values(opid,case when kind='release_table' then s.order_id else entity end,actor,kind,before_value,after_value);
 return result_value;
end $function$
;
