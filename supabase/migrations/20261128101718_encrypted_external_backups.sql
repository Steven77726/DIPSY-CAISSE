-- A transactional outbox keeps closing snapshots even when the external archive is unavailable.
create table public.caisse_backup_jobs(
 id uuid primary key default gen_random_uuid(),service_id uuid references public.caisse_services(id),
 kind text not null check(kind in('daily','closure','manual')),dedupe_key text not null unique,
 status text not null default 'pending' check(status in('pending','processing','complete','failed')),
 attempts integer not null default 0,created_at timestamptz not null default now(),completed_at timestamptz,
 retry_at timestamptz not null default now(),lease_until timestamptz,last_error text,
 sha256 text,external_url text,check(sha256 is null or length(sha256)=64)
);
create index caisse_backup_jobs_service_idx on public.caisse_backup_jobs(service_id);
create index caisse_backup_jobs_work_idx on public.caisse_backup_jobs(status,retry_at,created_at);
alter table public.caisse_backup_jobs enable row level security;
revoke all on public.caisse_backup_jobs from public,anon,authenticated;
grant select on public.caisse_backup_jobs to anon,authenticated;
create policy caisse_read on public.caisse_backup_jobs for select to anon,authenticated using((select caisse_private.my_role()) is not null);
alter publication supabase_realtime add table public.caisse_backup_jobs;
create table caisse_private.backup_config(id boolean primary key default true check(id),enabled boolean not null default false,public_key text not null);
create table caisse_private.backup_payloads(job_id uuid primary key references public.caisse_backup_jobs(id),snapshot jsonb,ciphertext bytea,plain_sha256 text,check(snapshot is not null or ciphertext is not null));
alter table caisse_private.backup_config enable row level security;
alter table caisse_private.backup_payloads enable row level security;
create policy backup_internal_only on caisse_private.backup_config for all to public using(false) with check(false);
create policy backup_internal_only on caisse_private.backup_payloads for all to public using(false) with check(false);
revoke all on caisse_private.backup_config,caisse_private.backup_payloads from public,anon,authenticated;
-- The public encryption key is installed below. Its private counterpart is never uploaded.
create function caisse_private.full_cash_snapshot() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare t record;parts text:='';result jsonb;begin
 for t in select c.relname from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r' and(c.relname like 'caisse_%' or c.relname like 'dipsy_%') order by c.relname loop
  parts:=parts||case when parts='' then '' else ',' end||format('%L,(select coalesce(jsonb_agg(x),''[]''::jsonb) from public.%I x)',t.relname,t.relname);
 end loop;
 -- All application rows are read by ONE SQL statement / MVCC snapshot. Never recursively archive backups.
 execute 'select jsonb_build_object(''format'',''dipsy-complete-cash-v3'',''taken_at'',now(),''auth_subject_ids'',(select coalesce(jsonb_agg(id),''[]''::jsonb) from auth.users),''tables'',jsonb_build_object('||parts||'),''functions'',(select jsonb_agg(pg_get_functiondef(p.oid)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname=''caisse_private'' or n.nspname=''public'' and(p.proname like ''caisse_%'' or p.proname like ''dipsy_%'')),''indexes'',(select jsonb_agg(to_jsonb(i)) from pg_indexes i where i.schemaname=''public'' and(i.tablename like ''caisse_%'' or i.tablename like ''dipsy_%'')),''constraints'',(select jsonb_agg(jsonb_build_object(''table'',c.conrelid::regclass::text,''name'',c.conname,''definition'',pg_get_constraintdef(c.oid))) from pg_constraint c join pg_class t on t.oid=c.conrelid join pg_namespace n on n.oid=t.relnamespace where n.nspname=''public'' and(t.relname like ''caisse_%'' or t.relname like ''dipsy_%'')),''realtime'',(select coalesce(jsonb_agg(tablename),''[]''::jsonb) from pg_publication_tables where pubname=''supabase_realtime'' and schemaname=''public'' and(tablename like ''caisse_%'' or tablename like ''dipsy_%'')),''policies'',(select jsonb_agg(to_jsonb(p)) from pg_policies p where p.schemaname=''public'' and(p.tablename like ''caisse_%'' or p.tablename like ''dipsy_%'')))' into result;
 return result;
end $$;
revoke all on function caisse_private.full_cash_snapshot() from public,anon,authenticated;
create function caisse_private.enqueue_backup(k text,sid uuid,key text) returns uuid language plpgsql security definer set search_path='' as $$
declare jid uuid;begin
 insert into public.caisse_backup_jobs(kind,service_id,dedupe_key) values(k,sid,key) on conflict(dedupe_key) do nothing returning id into jid;
 if jid is null then select id into jid from public.caisse_backup_jobs where dedupe_key=key;return jid;end if;
 insert into caisse_private.backup_payloads(job_id,snapshot) values(jid,caisse_private.full_cash_snapshot());return jid;
end $$;
revoke all on function caisse_private.enqueue_backup(text,uuid,text) from public,anon,authenticated;
create function caisse_private.backup_after_closing() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.kind='close_service' then perform caisse_private.enqueue_backup('closure',new.service_id,'closure:'||new.service_id::text);end if;return null;
end $$;
revoke all on function caisse_private.backup_after_closing() from public,anon,authenticated;
create trigger caisse_backup_on_close after insert on public.caisse_events for each row execute function caisse_private.backup_after_closing();
create function caisse_private.backup_worker_pull() returns jsonb language plpgsql security definer set search_path='' as $$
declare j public.caisse_backup_jobs;b caisse_private.backup_payloads;cfg caisse_private.backup_config;cipher bytea;plain jsonb;begin
 select * into cfg from caisse_private.backup_config where id;
 if not coalesce(cfg.enabled,false) then raise exception 'BACKUPS_NOT_CONFIGURED';end if;
 perform caisse_private.enqueue_backup('daily',null,'daily:'||(now() at time zone 'Europe/Paris')::date::text);
 select * into j from public.caisse_backup_jobs where(status in('pending','failed') and retry_at<=now() or status='processing' and lease_until<now()) order by created_at,id for update skip locked limit 1;
 if j.id is null then return jsonb_build_object('empty',true);end if;
 update public.caisse_backup_jobs set status='processing',attempts=attempts+1,lease_until=now()+interval '10 minutes',last_error=null where id=j.id;
 select * into b from caisse_private.backup_payloads where job_id=j.id;
 begin
  -- A restored outbox can rebuild its copy from the restored financial data and frozen closures.
  if b.job_id is null then insert into caisse_private.backup_payloads(job_id,snapshot) values(j.id,caisse_private.full_cash_snapshot()) returning * into b;end if;
  if b.ciphertext is null then
   plain:=b.snapshot;cipher:=extensions.pgp_pub_encrypt(plain::text,extensions.dearmor(cfg.public_key),'cipher-algo=aes256,compress-algo=1,compress-level=9');
   update caisse_private.backup_payloads set ciphertext=cipher,plain_sha256=encode(sha256(convert_to(plain::text,'UTF8')),'hex') where job_id=j.id;
   update public.caisse_backup_jobs set sha256=encode(sha256(cipher),'hex') where id=j.id;
  else cipher:=b.ciphertext;end if;
  return jsonb_build_object('id',j.id,'kind',j.kind,'service_id',j.service_id,'created_at',j.created_at,'plain_sha256',(select plain_sha256 from caisse_private.backup_payloads where job_id=j.id),'sha256',encode(sha256(cipher),'hex'),'ciphertext',encode(cipher,'base64'));
 exception when others then
  update public.caisse_backup_jobs set status='failed',lease_until=null,retry_at=now()+interval '15 minutes',last_error='La préparation chiffrée a échoué. Nouvelle tentative automatique.' where id=j.id;
  return jsonb_build_object('failed',true,'id',j.id);
 end;
end $$;
revoke all on function caisse_private.backup_worker_pull() from public,anon,authenticated;
create function public.caisse_backup_worker_pull() returns jsonb language sql security invoker set search_path='' as $$select caisse_private.backup_worker_pull()$$;
revoke all on function public.caisse_backup_worker_pull() from public,anon,authenticated;
grant usage on schema caisse_private to service_role;
grant execute on function caisse_private.backup_worker_pull(),public.caisse_backup_worker_pull() to service_role;
create function caisse_private.backup_worker_result(jid uuid,digest text,url text,success boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare j public.caisse_backup_jobs;begin
 select * into j from public.caisse_backup_jobs where id=jid for update;if j.id is null then raise exception 'BACKUP_NOT_FOUND';end if;
 if j.status='complete' then return jsonb_build_object('id',jid,'status','complete');end if;
 if success then
  if j.sha256 is null or digest is distinct from j.sha256 or not exists(select 1 from caisse_private.backup_payloads where job_id=jid and ciphertext is not null) or url is null or url !~ '^https://github.com/Steven77726/DIPSY-CAISSE/actions/runs/[0-9]+/artifacts/[0-9]+$' then raise exception 'BACKUP_PROOF_MISMATCH';end if;
  update public.caisse_backup_jobs set status='complete',completed_at=now(),lease_until=null,last_error=null,external_url=url where id=jid;
  -- Remove the redundant plaintext ONLY after the authenticated worker confirms the encrypted external copy.
  update caisse_private.backup_payloads set snapshot=null where job_id=jid and ciphertext is not null;
 else update public.caisse_backup_jobs set status='failed',lease_until=null,retry_at=now()+interval '15 minutes',last_error='Copie externe non confirmée. Nouvelle tentative automatique.' where id=jid;end if;
 return jsonb_build_object('id',jid,'status',case when success then 'complete' else 'failed' end);
end $$;
revoke all on function caisse_private.backup_worker_result(uuid,text,text,boolean) from public,anon,authenticated;
create function public.caisse_backup_worker_result(jid uuid,digest text,url text,success boolean) returns jsonb language sql security invoker set search_path='' as $$select caisse_private.backup_worker_result(jid,digest,url,success)$$;
revoke all on function public.caisse_backup_worker_result(uuid,text,text,boolean) from public,anon,authenticated;
grant execute on function caisse_private.backup_worker_result(uuid,text,text,boolean),public.caisse_backup_worker_result(uuid,text,text,boolean) to service_role;
create function caisse_private.retry_backup(jid uuid) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if (select caisse_private.my_role()) is distinct from 'admin' then raise exception 'ADMIN_REQUIRED';end if;
 update public.caisse_backup_jobs set status='pending',retry_at=now(),lease_until=null where id=jid and status='failed';
 return jsonb_build_object('id',jid,'queued',exists(select 1 from public.caisse_backup_jobs where id=jid and status='pending'));
end $$;
revoke all on function caisse_private.retry_backup(uuid) from public;
grant execute on function caisse_private.retry_backup(uuid) to anon,authenticated;
create function public.caisse_retry_backup(jid uuid) returns jsonb language sql security invoker set search_path='' as $$select caisse_private.retry_backup(jid)$$;
revoke all on function public.caisse_retry_backup(uuid) from public;
grant execute on function public.caisse_retry_backup(uuid) to anon,authenticated;

insert into caisse_private.backup_config(id,enabled,public_key) values(true,true,$dipsy_backup_public$-----BEGIN PGP PUBLIC KEY BLOCK-----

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
=nb8O
-----END PGP PUBLIC KEY BLOCK-----
$dipsy_backup_public$);

CREATE OR REPLACE FUNCTION public.caisse_snapshot()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select jsonb_build_object('schema_version',3,
 'backup_jobs',(select coalesce(jsonb_agg(j order by created_at desc),'[]') from public.caisse_backup_jobs j),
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
