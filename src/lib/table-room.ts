import type {Snapshot,Table,Order} from './domain';
export const independentTable=(t:Table)=>!t.external_table_id?.startsWith('dipsy-tables:');
export function tableState(data:Snapshot,tableId:string){
 const session=(data.table_sessions||[]).find(s=>s.table_id===tableId&&!s.released_at);
 const order=session?data.orders.find(o=>o.id===session.order_id):undefined;
 const state=!order||order.status==='paid'||order.status==='cancelled'?'free':order.status==='due'?'due':'occupied';
 return {session,order,state:state as 'free'|'occupied'|'due',label:state==='free'?'Libre':state==='due'?'À encaisser':'Occupée'};
}
export const currentSession=(data:Snapshot,o:Order)=>(data.table_sessions||[]).find(s=>s.order_id===o.id&&!s.released_at);
