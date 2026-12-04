import type {Snapshot,Operation} from './domain';
import {netCents,orderHasPaymentHistory} from './domain';
import type {Draft} from './order-drafts';
import {readDraftBook,writeDraftBook,freshDraft,waitDraftMirrors,draftStorageFailures} from './order-drafts';
import {archiveDraft} from './draft-recovery';
import {readOperations} from './storage';
import {independentTable,tableState} from './table-room';

export interface LocalDraft {key:string;serviceId:string;draft:Draft}
type Books=Pick<Storage,'length'|'key'|'getItem'>;
export function localDrafts(scope:string,data:Snapshot,pending:Operation[],storage:Books=localStorage):LocalDraft[]{
 const prefix=`dipsy-order-book-v3-${scope}-`,items:LocalDraft[]=[];
 for(let n=0;n<storage.length;n++){const key=storage.key(n);if(!key?.startsWith(prefix))continue;
  try{const b=JSON.parse(storage.getItem(key)||'{}');for(const d of Object.values(b.drafts||{}) as Draft[]){
   if(d.archived||pending.some(p=>p.entityId===d.id))continue;const order=data.orders.find(o=>o.id===d.id);
   if((d.edited||d.submitted||!order&&d.lines.length>0)&&(d.lines.length>0||order))items.push({key,serviceId:key.slice(prefix.length),draft:d});
  }}catch{/* The damaged storage indicator remains responsible for unreadable books. */}
 }return items;
}
export function prepareLocalDraft(entry:LocalDraft,data:Snapshot,pending:Operation[],tableId?:string):Draft{
 const d=entry.draft,service=data.services?.find(s=>s.id===entry.serviceId),order=data.orders.find(o=>o.id===d.id);
 if(!service||service.status!=='open')throw Error('Ce service est absent ou clôturé. La saisie peut être conservée sans transmission.');
 if(pending.some(p=>p.entityId===d.id))throw Error('Une opération attend encore sa vérification. La saisie reste conservée.');
 if(order&&(order.service_id!==entry.serviceId||order.status==='cancelled'||!!order.closed_at))throw Error('Ce ticket est protégé par son service ou ses règlements. Vous pouvez conserver la copie locale sans modifier le serveur.');
 if(d.service_id&&d.service_id!==entry.serviceId)throw Error('Cette saisie appartient à un autre service. Sa copie reste conservée.');
 const target=order?order.table_id||'':tableId??d.table_id;
 if(order&&tableId!==undefined&&tableId!==target)throw Error('Le ticket confirmé reste attaché à sa table.');
 if(target){const table=data.tables.find(t=>t.id===target&&t.active&&t.service_id===entry.serviceId&&independentTable(t));if(!table)throw Error('Choisissez une table existante de ce service ou « Commande libre ».');
  const current=tableState(data,target).order;if(current&&current.id!==d.id)throw Error('Cette table possède déjà un ticket. Choisissez une table disponible.');
  if(pending.some(p=>p.kind==='save_order'&&p.payload.table_id===target&&p.entityId!==d.id))throw Error('Une autre saisie est en cours sur cette table.');
 }
 const client=order?order.client_id||'':d.client_id||'';
 if(client&&!data.clients.some(c=>c.id===client&&!c.reservation_id))throw Error('Le client de cette copie est absent ou lié à une réservation. Consultez la copie avant de la reprendre.');
 if(!d.lines.length&&!order)throw Error('Cette saisie ne contient aucun article.');
 const ids=new Set<string>();const lines=d.lines.map(line=>{
  if(!Number.isInteger(line.quantity)||line.quantity<1||line.quantity>999||ids.has(line.id))throw Error('Vérifiez les quantités et les articles de cette copie.');ids.add(line.id);
  if(!line.product_id){if(!line.name.trim()||!Number.isSafeInteger(line.unit_price_cents)||line.unit_price_cents<1||!Number.isInteger(line.vat_bps)||line.vat_bps<0||line.vat_bps>10000)throw Error('Vérifiez la ligne libre conservée.');return {...line,order_id:d.id,total_cents:line.quantity*line.unit_price_cents,net_cents:netCents(line.quantity*line.unit_price_cents,line.vat_bps)};}
  const old=order&&data.lines.find(l=>l.order_id===order.id&&l.id===line.id&&l.product_id===line.product_id);
  const product=data.products.find(p=>p.id===line.product_id&&p.active);if(!old&&!product)throw Error(`L’article « ${line.name} » n’est plus disponible. La copie reste conservée.`);
  const price=old?.unit_price_cents??product!.price_cents,vat=old?.vat_bps??product!.vat_bps;
  return {...line,...(old||{name:product!.name,reference:product!.reference,unit_price_cents:price,vat_bps:vat,accounting_group:product!.accounting_group,category_snapshot:product!.category,reporting_kind:product!.reporting_kind}),order_id:d.id,quantity:line.quantity,total_cents:line.quantity*price,net_cents:netCents(line.quantity*price,vat)};
 });
 return {...d,archived:false,service_id:entry.serviceId,table_id:target,client_id:client,label:order?.label??d.label,version:order?.version||0,status:order?.status==='due'?'due':d.status,lines,edited:true,submitted:false,saveError:undefined,sentRevision:undefined,sentRunId:undefined,revision:d.revision+1};
}
export async function manageLocalDraft(scope:string,actor:string,entry:LocalDraft,data:Snapshot,pending:Operation[],next?:Draft){
 if(next&&JSON.stringify(prepareLocalDraft(entry,data,pending,next.table_id))!==JSON.stringify(next))throw Error('La proposition de reprise a changé. Vérifiez-la avant de continuer.');
 const check=async()=>{const queued=await readOperations(actor);if([...pending,...queued].some(p=>p.entityId===entry.draft.id))throw Error('Vérifiez d’abord l’opération de ce ticket. Aucun règlement en attente ne peut être écarté.');const book=readDraftBook(entry.key);if(JSON.stringify(book.drafts[entry.draft.id])!==JSON.stringify(entry.draft))throw Error('La saisie a changé sur cet appareil. Fermez puis rouvrez sa copie.');return book;};
 await check();
 if(next?.table_id&&localDrafts(scope,data,pending).some(e=>e.draft.id!==entry.draft.id&&e.serviceId===entry.serviceId&&e.draft.table_id===next.table_id))throw Error('Une autre saisie locale est déjà attachée à cette table. Choisissez une autre destination.');
 await archiveDraft(scope,entry.serviceId,entry.draft,next?'Copie avant reprise d’une saisie locale':'Saisie locale conservée sans transmission',data.orders.find(o=>o.id===entry.draft.id)?.version||0);
 const book=await check(),draft=next||{...entry.draft,archived:true,edited:false,submitted:false};
 const drafts={...book.drafts,[entry.draft.id]:draft};let selected=next?next.id:book.selected;
 if(!next&&selected===entry.draft.id){const fresh=freshDraft('',entry.serviceId);drafts[fresh.id]=fresh;selected=fresh.id;}
 writeDraftBook(entry.key,{selected,drafts});window.dispatchEvent(new CustomEvent('dipsy-draft-recovered',{detail:{key:entry.key}}));await waitDraftMirrors();
 if(draftStorageFailures.has(entry.key))throw Error('La copie est conservée, mais le stockage local doit être vérifié. Gardez cette page ouverte.');
}
