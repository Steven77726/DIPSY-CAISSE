import type {Snapshot,CashService,Operation} from './domain';
import {emptySnapshot,parisDay} from './domain';
export const scopedKinds=new Set(['reorder_tables','close_order','set_table_availability','save_table','archive_table','save_order','pay','cancel_order','correct_line','launch_service','release_table','close_service','transfer_items','transfer_order','merge_order','correct_payment','save_cash_control']);
export function availableServices(data:Snapshot,pending:Operation[]):CashService[]{
 const result=[...(data.services||[])];for(const p of pending.filter(p=>p.kind==='create_service'))if(!result.some(s=>s.id===p.entityId))result.push({id:p.entityId,name:String(p.payload.name),business_date:String(p.payload.business_date),status:'open',version:0,created_at:p.createdAt,pending:true});
 return result.sort((a,b)=>b.business_date.localeCompare(a.business_date)||b.created_at.localeCompare(a.created_at)||a.id.localeCompare(b.id));
}
export function defaultService(services:CashService[],today=parisDay()){
 const open=services.filter(s=>s.status==='open'&&!s.pending);return open.find(s=>s.business_date===today)||open.find(s=>s.business_date<today)||[...open].reverse()[0]||services[0];
}
// A durable pending/acknowledged creation may be newer than the cached snapshot at startup.
export function retainedServiceId(data:Snapshot,pending:Operation[],acknowledged:Operation[],id:string|null){const services=availableServices(data,pending);return id&&(services.some(s=>s.id===id)||acknowledged.some(op=>op.kind==='create_service'&&op.entityId===id))?id:defaultService(services)?.id||null;}
export function operationService(data:Snapshot,op:Pick<Operation,'kind'|'entityId'|'payload'|'serviceId'>):string|null{
 if(op.serviceId)return op.serviceId;if(op.kind==='create_service'||op.kind==='close_service'||op.kind==='reorder_tables'||op.kind==='save_cash_control')return op.entityId;
 if(!scopedKinds.has(op.kind))return null;
 const known=op.kind==='release_table'?data.table_sessions?.find(s=>s.id===op.entityId)?.service_id:op.kind==='set_table_availability'||op.kind==='save_table'||op.kind==='archive_table'?data.tables.find(t=>t.id===op.entityId)?.service_id:data.orders.find(o=>o.id===op.entityId)?.service_id;
 return known||String(op.payload.service_id||'')||data.tables.find(t=>t.id===op.payload.table_id)?.service_id||null;
}
export function scopeService(data:Snapshot,id:string|null,pending:Operation[]=[]):Snapshot{
 if(!id)return {...emptySnapshot(),products:data.products,product_order:data.product_order,clients:data.clients,services:data.services,service_closures:data.service_closures};
 const frozen=data.service_closures?.find(c=>c.service_id===id)?.report.data;
 const orders=frozen?.orders||data.orders.filter(o=>o.service_id===id),ids=new Set(orders.map(o=>o.id));
 const tables=frozen?.tables||data.tables.filter(t=>t.service_id===id||!t.service_id&&orders.some(o=>o.table_id===t.id));
 const localTables=pending.filter(p=>p.kind==='save_table'&&p.baseVersion===0&&operationService(data,p)===id&&!tables.some(t=>t.id===p.entityId)).map(p=>({id:p.entityId,label:String(p.payload.label),seats:Number(p.payload.seats),active:true,version:0,service_id:id,pending:true}));
 return {...data,table_order:data.table_order?.filter(r=>r.service_id===id),pending_payments:data.pending_payments?.filter(p=>ids.has(p.order_id)),products:frozen?.products||data.products,payment_history:frozen?.payment_history||data.payment_history?.filter(p=>ids.has(p.order_id)),payment_reversals:frozen?.payment_reversals||data.payment_reversals?.filter(p=>ids.has(p.order_id)),tables:[...tables,...localTables],clients:frozen?.clients||data.clients,orders,lines:frozen?.lines||data.lines.filter(l=>ids.has(l.order_id)),payments:frozen?.payments||data.payments.filter(p=>ids.has(p.order_id)),table_sessions:frozen?.table_sessions||data.table_sessions?.filter(s=>s.service_id===id),events:data.events.filter(e=>e.service_id===id||!!e.order_id&&ids.has(e.order_id))};
}
export function serviceDate(date:string){return new Intl.DateTimeFormat('fr-FR',{timeZone:'Europe/Paris',weekday:'short',day:'2-digit',month:'short',year:'numeric'}).format(new Date(date+'T12:00:00Z'));}
