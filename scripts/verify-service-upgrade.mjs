// Read-only input file; restore only into an isolated embedded PostgreSQL database.
import {setup,loadRows,beforeServices,root} from './cash-service-test-kit.mjs';import{readFile}from'node:fs/promises';import assert from 'node:assert/strict';import{createHash}from'node:crypto';
const path=process.argv[2];if(!path)throw Error('Usage: node scripts/verify-service-upgrade.mjs /private/path/backup.json');
const backup=JSON.parse(await readFile(path,'utf8'));if(backup.format!=='dipsy-pre-services-v1')throw Error('Unsupported safety copy');
const db=await setup(false);try{
 for(const id of backup.auth_subject_ids||[])await db.query('insert into auth.users(id) values($1) on conflict do nothing',[id]);
 await loadRows(db,backup.tables);
 const before=await db.query("select (select count(*) from caisse_orders)::int orders,(select count(*) from caisse_order_lines)::int lines,(select count(*) from caisse_payments)::int payments,(select coalesce(sum(amount_cents),0) from caisse_payments)::bigint cents,(select count(*) from dipsy_reservations)::int reservations");
 const oldPayments=(await db.query('select * from caisse_payments order by id')).rows,oldLines=(await db.query('select * from caisse_order_lines order by id')).rows,ids=(await db.query('select id from caisse_orders order by id')).rows;
 await db.exec(await readFile(new URL('supabase/migrations/'+beforeServices,root),'utf8'));
 const after=await db.query("select (select count(*) from caisse_orders)::int orders,(select count(*) from caisse_order_lines)::int lines,(select count(*) from caisse_payments)::int payments,(select coalesce(sum(amount_cents),0) from caisse_payments)::bigint cents,(select count(*) from dipsy_reservations)::int reservations");assert.deepEqual(after.rows,before.rows);
 assert.deepEqual((await db.query('select id from caisse_orders order by id')).rows,ids);assert.deepEqual((await db.query('select * from caisse_order_lines order by id')).rows,oldLines);
 assert.deepEqual((await db.query('select * from caisse_payments order by id')).rows.map(({service_id,...p})=>p),oldPayments);
 assert.equal((await db.query('select count(*)::int n from caisse_orders where service_id is null')).rows[0].n,0);
 assert.equal((await db.query('select count(*)::int n from caisse_orders o join caisse_tables t on t.id=o.table_id where t.service_id is not null and t.service_id<>o.service_id')).rows[0].n,0);
 assert.equal((await db.query('select count(*)::int n from caisse_table_sessions x join caisse_orders o on o.id=x.order_id where x.table_id<>o.table_id or x.service_id<>o.service_id')).rows[0].n,0);
 for(const [t,rows] of Object.entries(backup.tables).filter(([t])=>t.startsWith('dipsy_')||t==='caisse_reservation_cases')){const actual=(await db.query('select to_jsonb(x) as data from '+t+' x')).rows.map(x=>x.data);const digest=list=>createHash('sha256').update(JSON.stringify([...list].sort((a,b)=>String(a.id??a.reservation_id).localeCompare(String(b.id??b.reservation_id))))).digest('hex');assert.equal(digest(actual),digest(rows),t+' changed');}
 console.log('Restauration réelle de la copie et migration isolée validées.',after.rows[0]);
 console.log((await db.query('select business_date::text,name,(select count(*) from caisse_orders o where o.service_id=s.id)::int orders from caisse_services s order by business_date')).rows);
}catch(e){console.error({message:e.message?.slice(0,200),detail:e.detail,where:e.where,stack:e.stack?.split('\n').slice(0,4).join('\n')});process.exitCode=1;}finally{await db.close();}
