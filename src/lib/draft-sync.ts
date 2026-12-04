import {useSyncExternalStore} from 'react';
import type {Snapshot,Operation} from './domain';
import {draftStorageFailures,draftWritesPending} from './order-drafts';
import type {DraftBook} from './order-drafts';
let version=0;const listeners=new Set<()=>void>();
function changed(){version++;listeners.forEach(fn=>fn());}
if(typeof window!=='undefined'){window.addEventListener('dipsy-drafts-changed',changed);window.addEventListener('storage',changed);}
export function draftSyncStatus(scope:string,snapshot:Snapshot,pending:Operation[],storage:Pick<Storage,'length'|'key'|'getItem'>=localStorage){
 const ids=new Set(pending.map(op=>op.entityId));let damaged=[...draftStorageFailures].some(key=>key.startsWith(`dipsy-order-book-v3-${scope}-`));
 for(let n=0;n<storage.length;n++){const key=storage.key(n);if(!key?.startsWith(`dipsy-order-book-v3-${scope}-`))continue;try{const b=JSON.parse(storage.getItem(key)||'{}') as DraftBook;if(!b.drafts)throw Error('Invalid draft book');for(const d of Object.values(b.drafts)){if(d.archived)continue;const o=snapshot.orders.find(o=>o.id===d.id);if((d.edited||d.submitted||!o&&d.lines.length>0)&&(d.lines.length>0||!!o))ids.add(d.id);}}catch{damaged=true;}}
 return{count:ids.size,damaged,saving:[...draftWritesPending].some(key=>key.startsWith(`dipsy-order-book-v3-${scope}-`))};
}
export function useDraftSyncStatus(scope:string,snapshot:Snapshot,pending:Operation[]){useSyncExternalStore(fn=>{listeners.add(fn);return()=>{listeners.delete(fn);};},()=>version,()=>0);return draftSyncStatus(scope,snapshot,pending);}
