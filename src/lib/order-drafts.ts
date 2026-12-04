import {readDeviceEntries,writeDeviceValue} from './storage';
import type {Line,Order,Snapshot,Operation} from './domain';
import {readableError} from './domain';
export interface Draft {tip_cents?:number;archived?:boolean;service_id?:string;id:string;version:number;table_id:string;client_id:string;label:string;lines:Line[];status:'open'|'due';edited:boolean;revision:number;saveError?:string;submitted?:boolean;sentRevision?:number;sentRunId?:string}
export interface DraftBook {savedAt?:number;selected:string;drafts:Record<string,Draft>}
export const freshDraft=(table_id='',service_id?:string):Draft=>({service_id,id:crypto.randomUUID(),version:0,table_id,client_id:'',label:'',lines:[],status:'open',edited:false,revision:0});
export function orderDraft(s:Snapshot,o:Order):Draft{return {tip_cents:o.tip_cents||0,service_id:o.service_id,id:o.id,version:o.version,table_id:o.table_id||'',client_id:o.client_id||'',label:o.label,lines:s.lines.filter(l=>l.order_id===o.id),status:o.status==='due'?'due':'open',edited:false,revision:0};}
// Rebase an acknowledgement only over the exact draft that was sent. New edits survive.
export function acknowledgeDraft(current:Draft,sent:Draft,confirmed:Draft):Draft{
 return current.revision===sent.revision?confirmed:{...current,version:confirmed.version,submitted:false};
}
export function readDraftBook(key:string,legacyKey?:string):DraftBook{
 const saved=localStorage.getItem(key);if(saved){const parsed=JSON.parse(saved);if(!parsed.drafts||!parsed.selected)throw Error('Les brouillons locaux sont illisibles. Ils ont été conservés ; rechargez après récupération de la copie locale.');const {savedAt,...book}=parsed;return book;}
 const legacy=legacyKey?sessionStorage.getItem(legacyKey):null;if(legacy){const d=JSON.parse(legacy);if(d.id&&Array.isArray(d.lines))return {selected:d.id,drafts:{[d.id]:{...d,revision:d.revision||0}}};}
 const d=freshDraft();return {selected:d.id,drafts:{[d.id]:d}};
}
export const draftStorageFailures=new Set<string>();
export const draftWritesPending=new Set<string>();
const mirrorWrites=new Map<string,Promise<unknown>>();const clocks=new Map<string,number>();
export async function hydrateDraftBooks(scope:string){const entries=await readDeviceEntries();for(const entry of entries){const k=String(entry.key);if(k.startsWith(`recovery:dipsy-recovery-v1-${scope}-`)){localStorage.setItem(k.slice(9),JSON.stringify(entry.value));continue;}if(!k.startsWith(`book:dipsy-order-book-v3-${scope}-`))continue;const key=k.slice(5),saved=entry.value as DraftBook;if(!saved?.drafts)continue;const raw=localStorage.getItem(key);let current:DraftBook|undefined;try{current=raw?JSON.parse(raw):undefined;}catch{continue;}if(!current||(current.savedAt||0)<(saved.savedAt||0))localStorage.setItem(key,JSON.stringify(saved));}}
export const waitDraftMirrors=()=>Promise.all(mirrorWrites.values());
export function writeDraftBook(key:string,book:DraftBook){try{const savedAt=Math.max(Date.now(),(clocks.get(key)||0)+1);clocks.set(key,savedAt);const saved={...book,savedAt};localStorage.setItem(key,JSON.stringify(saved));if(typeof indexedDB!=='undefined'){draftWritesPending.add(key);const copy=structuredClone(saved);const task=(mirrorWrites.get(key)||Promise.resolve()).catch(()=>{}).then(()=>writeDeviceValue('book:'+key,copy)).then(()=>{if(clocks.get(key)===savedAt){draftWritesPending.delete(key);draftStorageFailures.delete(key);}}).catch(()=>{draftStorageFailures.add(key);if(clocks.get(key)===savedAt)draftWritesPending.delete(key);}).finally(()=>{if(typeof window!=='undefined')window.dispatchEvent(new Event('dipsy-drafts-changed'));});mirrorWrites.set(key,task);}else draftStorageFailures.delete(key);}catch(e){draftStorageFailures.add(key);throw e;}finally{if(typeof window!=='undefined')window.dispatchEvent(new Event('dipsy-drafts-changed'));}}


// A queue entry can disappear before the post-write snapshot arrives. Keep the
// sent marker through that gap so our own acknowledgement is not a conflict.
export function reconcileDraft(draft:Draft,snapshot:Snapshot,pending:Operation[],recovery?:{runId:string;fresh:boolean;acknowledged?:Operation[]}):Draft{
 if(draft.archived)return draft;
 const rejected=pending.find(p=>p.entityId===draft.id&&p.kind==='save_order'&&p.status!=='queued');
 if(rejected){const saveError=readableError(rejected.error||'Cette modification doit être corrigée.');return draft.saveError===saveError&&!draft.submitted?draft:{...draft,submitted:false,saveError};}
 const order=snapshot.orders.find(o=>o.id===draft.id);
 if(recovery?.fresh&&draft.submitted&&draft.sentRunId!==recovery.runId&&!pending.some(p=>p.entityId===draft.id)&&(!order||order.version===draft.version))return {...draft,submitted:false,sentRevision:undefined};
 if(!order||order.version===draft.version||pending.some(p=>p.entityId===draft.id))return draft;
 if(draft.edited&&!draft.submitted){let v=draft.version;while(v<order.version&&recovery?.acknowledged?.some(op=>op.entityId===draft.id&&op.baseVersion===v&&['save_order','pay','correct_line'].includes(op.kind)))v++;return v===order.version?{...draft,version:order.version}:draft;}

 const confirmed=orderDraft(snapshot,order);
 return draft.edited?acknowledgeDraft(draft,{...draft,revision:draft.sentRevision??draft.revision},confirmed):confirmed;
}

// Import the old device book without deleting it or copying a draft into two services.
export function serviceDraftKey(scope:string,serviceId:string){return `dipsy-order-book-v3-${scope}-${serviceId}`;}
export function readServiceDraftBook(scope:string,serviceId:string,snapshot:Snapshot,pending:Operation[],legacyScope=scope):DraftBook{
 const key=serviceDraftKey(scope,serviceId);const saved=localStorage.getItem(key)?readDraftBook(key):null;
 const old=readDraftBook(`dipsy-order-book-v2-${legacyScope}`,`dipsy-draft-${legacyScope}`);const drafts:Record<string,Draft>={};
 for(const d of Object.values(old.drafts)){
  const order=snapshot.orders.find(o=>o.id===d.id),table=snapshot.tables.find(t=>t.id===d.table_id),op=pending.find(p=>p.entityId===d.id);
  if(saved?.drafts[d.id]||!order&&!d.lines.length||op&&!op.serviceId&&!order&&!table?.service_id)continue;
  const marker=`dipsy-draft-service-${scope}-${d.id}`;const target=order?.service_id||table?.service_id||op?.serviceId||localStorage.getItem(marker)||serviceId;
  if(target!==serviceId)continue;localStorage.setItem(marker,serviceId);
  drafts[d.id]=order?(d.edited?{...d,service_id:serviceId,table_id:order.table_id||'',client_id:order.client_id||''}:orderDraft(snapshot,order)):{...d,service_id:serviceId};
 }
 if(saved)return {selected:saved.selected,drafts:{...drafts,...saved.drafts}};
 const selected=drafts[old.selected]?old.selected:Object.keys(drafts)[0];if(selected)return {selected,drafts};const d=freshDraft('',serviceId);return {selected:d.id,drafts:{[d.id]:d}};
}
export function hasUnconfirmedServiceDrafts(scope:string,serviceId:string,snapshot:Snapshot){
 try{const key=serviceDraftKey(scope,serviceId);if(draftStorageFailures.has(key)||draftWritesPending.has(key))return true;const raw=localStorage.getItem(key);if(!raw)return false;const book=JSON.parse(raw) as DraftBook;return Object.values(book.drafts).some(d=>!d.archived&&(d.edited||d.submitted||!snapshot.orders.some(o=>o.id===d.id))&&d.lines.length>0);}catch{return true;}
}
