import type {Operation,Snapshot} from './domain';
const databases=new Map<string,Promise<IDBDatabase>>();
function open(user:string){if(!databases.has(user))databases.set(user,new Promise<IDBDatabase>((resolve,reject)=>{const r=indexedDB.open(`dipsy-caisse-v1-${user}`,1);r.onupgradeneeded=()=>{r.result.createObjectStore('operations',{keyPath:'id'});r.result.createObjectStore('cache');};r.onsuccess=()=>resolve(r.result);r.onerror=()=>reject(r.error);r.onblocked=()=>reject(new Error('Le stockage local est bloqué. Fermez les autres onglets puis réessayez.'));}));return databases.get(user)!;}
async function transaction<T>(user:string,store:string,mode:IDBTransactionMode,run:(s:IDBObjectStore)=>IDBRequest<T>):Promise<T>{const db=await open(user);return new Promise((resolve,reject)=>{const tx=db.transaction(store,mode,mode==='readwrite'?{durability:'strict'}:undefined);let value:T;const r=run(tx.objectStore(store));r.onsuccess=()=>{value=r.result;};tx.oncomplete=()=>resolve(value);tx.onerror=()=>reject(tx.error);tx.onabort=()=>reject(tx.error||new Error('Écriture locale interrompue'));});}
// Device identity and draft mirrors survive a renderer/browser crash independently of localStorage's disk flush.
export const readDeviceValue=<T>(key:string)=>transaction<T|undefined>('device','cache','readonly',s=>s.get(key));
export const writeDeviceValue=(key:string,value:unknown)=>transaction('device','cache','readwrite',s=>s.put(value,key));
export async function readDeviceEntries(){const db=await open('device');return new Promise<{key:IDBValidKey;value:unknown}[]>((resolve,reject)=>{const tx=db.transaction('cache','readonly'),store=tx.objectStore('cache'),keys=store.getAllKeys(),values=store.getAll();tx.oncomplete=()=>resolve(keys.result.map((key,i)=>({key,value:values.result[i]})));tx.onerror=()=>reject(tx.error);tx.onabort=()=>reject(tx.error);});}
export const readOperations=(user:string)=>transaction<Operation[]>(user,'operations','readonly',s=>s.getAll());
export const saveOperation=(user:string,op:Operation)=>transaction(user,'operations','readwrite',s=>s.put(op));
export const deleteOperation=(user:string,id:string)=>transaction(user,'operations','readwrite',s=>s.delete(id));
export const readCache=(user:string)=>transaction<Snapshot|undefined>(user,'cache','readonly',s=>s.get('snapshot'));
export const saveCache=(user:string,snapshot:Snapshot)=>transaction(user,'cache','readwrite',s=>s.put(snapshot,'snapshot'));
export const clearCache=(user:string)=>transaction(user,'cache','readwrite',s=>s.clear());

// Archive a definite rejection and remove it from the active queue atomically.
// Unknown/queued operations are never eligible for this recovery path.
export async function archiveOperation(user:string,op:Operation){
 if(op.status==='queued')throw new Error('Une opération sans confirmation doit être vérifiée avant de reprendre.');
 const db=await open(user);await new Promise<void>((resolve,reject)=>{
  const tx=db.transaction(['operations','cache'],'readwrite');
  tx.objectStore('cache').put(op,`rejected:${op.id}`);tx.objectStore('operations').delete(op.id);
  tx.oncomplete=()=>resolve();tx.onerror=()=>reject(tx.error);tx.onabort=()=>reject(tx.error);
 });
}
export const readArchivedOperation=(user:string,id:string)=>transaction<Operation|undefined>(user,'cache','readonly',s=>s.get(`rejected:${id}`));

// Keep proof of our confirmed version advances in the same transaction that removes the outbox entry.
export async function confirmOperation(user:string,op:Operation){const db=await open(user);await new Promise<void>((resolve,reject)=>{const tx=db.transaction(['operations','cache'],'readwrite',{durability:'strict'});tx.objectStore('cache').put(op,'ack:'+op.id);tx.objectStore('operations').delete(op.id);tx.oncomplete=()=>resolve();tx.onerror=()=>reject(tx.error);tx.onabort=()=>reject(tx.error||Error('Confirmation locale interrompue'));});}
export async function readAcknowledged(user:string){const db=await open(user);return new Promise<Operation[]>((resolve,reject)=>{const tx=db.transaction('cache','readonly'),store=tx.objectStore('cache'),keys=store.getAllKeys(),values=store.getAll();tx.oncomplete=()=>resolve(keys.result.flatMap((k,i)=>String(k).startsWith('ack:')?[values.result[i] as Operation]:[]));tx.onerror=()=>reject(tx.error);});}
