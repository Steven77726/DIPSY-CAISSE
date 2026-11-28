import type {Snapshot,Table,Order} from './domain';
export const independentTable=(t:Table)=>!t.external_table_id?.startsWith('dipsy-tables:');
export function tableState(data:Snapshot,tableId:string){
 const session=(data.table_sessions||[]).find(s=>s.table_id===tableId&&!s.released_at);
 const order=session?data.orders.find(o=>o.id===session.order_id):undefined;
 const empty=!order||order.status==='paid'||order.status==='cancelled';const marked=data.tables.find(t=>t.id===tableId)?.manual_occupied;const state=empty?(marked?'occupied':'free'):order.status==='due'?'due':'occupied';
 return {session,order,state:state as 'free'|'occupied'|'due',label:state==='free'?'Libre':state==='due'?'À encaisser':'Occupée'};
}
// Payment releases the occupation in the database so the next ticket stays separate.
// Keep its red room marker until the table is explicitly made available or reused.
export function tableDisplayState(data:Snapshot,tableId:string){
 const current=tableState(data,tableId);
 if(current.state!=='free')return current;
 const latest=(data.table_sessions||[]).filter(s=>s.table_id===tableId).sort((a,b)=>b.created_at.localeCompare(a.created_at)||b.id.localeCompare(a.id))[0];
 const paid=latest&&data.orders.find(o=>o.id===latest.order_id&&o.status==='paid');
 const markedAt=data.tables.find(t=>t.id===tableId)?.occupancy_marked_at;
 if(paid&&latest.released_at&&(!markedAt||Date.parse(latest.released_at)>Date.parse(markedAt)))return {...current,state:'paid' as const,label:'Réglée',order:paid};
 return current;
}
export const currentSession=(data:Snapshot,o:Order)=>(data.table_sessions||[]).find(s=>s.order_id===o.id&&!s.released_at);
