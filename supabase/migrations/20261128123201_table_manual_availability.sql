-- Manual room availability is separate from immutable financial tickets.
alter table public.caisse_tables add column manual_occupied boolean not null default false;
alter table public.caisse_tables add column occupancy_marked_at timestamptz;
create function caisse_private.consume_table_marker() returns trigger language plpgsql security definer set search_path='' as $$
begin
 update public.caisse_tables set manual_occupied=false,occupancy_marked_at=null,version=version+1 where id=new.table_id and manual_occupied;
 return null;
end $$;
revoke all on function caisse_private.consume_table_marker() from public,anon,authenticated;
create trigger caisse_consume_table_marker after insert on public.caisse_table_sessions for each row execute function caisse_private.consume_table_marker();
create function caisse_private.set_table_availability(op jsonb,requested_service uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=coalesce(auth.uid(),caisse_private.public_actor());
 opid uuid:=(op->>'id')::uuid;entity uuid:=(op->>'entityId')::uuid;p jsonb:=op->'payload';
 prior public.caisse_operations;t public.caisse_tables;x public.caisse_table_sessions;
 before_value jsonb;result_value jsonb;occupied boolean;sid uuid;previous_context text:=current_setting('caisse.service_id',true);
begin
 if actor is null or (select caisse_private.my_role()) is distinct from 'admin' then raise exception 'ADMIN_REQUIRED' using errcode='42501';end if;
 if opid is null or entity is null or op->>'kind'<>'set_table_availability' or jsonb_typeof(p->'occupied') is distinct from 'boolean' or not(p?'session_id') then raise exception 'INVALID_OPERATION';end if;
 perform pg_advisory_xact_lock(hashtextextended(opid::text,0));select * into prior from public.caisse_operations where id=opid;
 if found then
  if prior.actor_id<>actor or prior.body<>op then raise exception 'IDEMPOTENCY_KEY_REUSED';end if;
  if requested_service is not null and prior.service_id is distinct from requested_service then raise exception 'SERVICE_MISMATCH';end if;
  return prior.result;
 end if;
 select service_id into sid from public.caisse_tables where id=entity;
 if sid is null then raise exception 'TABLE_NOT_FOUND';end if;
 if requested_service is not null and requested_service<>sid then raise exception 'SERVICE_MISMATCH';end if;
 perform pg_advisory_xact_lock(hashtextextended(sid::text,22));
 if not exists(select 1 from public.caisse_services where id=sid and status='open') then raise exception 'SERVICE_CLOSED';end if;
 perform set_config('caisse.service_id',sid::text,true);
 select * into t from public.caisse_tables where id=entity for update;
 if not t.active or coalesce(t.external_table_id,'') like 'dipsy-tables:%' then raise exception 'TABLE_UNAVAILABLE';end if;
 if t.version is distinct from (op->>'baseVersion')::integer then raise exception 'VERSION_CONFLICT';end if;
 select * into x from public.caisse_table_sessions where table_id=entity and released_at is null for update;
 if x.id is distinct from nullif(p->>'session_id','')::uuid then raise exception 'VERSION_CONFLICT';end if;
 occupied:=(p->>'occupied')::boolean;
 if occupied and x.id is not null then raise exception 'TABLE_BUSY';end if;
 before_value:=jsonb_build_object('table',to_jsonb(t),'occupation',case when x.id is null then null else to_jsonb(x) end);
 -- Releasing an occupation never changes its ticket, lines, payment rows or balance.
 if not occupied and x.id is not null then
  update public.caisse_table_sessions set released_at=now(),version=version+1,updated_at=now() where id=x.id;
 end if;
 update public.caisse_tables set manual_occupied=occupied,occupancy_marked_at=now(),version=version+1 where id=entity;
 select jsonb_build_object('id',id,'version',version,'occupied',manual_occupied,'retained_order_id',x.order_id) into result_value from public.caisse_tables where id=entity;
 insert into public.caisse_operations(id,actor_id,body,result,service_id) values(opid,actor,op,result_value,sid);
 insert into public.caisse_events(operation_id,order_id,actor_id,kind,service_id,before_state,after_state)
 values(opid,x.order_id,actor,'set_table_availability',sid,before_value,jsonb_build_object('table',(select to_jsonb(z) from public.caisse_tables z where id=entity),'retained_order_id',x.order_id));
 perform set_config('caisse.service_id',coalesce(previous_context,''),true);return result_value;
end $$;
revoke all on function caisse_private.set_table_availability(jsonb,uuid) from public,anon,authenticated;
do $upgrade$
declare definition text;anchor text:='if kind in(''transfer_items'',''transfer_order'',''merge_order'',''correct_payment'',''save_cash_control'')';begin
 select pg_get_functiondef('caisse_private.apply_cash_service_operation(jsonb,uuid)'::regprocedure) into definition;
 if position(anchor in definition)=0 then raise exception 'AVAILABILITY_ROUTER_NOT_FOUND';end if;
 execute replace(definition,anchor,'if kind=''set_table_availability'' then return caisse_private.set_table_availability(op,requested_service);end if; '||anchor);
 select pg_get_functiondef('public.caisse_snapshot()'::regprocedure) into definition;
 if position('''schema_version'',3,' in definition)=0 then raise exception 'AVAILABILITY_SNAPSHOT_NOT_FOUND';end if;
 execute replace(definition,'''schema_version'',3,','''schema_version'',3,''table_availability'',true,');
end $upgrade$;
