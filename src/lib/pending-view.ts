import type{Snapshot,Operation,Order,Line}from'./domain';
import{netCents,orderBalance}from'./domain';
export const chainKinds=new Set(['save_order','pay','reorder_tables','save_product','save_table']);
export function nextVersion(data:Snapshot,pending:Operation[],kind:string,id:string,fallback:number){const same=pending.filter(p=>p.entityId===id&&p.status==='queued'&&(['save_order','pay'].includes(kind)?['save_order','pay'].includes(p.kind):p.kind===kind));return same.length?same.at(-1)!.baseVersion+1:fallback;}
// Only local transactions that completed in IndexedDB enter this projection.
// Confirmed payments remain separate from receipts awaiting server confirmation.
export function pendingView(data:Snapshot,operations:Operation[]):Snapshot{
 const s:Snapshot={...data,orders:[...data.orders],lines:[...data.lines],tables:[...data.tables],products:[...data.products],table_order:[...(data.table_order||[])],pending_payments:[]};
 for(const op of operations.filter(p=>p.status==='queued')){
  const p=op.payload as any,version=op.baseVersion+1;
  if(op.kind==='save_product'){const old=s.products.find(x=>x.id===op.entityId);s.products=s.products.filter(x=>x.id!==op.entityId).concat({...old,...p,id:op.entityId,version});}
  if(op.kind==='save_table'){const old=s.tables.find(x=>x.id===op.entityId);s.tables=s.tables.filter(x=>x.id!==op.entityId).concat({...old,...p,id:op.entityId,version,pending:true,service_id:op.serviceId});
   if(!old){const row=s.table_order!.find(x=>x.service_id===op.serviceId);s.table_order=s.table_order!.filter(x=>x.service_id!==op.serviceId).concat({service_id:op.serviceId!,table_ids:[...(row?.table_ids||[]),op.entityId],version:(row?.version||0)+1});}
  }
  if(op.kind==='reorder_tables')s.table_order=s.table_order!.filter(x=>x.service_id!==op.entityId).concat({service_id:op.entityId,table_ids:p.table_ids,version});
  if(op.kind==='save_order'){
   const old=s.orders.find(x=>x.id===op.entityId);const order:Order={number:old?.number||0,created_at:old?.created_at||op.createdAt,updated_at:op.createdAt,created_by:old?.created_by||op.actor,client_id:null,table_id:null,label:'',status:'open',...old,...p,id:op.entityId,version,service_id:op.serviceId||undefined};delete (order as any).lines;s.orders=s.orders.filter(x=>x.id!==order.id).concat(order);
   const lines:Line[]=(p.lines||[]).map((l:any)=>{const existing=s.lines.find(x=>x.id===l.id&&x.order_id===order.id),prod=s.products.find(x=>x.id===l.product_id);const price=l.product_id?(existing?.unit_price_cents??prod?.price_cents??0):l.unit_price_cents,vat=l.product_id?(existing?.vat_bps??prod?.vat_bps??0):l.vat_bps;return{...existing,...(l.product_id?{name:existing?.name||prod?.name||'Article',reference:existing?.reference||prod?.reference,accounting_group:existing?.accounting_group||prod?.accounting_group||'other',category_snapshot:existing?.category_snapshot||prod?.category}:{name:l.name,reference:l.reference,accounting_group:l.accounting_group||'other',line_kind:'free',category_snapshot:'custom'}),id:l.id,order_id:order.id,product_id:l.product_id||null,quantity:l.quantity,unit_price_cents:price,vat_bps:vat,total_cents:l.quantity*price,net_cents:netCents(l.quantity*price,vat)};});s.lines=s.lines.filter(x=>x.order_id!==order.id).concat(lines);
   const balance=orderBalance(s,order.id);order.status=balance===0&&s.lines.some(l=>l.order_id===order.id)?'paid':s.payments.some(x=>x.order_id===order.id)?'due':order.status;
  }
  if(op.kind==='pay'){for(const receipt of p.payments||[])if(!(data.payment_history||data.payments).some(x=>x.id===receipt.id))s.pending_payments!.push({...receipt,order_id:op.entityId,operation_id:op.id,created_at:op.createdAt,created_by:op.actor,service_id:op.serviceId});const o=s.orders.find(x=>x.id===op.entityId);if(o)s.orders=s.orders.map(x=>x.id===o.id?{...x,version}:x);}
 }return s;
}
