-- A private coherent safety copy. No public application row is changed.
create table caisse_private.migration_backups (
 id uuid primary key default gen_random_uuid(), tag text not null unique,
 created_at timestamptz not null default now(), payload jsonb not null
);
alter table caisse_private.migration_backups enable row level security;
revoke all on caisse_private.migration_backups from public,anon,authenticated;
insert into caisse_private.migration_backups(tag,payload)
select 'before_dated_cash_services',jsonb_build_object('format','dipsy-pre-services-v1','taken_at',now(),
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

