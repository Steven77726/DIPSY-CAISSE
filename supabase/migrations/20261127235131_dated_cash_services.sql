-- Additive service ownership. Cash amounts, payment UUIDs and operation bodies stay intact.
-- The coherent private safety copy is installed by the preceding migration.
lock table public.caisse_tables,public.caisse_orders,public.caisse_order_lines,public.caisse_payments,public.caisse_table_sessions in share row exclusive mode;
insert into caisse_private.migration_backups(tag,payload)
select 'immediately_before_dated_cash_services',jsonb_build_object('format','dipsy-pre-services-v1','taken_at',now(),
 'schema_commit','3462dc379649ef1caa4340c5ad104ed8d58eaff8',
 'auth_subject_ids',(select coalesce(jsonb_agg(id),'[]') from auth.users),
 'tables',jsonb_build_object(
 'caisse_access',(select coalesce(jsonb_agg(x),'[]') from public.caisse_access x),
 'caisse_products',(select coalesce(jsonb_agg(x),'[]') from public.caisse_products x),
 'caisse_tables',(select coalesce(jsonb_agg(x),'[]') from public.caisse_tables x),
 'dipsy_tables_state',(select coalesce(jsonb_agg(x),'[]') from public.dipsy_tables_state x),
 'dipsy_reservations',(select coalesce(jsonb_agg(x),'[]') from public.dipsy_reservations x),
 'caisse_clients',(select coalesce(jsonb_agg(x),'[]') from public.caisse_clients x),
 'caisse_orders',(select coalesce(jsonb_agg(x),'[]') from public.caisse_orders x),
 'caisse_order_lines',(select coalesce(jsonb_agg(x),'[]') from public.caisse_order_lines x),
 'caisse_operations',(select coalesce(jsonb_agg(x),'[]') from public.caisse_operations x),
 'caisse_payments',(select coalesce(jsonb_agg(x),'[]') from public.caisse_payments x),
 'caisse_events',(select coalesce(jsonb_agg(x),'[]') from public.caisse_events x),
 'caisse_runtime',(select coalesce(jsonb_agg(x),'[]') from public.caisse_runtime x),
 'dipsy_tables_imports',(select coalesce(jsonb_agg(x),'[]') from public.dipsy_tables_imports x),
 'dipsy_bridge_operations',(select coalesce(jsonb_agg(x),'[]') from public.dipsy_bridge_operations x),
 'caisse_reservation_cases',(select coalesce(jsonb_agg(x),'[]') from public.caisse_reservation_cases x),
 'caisse_table_sessions',(select coalesce(jsonb_agg(x),'[]') from public.caisse_table_sessions x),
 'caisse_product_order',(select coalesce(jsonb_agg(x),'[]') from public.caisse_product_order x)),
 'functions',(select jsonb_agg(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='caisse_private' or n.nspname='public' and (p.proname like 'caisse_%' or p.proname like 'dipsy_%')));
create temporary table caisse_before_service_upgrade on commit drop as
select
 (select md5(coalesce(jsonb_agg(to_jsonb(p) order by id)::text,'')) from public.caisse_payments p) payments,
 (select md5(coalesce(jsonb_agg(to_jsonb(l) order by id)::text,'')) from public.caisse_order_lines l) lines,
 (select md5(coalesce(jsonb_agg(to_jsonb(o)-'table_id' order by id)::text,'')) from public.caisse_orders o) orders,
 (select md5(coalesce(jsonb_agg(to_jsonb(o) order by id)::text,'')) from public.caisse_operations o) operations,
 (select md5(coalesce(jsonb_agg(to_jsonb(r) order by reservation_id)::text,'')) from public.dipsy_reservations r) reservations;
create table public.caisse_services (
 id uuid primary key default gen_random_uuid(), business_date date not null,
 name text not null check(length(trim(name)) between 1 and 80),
 status text not null default 'open' check(status in ('open','closed')),
 version integer not null default 1 check(version>0), imported boolean not null default false,
 created_by uuid references auth.users(id), created_at timestamptz not null default now(),
 closed_at timestamptz, closed_by uuid references auth.users(id),
 check((status='closed')=(closed_at is not null)),
 check(business_date between date '0001-01-01' and date '9999-12-31')
);
create unique index caisse_services_date_name_key on public.caisse_services(business_date,lower(trim(name)));
create index caisse_services_status_date_idx on public.caisse_services(status,business_date desc);
create index caisse_services_creator_idx on public.caisse_services(created_by);
create index caisse_services_closer_idx on public.caisse_services(closed_by);
create table public.caisse_service_closures (
 service_id uuid primary key references public.caisse_services(id),
 operation_id uuid not null unique references public.caisse_operations(id) deferrable initially deferred,
 report jsonb not null, sha256 text not null check(length(sha256)=64),
 closed_at timestamptz not null default now(), closed_by uuid not null references auth.users(id)
);
create index caisse_closures_actor_idx on public.caisse_service_closures(closed_by);
alter table public.caisse_tables add column service_id uuid references public.caisse_services(id);
alter table public.caisse_tables add column origin_table_id uuid references public.caisse_tables(id);
alter table public.caisse_orders add column service_id uuid references public.caisse_services(id);
alter table public.caisse_orders add column legacy_table_id uuid references public.caisse_tables(id);
alter table public.caisse_payments add column service_id uuid references public.caisse_services(id);
alter table public.caisse_table_sessions add column service_id uuid references public.caisse_services(id);
alter table public.caisse_operations add column service_id uuid references public.caisse_services(id);
alter table public.caisse_events add column service_id uuid references public.caisse_services(id);
-- Historical receipts are grouped by reservation date where known, otherwise their Paris creation date.
insert into public.caisse_services(business_date,name,imported)
 select distinct coalesce(reservation_visit_date,(created_at at time zone 'Europe/Paris')::date),'Service existant',true from public.caisse_orders;
insert into public.caisse_services(business_date,name,imported)
 select (now() at time zone 'Europe/Paris')::date,'Service existant',true
 where not exists(select 1 from public.caisse_services where business_date=(now() at time zone 'Europe/Paris')::date);
update public.caisse_orders o set service_id=s.id from public.caisse_services s
 where s.imported and s.business_date=coalesce(o.reservation_visit_date,(o.created_at at time zone 'Europe/Paris')::date);
-- Keep each original table UUID with its current occupancy, or its most recent receipt.
update public.caisse_tables t set service_id=coalesce(
 (select o.service_id from public.caisse_table_sessions x join public.caisse_orders o on o.id=x.order_id where x.table_id=t.id and x.released_at is null order by x.created_at desc limit 1),
 (select o.service_id from public.caisse_orders o where o.table_id=t.id order by o.created_at desc,o.id limit 1),
 (select id from public.caisse_services where imported and business_date=(now() at time zone 'Europe/Paris')::date))
 where coalesce(t.external_table_id,'') not like 'dipsy-tables:%';
-- Clone only independent historical table instances. Original UUIDs remain recorded on the receipt.
insert into public.caisse_tables(id,label,seats,active,version,service_id,origin_table_id,updated_at)
 select gen_random_uuid(),t.label,t.seats,false,t.version,o.service_id,t.id,t.updated_at
 from public.caisse_orders o join public.caisse_tables t on t.id=o.table_id
 where t.service_id is not null and t.service_id<>o.service_id group by t.id,o.service_id;
update public.caisse_orders o set legacy_table_id=o.table_id,table_id=t.id
 from public.caisse_tables t where t.origin_table_id=o.table_id and t.service_id=o.service_id;
update public.caisse_payments p set service_id=o.service_id from public.caisse_orders o where o.id=p.order_id;
update public.caisse_table_sessions x set service_id=o.service_id,table_id=o.table_id from public.caisse_orders o where o.id=x.order_id;
update public.caisse_operations x set service_id=coalesce(
 (select service_id from public.caisse_orders where id=(x.body->>'entityId')::uuid),
 (select service_id from public.caisse_tables where id=(x.body->>'entityId')::uuid),
 (select service_id from public.caisse_table_sessions where id=(x.body->>'entityId')::uuid));
update public.caisse_events e set service_id=x.service_id from public.caisse_operations x where x.id=e.operation_id;
set constraints all immediate;
alter table public.caisse_orders alter column service_id set not null;
alter table public.caisse_payments alter column service_id set not null;
alter table public.caisse_table_sessions alter column service_id set not null;
alter table public.caisse_orders add constraint caisse_order_service_identity unique(id,service_id);
alter table public.caisse_payments add constraint caisse_payment_service_order foreign key(order_id,service_id) references public.caisse_orders(id,service_id);
alter table public.caisse_table_sessions add constraint caisse_occupancy_service_order foreign key(order_id,service_id) references public.caisse_orders(id,service_id);
drop index public.caisse_tables_label_key;
create unique index caisse_tables_label_key on public.caisse_tables(service_id,label) nulls not distinct where active;
create index caisse_tables_service_idx on public.caisse_tables(service_id);
create index caisse_tables_origin_idx on public.caisse_tables(origin_table_id);
create index caisse_orders_service_date_idx on public.caisse_orders(service_id,created_at desc);
create index caisse_orders_legacy_table_idx on public.caisse_orders(legacy_table_id);
create index caisse_payments_service_idx on public.caisse_payments(service_id,created_at);
create index caisse_payments_order_service_idx on public.caisse_payments(order_id,service_id);
create index caisse_table_sessions_service_idx on public.caisse_table_sessions(service_id);
create index caisse_table_sessions_order_service_idx on public.caisse_table_sessions(order_id,service_id);
create index caisse_operations_service_idx on public.caisse_operations(service_id);
create index caisse_events_service_idx on public.caisse_events(service_id,created_at);
-- A fully settled table is available immediately; old receipts are never reused.
update public.caisse_table_sessions x set released_at=now(),version=x.version+1,updated_at=now()
 from public.caisse_orders o where o.id=x.order_id and o.status='paid' and x.released_at is null
 and (select coalesce(sum(l.total_cents),0) from public.caisse_order_lines l where l.order_id=o.id)>0
 and (select coalesce(sum(l.total_cents),0) from public.caisse_order_lines l where l.order_id=o.id)=(select coalesce(sum(p.amount_cents),0) from public.caisse_payments p where p.order_id=o.id);

do $$ declare t text; begin
 foreach t in array array['caisse_services','caisse_service_closures'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public,anon,authenticated',t);
  execute format('grant select on public.%I to anon,authenticated',t);
  execute format('create policy caisse_read on public.%I for select to anon,authenticated using ((select caisse_private.my_role()) is not null)',t);
  execute format('alter publication supabase_realtime add table public.%I',t);
 end loop;
end $$;
-- Legacy reservation creation retains the bridge and its source date without changing Tables.
create function caisse_private.reservation_cash_service(d date) returns uuid language plpgsql security definer set search_path='' as $$
declare sid uuid;begin
 perform pg_advisory_xact_lock(hashtextextended('cash-day:'||d::text,21));
 select id into sid from public.caisse_services where business_date=d and status='open' order by imported desc,created_at,id limit 1;
 if sid is null then
  if exists(select 1 from public.caisse_services where business_date=d) then raise exception 'SERVICE_CLOSED';end if;
  insert into public.caisse_services(business_date,name,created_by) values(d,'Réservations',coalesce(auth.uid(),caisse_private.public_actor())) returning id into sid;
 end if;return sid;
end $$;
revoke all on function caisse_private.reservation_cash_service(date) from public,anon,authenticated;
-- Database-level ownership and closure guards also protect old application/bridge paths.
create function caisse_private.guard_cash_row() returns trigger language plpgsql security definer set search_path='' as $$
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
  if tg_op='UPDATE' and new.order_id<>old.order_id then raise exception 'SERVICE_IMMUTABLE';end if;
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
end $$;
revoke all on function caisse_private.guard_cash_row() from public,anon,authenticated;
create function caisse_private.touch_cash_service() returns trigger language plpgsql security definer set search_path='' as $$
declare sid uuid;oid uuid;begin
 if tg_table_name='caisse_orders' and tg_op='UPDATE' and (to_jsonb(new)->>'reservation_id') is not null and
 (to_jsonb(new)-array['table_id','label','reservation_visit_date','version','updated_at'])=(to_jsonb(old)-array['table_id','label','reservation_visit_date','version','updated_at']) then return null;end if;
 if tg_table_name in ('caisse_tables','caisse_orders','caisse_payments','caisse_table_sessions') then
  sid:=case when tg_op='DELETE' then old.service_id else new.service_id end;
 else oid:=case when tg_op='DELETE' then old.order_id else new.order_id end;select service_id into sid from public.caisse_orders where id=oid;end if;
 if sid is not null then update public.caisse_services set version=version+1 where id=sid and status='open';end if;
 return null;
end $$;
revoke all on function caisse_private.touch_cash_service() from public,anon,authenticated;
do $$ declare t text;begin
 foreach t in array array['caisse_tables','caisse_orders','caisse_order_lines','caisse_payments','caisse_table_sessions'] loop
  execute format('create trigger caisse_service_guard before insert or update or delete on public.%I for each row execute function caisse_private.guard_cash_row()',t);
  execute format('create trigger caisse_service_touch after insert or update or delete on public.%I for each row execute function caisse_private.touch_cash_service()',t);
 end loop;
end $$;
create function caisse_private.auto_release_paid_table() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.status='paid' and old.status is distinct from 'paid'
 and (select coalesce(sum(total_cents),0) from public.caisse_order_lines where order_id=new.id)>0
 and (select coalesce(sum(total_cents),0) from public.caisse_order_lines where order_id=new.id)=(select coalesce(sum(amount_cents),0) from public.caisse_payments where order_id=new.id) then
  update public.caisse_table_sessions set released_at=now(),version=version+1,updated_at=now() where order_id=new.id and released_at is null;
 end if;return null;
end $$;
revoke all on function caisse_private.auto_release_paid_table() from public,anon,authenticated;
create trigger caisse_auto_release after update of status on public.caisse_orders for each row execute function caisse_private.auto_release_paid_table();
create function caisse_private.guard_cash_closure() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_table_name='caisse_service_closures' then raise exception 'SERVICE_CLOSURE_IMMUTABLE';end if;
 if tg_op='DELETE' then raise exception 'SERVICE_HISTORY_IMMUTABLE';end if;
 if old.status='closed' then raise exception 'SERVICE_CLOSED';end if;
 if new.id<>old.id or new.business_date<>old.business_date then raise exception 'SERVICE_IMMUTABLE';end if;
 if new.status='closed' and not exists(select 1 from public.caisse_service_closures where service_id=new.id) then raise exception 'SERVICE_CLOSURE_REQUIRED';end if;
 return new;
end $$;
revoke all on function caisse_private.guard_cash_closure() from public,anon,authenticated;
create trigger caisse_service_closed_guard before update or delete on public.caisse_services for each row execute function caisse_private.guard_cash_closure();
create trigger caisse_closure_immutable before update or delete on public.caisse_service_closures for each row execute function caisse_private.guard_cash_closure();
-- A single statement builds the snapshot and the immutable full-settlement report.
create function caisse_private.cash_service_report(sid uuid) returns jsonb language sql stable security definer set search_path='' as $$
 with orders as (select * from public.caisse_orders where service_id=sid),
 lines as (select l.* from public.caisse_order_lines l join orders o on o.id=l.order_id),
 payments as (select * from public.caisse_payments where service_id=sid),
 sold as (select l.* from lines l join orders o on o.id=l.order_id where o.status='paid'),
 rates as (select vat_bps,sum(net_cents) net,sum(total_cents-net_cents) vat,sum(total_cents) gross from sold group by vat_bps),
 groups as (select accounting_group,sum(net_cents) net,sum(total_cents-net_cents) vat,sum(total_cents) gross from sold group by accounting_group)
 select jsonb_build_object('schema_version',1,'service',(select to_jsonb(s) from public.caisse_services s where s.id=sid),
 'summary',jsonb_build_object('net',(select coalesce(sum(net_cents),0) from sold),'vat',(select coalesce(sum(total_cents-net_cents),0) from sold),'gross',(select coalesce(sum(total_cents),0) from sold),
 'card',(select coalesce(sum(amount_cents),0) from payments where method='card'),'cash',(select coalesce(sum(amount_cents),0) from payments where method='cash'),
 'orders',(select count(*) from orders),'paid_orders',(select count(*) from orders where status='paid'),'cancelled_orders',(select count(*) from orders where status='cancelled'),
 'cancelled_gross',(select coalesce(sum(total_cents),0) from lines where order_id in(select id from orders where status='cancelled')),
 'mixed_orders',(select count(*) from(select order_id from payments group by order_id having count(distinct method)>1)x),
 'rates',(select coalesce(jsonb_agg(r order by vat_bps),'[]') from rates r),'groups',(select coalesce(jsonb_agg(g),'[]') from groups g)),
 'data',jsonb_build_object('orders',(select coalesce(jsonb_agg(o order by number),'[]') from orders o),'lines',(select coalesce(jsonb_agg(l),'[]') from lines l),
 'payments',(select coalesce(jsonb_agg(p order by created_at,id),'[]') from payments p),
 'tables',(select coalesce(jsonb_agg(t),'[]') from public.caisse_tables t where t.service_id=sid or t.id in(select table_id from orders)),
 'clients',(select coalesce(jsonb_agg(c),'[]') from public.caisse_clients c where c.id in(select client_id from orders))))
$$;
revoke all on function caisse_private.cash_service_report(uuid) from public,anon,authenticated;
-- V2 keeps the original operation body unchanged. The service binding is a separate immutable column.
create function caisse_private.apply_cash_service_operation(op jsonb,requested_service uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=coalesce(auth.uid(),caisse_private.public_actor());role_name text:=caisse_private.my_role();
 opid uuid:=(op->>'id')::uuid;entity uuid:=(op->>'entityId')::uuid;kind text:=op->>'kind';p jsonb:=op->'payload';
 expected integer:=(op->>'baseVersion')::integer;existing public.caisse_operations;s public.caisse_services;
 sid uuid;known_sid uuid;table_sid uuid;result_value jsonb;report_value jsonb;before_value jsonb;x public.caisse_table_sessions;o public.caisse_orders;
 delegated_op jsonb:=op;
 previous_context text:=current_setting('caisse.service_id',true);date_value date;
begin
 if actor is null or role_name is null then raise exception 'ACCESS_DENIED' using errcode='42501';end if;
 if opid is null or entity is null or kind is null or p is null then raise exception 'INVALID_OPERATION';end if;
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
  insert into public.caisse_services(id,business_date,name,created_by) values(entity,date_value,trim(p->>'name'),actor);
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
   (select coalesce(sum(total_cents),0) from public.caisse_order_lines where order_id=z.id)<>(select coalesce(sum(amount_cents),0) from public.caisse_payments where order_id=z.id)) then raise exception 'SERVICE_UNBALANCED';end if;
  report_value:=caisse_private.cash_service_report(sid);
  report_value:=jsonb_set(report_value,'{service}',to_jsonb(s)||jsonb_build_object('status','closed','closed_at',now(),'closed_by',actor,'version',s.version+1));
  insert into public.caisse_service_closures(service_id,operation_id,report,sha256,closed_by) values(sid,opid,report_value,encode(sha256(convert_to(report_value::text,'UTF8')),'hex'),actor);
  update public.caisse_services set status='closed',closed_at=now(),closed_by=actor,version=version+1 where id=sid returning jsonb_build_object('id',id,'version',version) into result_value;
  insert into public.caisse_operations(id,actor_id,body,result,service_id) values(opid,actor,op,result_value,sid);
  insert into public.caisse_events(operation_id,actor_id,kind,service_id,before_state,after_state) values(opid,actor,kind,sid,to_jsonb(s),jsonb_build_object('report_sha256',encode(sha256(convert_to(report_value::text,'UTF8')),'hex'),'summary',report_value->'summary'));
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
  update public.caisse_operations set service_id=sid,body=op where id=opid;
  update public.caisse_events set service_id=sid where operation_id=opid;
 end if;
 perform set_config('caisse.service_id',coalesce(previous_context,''),true);return result_value;
end $$;
revoke all on function caisse_private.apply_cash_service_operation(jsonb,uuid) from public;
grant execute on function caisse_private.apply_cash_service_operation(jsonb,uuid) to anon,authenticated;
create function public.caisse_apply_service_operation(op jsonb,service_id uuid) returns jsonb language sql security invoker set search_path='' as $$select caisse_private.apply_cash_service_operation(op,service_id)$$;
revoke all on function public.caisse_apply_service_operation(jsonb,uuid) from public;
grant execute on function public.caisse_apply_service_operation(jsonb,uuid) to anon,authenticated;
create or replace function public.caisse_apply_operation(op jsonb) returns jsonb language sql security invoker set search_path='' as $$select caisse_private.apply_cash_service_operation(op,null)$$;
create or replace function public.caisse_snapshot() returns jsonb language sql stable security invoker set search_path='' as $$
 select jsonb_build_object('schema_version',2,
 'services',(select coalesce(jsonb_agg(s order by business_date desc,created_at desc),'[]') from public.caisse_services s),
 'service_closures',(select coalesce(jsonb_agg(c order by closed_at desc),'[]') from public.caisse_service_closures c),
 'products',(select coalesce(jsonb_agg(p order by name),'[]') from public.caisse_products p),
 'product_order',(select coalesce(jsonb_agg(p order by category),'[]') from public.caisse_product_order p),
 'tables',(select coalesce(jsonb_agg(t order by label),'[]') from public.caisse_tables t),
 'clients',(select coalesce(jsonb_agg(c order by name),'[]') from public.caisse_clients c),
 'orders',(select coalesce(jsonb_agg(o order by created_at desc),'[]') from public.caisse_orders o),
 'lines',(select coalesce(jsonb_agg(l),'[]') from public.caisse_order_lines l),
 'payments',(select coalesce(jsonb_agg(p order by created_at desc),'[]') from public.caisse_payments p),
 'events',(select coalesce(jsonb_agg(e order by created_at desc),'[]') from public.caisse_events e),
 'access',(select coalesce(jsonb_agg(a order by email),'[]') from public.caisse_access a),
 'table_sessions',(select coalesce(jsonb_agg(s order by created_at desc),'[]') from public.caisse_table_sessions s),'server_time',now()) where (select caisse_private.my_role()) is not null
$$;

-- Fail the whole migration transaction if any historical financial value or UUID changed.
do $$ declare before_value record;begin
 select * into before_value from caisse_before_service_upgrade;
 if before_value.payments is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(p)-'service_id' order by id)::text,'')) from public.caisse_payments p)
 or before_value.lines is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(l) order by id)::text,'')) from public.caisse_order_lines l)
 or before_value.orders is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(o)-array['table_id','service_id','legacy_table_id'] order by id)::text,'')) from public.caisse_orders o)
 or before_value.operations is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(o)-'service_id' order by id)::text,'')) from public.caisse_operations o)
 or before_value.reservations is distinct from (select md5(coalesce(jsonb_agg(to_jsonb(r) order by reservation_id)::text,'')) from public.dipsy_reservations r) then raise exception 'SERVICE_MIGRATION_DATA_MISMATCH';end if;
end $$;
