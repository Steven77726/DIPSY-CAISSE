import {PGlite} from '@electric-sql/pglite';
import {readFile,readdir} from 'node:fs/promises';
export const root=new URL('../',import.meta.url);
export const beforeServices='20261127235131_dated_cash_services.sql';
export async function setup(services=true,beforeFile=null){
 const db=new PGlite();await db.exec(`create role anon;create role authenticated;create role service_role bypassrls;create schema auth;create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz);create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;grant usage on schema auth to anon,authenticated;grant execute on function auth.uid() to anon,authenticated;create publication supabase_realtime;`);
 for(const file of ['database/schema.sql','database/public-access.sql',...(await readdir(new URL('supabase/migrations/',root))).filter(f=>f.endsWith('.sql')&&(services||f<beforeServices)&&(!beforeFile||f<beforeFile)).sort().map(f=>'supabase/migrations/'+f)])await db.exec((await readFile(new URL(file,root),'utf8')).split('-- ACTIVATE_PUBLIC_ACCESS:')[0]);return db;
}
export const tables=['caisse_services','caisse_access','caisse_products','caisse_tables','dipsy_tables_state','dipsy_reservations','caisse_clients','caisse_orders','caisse_order_lines','caisse_operations','caisse_payments','caisse_payment_reversals','caisse_events','caisse_runtime','dipsy_tables_imports','dipsy_bridge_operations','caisse_reservation_cases','caisse_table_sessions','caisse_product_order','caisse_service_closures','caisse_backup_jobs','caisse_table_order'];
export async function copyRows(db,names=tables){const out={};for(const t of names)out[t]=(await db.query('select * from public.'+t)).rows;return out;}
export async function loadRows(db,copy){
 const names=[];for(const t of tables)if((await db.query('select to_regclass($1)::text n',['public.'+t])).rows[0].n)names.push(t);await db.exec('begin');
 try{for(const t of names)await db.exec('alter table public.'+t+' disable trigger user');
 const hasPayload=(await db.query("select to_regclass('caisse_private.backup_payloads')::text n")).rows[0].n;await db.exec('truncate '+names.join(',')+(hasPayload?',caisse_private.backup_payloads':''));
 const sorted=(t)=>{const rows=copy[t]||[],field=t==='caisse_tables'?'origin_table_id':t==='caisse_orders'?'transferred_to':null;if(!field)return rows;const waiting=[...rows],out=[],done=new Set();while(waiting.length){const i=waiting.findIndex(r=>!r[field]||r[field]===r.id||done.has(r[field]));if(i<0)throw Error('Missing or cyclic restore dependency in '+t);const r=waiting.splice(i,1)[0];out.push(r);done.add(r.id);}return out;};
 for(const t of names)for(const row of sorted(t)){
  const keys=Object.keys(row).filter(k=>!(t==='caisse_order_lines'&&['net_cents','total_cents'].includes(k)));
  await db.query(`insert into public.${t}(${keys.join(',')}) ${t==='caisse_orders'?'overriding system value ':''}values(${keys.map((_,i)=>'$'+(i+1)).join(',')})`,keys.map(k=>(t==='caisse_product_order'&&k==='product_ids'||t==='caisse_table_order'&&k==='table_ids')?'{'+row[k].join(',')+'}':row[k] instanceof Date?row[k].toISOString():row[k]!==null&&typeof row[k]==='object'?JSON.stringify(row[k]):row[k]));
 }
 if(names.includes('caisse_table_order')&&!copy.caisse_table_order)await db.exec("insert into caisse_table_order(service_id,table_ids) select service_id,array_agg(id order by label,id) from caisse_tables where service_id is not null and active and coalesce(external_table_id,'') not like 'dipsy-tables:%' group by service_id");
 await db.exec("select setval(pg_get_serial_sequence('caisse_orders','number'),greatest(coalesce((select max(number) from caisse_orders),0),1),exists(select 1 from caisse_orders))");
 await db.exec('set constraints all immediate');for(const t of names)await db.exec('alter table public.'+t+' enable trigger user');await db.exec('commit');
 }catch(e){await db.exec('rollback');throw e;}
}
