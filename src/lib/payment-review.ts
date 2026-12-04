import type{Snapshot}from'./domain';
// Only a changed bill or changed payments require another review. A launch/status
// acknowledgement alone must not disable the payment button.
export function paymentReview(data:Snapshot,orderId:string){
 return JSON.stringify({tip:data.orders.find(o=>o.id===orderId)?.tip_cents||0,lines:data.lines.filter(l=>l.order_id===orderId).map(l=>({id:l.id,product:l.product_id,name:l.name,reference:l.reference,quantity:l.quantity,price:l.unit_price_cents,vat:l.vat_bps,group:l.accounting_group})).sort((a,b)=>a.id.localeCompare(b.id)),payments:data.payments.filter(p=>p.order_id===orderId).map(p=>({id:p.id,amount:p.amount_cents,method:p.method})).sort((a,b)=>a.id.localeCompare(b.id))});
}
