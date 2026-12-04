import {pendingView,nextVersion,chainKinds} from './pending-view';
import {hydrateDraftBooks} from './order-drafts';
import {useMemo,useSyncExternalStore} from 'react';
import type {Session,RealtimeChannel} from '@supabase/supabase-js';
import type {Snapshot,Operation,Role} from './domain';
import {emptySnapshot,readableError,parisDay} from './domain';
import {supabase,publicSupabase} from './supabase';
import {readAcknowledged,confirmOperation,readCache,saveCache,readOperations,saveOperation,deleteOperation,archiveOperation,clearCache,readDeviceValue,writeDeviceValue} from './storage';
import {demoSnapshot,applyDemo,demoActor} from './demo';
import {availableServices,defaultService,operationService,scopedKinds,scopeService} from './services';
import {reservationLink,startReservationHandoff,restoreAuthReservation} from './reservation-link';
type Connection='connecting'|'connected'|'syncing'|'offline'|'error';
interface State {acknowledged:Operation[];localSaveError?:string;confirmedSnapshot:boolean;selectedServiceId:string|null;mode:'loading'|'login'|'live'|'demo';session:{user:{id:string;email?:string}}|null;publicAccess:boolean;role:Role|null;data:Snapshot;pending:Operation[];connection:Connection;error:string;lastSync:string|null;toast:string}
let state:State={acknowledged:[],confirmedSnapshot:false,selectedServiceId:null,mode:'loading',session:null,publicAccess:false,role:null,data:emptySnapshot(),pending:[],connection:navigator.onLine?'connecting':'offline',error:'',lastSync:null,toast:''};
const sentOperationIds=new Set<string>();
const listeners=new Set<()=>void>();let channel:RealtimeChannel|null=null;let refreshTimer:ReturnType<typeof setTimeout>;let toastTimer:ReturnType<typeof setTimeout>;let generation=0;let refreshPromise:Promise<void>|null=null;let realtimeReady=false;let flushPromise:Promise<void>|null=null;let started=false;let checkingPublic=false;let bootSession:Session|null|undefined;let publicAvailable=false;
function emit(p:Partial<State>){state={...state,...p};listeners.forEach(l=>l());}
export function notify(toast:string){clearTimeout(toastTimer);emit({toast});toastTimer=setTimeout(()=>emit({toast:''}),5500);}
export const getEngine=()=>state;
export function useWorkingData(){const all=useEngine();return useMemo(()=>pendingView(all.data,all.pending),[all.data,all.pending]);}
export const useEngine=()=>useSyncExternalStore(cb=>{listeners.add(cb);return()=>{listeners.delete(cb);};},()=>state);
export function selectService(id:string){
 if(!availableServices(state.data,state.pending).some(s=>s.id===id))throw Error('SERVICE_NOT_FOUND');
 const actor=state.session?.user.id||'demo';localStorage.setItem(`dipsy-selected-service-${actor}`,id);emit({selectedServiceId:id});
}
function selectedFor(data:Snapshot,user:string){
 const services=availableServices(data,state.pending);const id=state.selectedServiceId||localStorage.getItem(`dipsy-selected-service-${user}`);
 if(id&&!services.some(s=>s.id===id)&&state.acknowledged.some(op=>op.kind==='create_service'&&op.entityId===id))return id;
 const chosen=services.find(s=>s.id===id)||defaultService(services);if(chosen)localStorage.setItem(`dipsy-selected-service-${user}`,chosen.id);return chosen?.id||null;
}
export function useServiceEngine(serviceId?:string){const all=useEngine();const id=serviceId||all.selectedServiceId;const service=availableServices(all.data,all.pending).find(s=>s.id===id);const data=useMemo(()=>scopeService(all.data,id,all.pending),[all.data,id,all.pending]);const working=useMemo(()=>scopeService(pendingView(all.data,all.pending),id,all.pending),[all.data,id,all.pending]);return {...all,data,working,allData:all.data,service,serviceId:id,serviceReadOnly:!service||service.status==='closed'||all.pending.some(p=>p.entityId===id&&p.kind==='close_service')};}
async function bindLegacyOperations(pending:Operation[],data=state.data){
 if((data.schema_version||0)<2)return pending;
 const result=[];for(const op of pending){let next=op;if(!op.serviceId&&scopedKinds.has(op.kind)){
  let id=operationService(data,op);if(!id){const matches=data.services?.filter(s=>s.imported&&s.business_date===parisDay(op.createdAt))||[];if(matches.length===1)id=matches[0].id;}
  if(id){next={...op,serviceId:id};await saveOperation(op.actor,next);}
 }result.push(next);}return result;
}
export async function bindLegacyOperation(id:string,serviceId:string){const op=state.pending.find(p=>p.id===id);if(!op||op.serviceId||!['save_order','save_table'].includes(op.kind))throw Error('SERVICE_IMMUTABLE');
 if(!state.data.services?.some(s=>s.id===serviceId&&s.status==='open'))throw Error('SERVICE_CLOSED');
 const next={...op,serviceId,status:'queued' as const,error:undefined};await saveOperation(op.actor,next);emit({pending:state.pending.map(p=>p.id===id?next:p)});await flush();}
const wireOperation=(op:Operation)=>({id:op.id,kind:op.kind,entityId:op.entityId,baseVersion:op.baseVersion,payload:op.payload,...(op.deviceId?{deviceId:op.deviceId}:{}),...(op.dependsOn?.length?{dependsOn:op.dependsOn}:{})});
const transport=()=>state.publicAccess?publicSupabase:supabase;
function deviceId(){return localStorage.getItem('dipsy-caisse-device')||crypto.randomUUID();}
async function durableDeviceId(){let id=await readDeviceValue<string>('id')||localStorage.getItem('dipsy-caisse-device')||crypto.randomUUID();await writeDeviceValue('id',id);localStorage.setItem('dipsy-caisse-device',id);return id;}
async function connectPublic(){
 const gen=++generation;channel?.unsubscribe();channel=null;realtimeReady=false;
 // Mark the public connection before asynchronous local reads: INITIAL_SESSION
 // may arrive during offline startup and must not cancel this generation.
 emit({confirmedSnapshot:false,mode:'loading',publicAccess:true,role:'admin',error:'',connection:navigator.onLine?'connecting':'offline'});
 try{
  const user=`public-${await durableDeviceId()}`;await hydrateDraftBooks(`live-${user}`);
  if(gen!==generation)return;
  emit({session:{user:{id:user}},data:emptySnapshot(),pending:[]});
  const [cache,pending,acknowledged]=await Promise.all([readCache(user),readOperations(user),readAcknowledged(user)]);
  if(gen!==generation)return;
  emit({acknowledged,mode:'live',data:cache||emptySnapshot(),selectedServiceId:selectedFor(cache||emptySnapshot(),user),pending:pending.sort((a,b)=>a.createdAt.localeCompare(b.createdAt)),lastSync:cache?.server_time||null});
  if(navigator.onLine){subscribe();await refresh();await flush();}
 }catch(e){if(gen===generation)emit({mode:'live',connection:'error',error:`Stockage local indisponible : ${(e as Error).message}`});}
}
async function bootstrap(){
 checkingPublic=true;
 if(reservationLink().requested){
  const free=navigator.onLine?await publicSupabase.rpc('dipsy_bridge_public_access').abortSignal(AbortSignal.timeout(10000)):{data:null,error:true};
  if(!free.error)localStorage.setItem('dipsy-bridge-free-enabled',String(free.data===true));
  if(free.error?localStorage.getItem('dipsy-bridge-free-enabled')==='true':free.data===true){checkingPublic=false;publicAvailable=true;await connectPublic();return;}
  const response=await supabase.auth.getSession();const session=bootSession||response.data.session;checkingPublic=false;
  if(session)await connect(session);else emit({mode:'login',session:null,publicAccess:false,role:null,error:reservationLink().id?'Connectez-vous pour ouvrir cette réservation sécurisée.':'Identifiant de réservation invalide.'});
  return;
 }
 try{
  let enabled=false;
  if(navigator.onLine){const {data,error}=await publicSupabase.rpc('caisse_public_access').abortSignal(AbortSignal.timeout(10000));if(error)throw error;enabled=data===true;localStorage.setItem('dipsy-caisse-public-enabled',String(enabled));}
  else enabled=localStorage.getItem('dipsy-caisse-public-enabled')==='true';
  publicAvailable=enabled;checkingPublic=false;
  if(enabled){await connectPublic();return;}
 }catch(e){
  checkingPublic=false;
  if(localStorage.getItem('dipsy-caisse-public-enabled')==='true'){publicAvailable=true;await connectPublic();return;}
  emit({mode:'login',error:navigator.onLine?'Impossible de vérifier la connexion à la caisse. Réessayez dans un instant.':'Une première ouverture avec Internet est nécessaire.',connection:navigator.onLine?'error':'offline'});return;
 }
 const session=bootSession!==undefined?bootSession:(await supabase.auth.getSession()).data.session;
 if(session)await connect(session);else emit({mode:'login',session:null,publicAccess:false,role:null});
}

async function connect(session:Session){
 const gen=++generation;channel?.unsubscribe();channel=null;realtimeReady=false;emit({confirmedSnapshot:false,mode:'loading',session,publicAccess:false,role:null,data:emptySnapshot(),pending:[],error:'',connection:navigator.onLine?'connecting':'offline'});
 try{
  await durableDeviceId();await hydrateDraftBooks(`live-${session.user.id}`);
  const [cache,pending,acknowledged]=await Promise.all([readCache(session.user.id),readOperations(session.user.id),readAcknowledged(session.user.id)]);
  if(gen!==generation)return;
  if(cache)emit({data:cache,selectedServiceId:selectedFor(cache,session.user.id),lastSync:cache.server_time||null});emit({acknowledged,pending:pending.sort((a,b)=>a.createdAt.localeCompare(b.createdAt))});
  if(!navigator.onLine){const role=localStorage.getItem(`dipsy-role-${session.user.id}`) as Role|null;if(!role)throw new Error('Connectez-vous une première fois avec Internet.');emit({mode:'live',role,connection:'offline'});return;}
  const {data:role,error}=await supabase.rpc('caisse_my_role');if(error)throw error;if(!role)throw new Error('Accès non autorisé. Votre adresse doit être confirmée et autorisée par l’administrateur.');
  if(gen!==generation)return;localStorage.setItem(`dipsy-role-${session.user.id}`,role);emit({mode:'live',role});
  subscribe();await refresh();await flush();
 }catch(e){if(gen!==generation)return;emit({mode:'login',role:null,error:(e as Error).message,connection:'error'});}
}
function subscribe(){if(channel||!state.session)return;channel=transport().channel(`caisse-${state.session.user.id}`);for(const table of ['caisse_table_order','caisse_services','caisse_service_closures','caisse_access','caisse_products','caisse_product_order','caisse_tables','caisse_clients','caisse_orders','caisse_order_lines','caisse_payments','caisse_payment_reversals','caisse_backup_jobs','caisse_events','caisse_table_sessions','dipsy_reservations'])channel.on('postgres_changes',{event:'*',schema:'public',table},()=>{clearTimeout(refreshTimer);refreshTimer=setTimeout(()=>void refresh(),200);});channel.subscribe(status=>{realtimeReady=status==='SUBSCRIBED';if(realtimeReady){void refresh();}else if(['CHANNEL_ERROR','TIMED_OUT','CLOSED'].includes(status)&&state.mode==='live'){emit({connection:navigator.onLine?'error':'offline',error:'La liaison temps réel est interrompue. Reconnexion automatique…'});}});}
export async function refresh(){
 // Coalesce reads, with at most one follow-up for callers arriving during a read.
 // Realtime events must never keep an acknowledgement waiting indefinitely.
 if(refreshPromise)await refreshPromise;
 if(state.mode!=='live'||!state.session)return;
 if(!navigator.onLine){emit({connection:'offline'});return;}
 if(refreshPromise)return refreshPromise;
 const gen=generation;const user=state.session.user.id;
 refreshPromise=(async()=>{
  try{
   const {data,error}=await transport().rpc('caisse_snapshot').abortSignal(AbortSignal.timeout(15000));if(error)throw error;if(!data)throw new Error('ACCESS_DENIED');if(gen!==generation)return;
   await saveCache(user,data as Snapshot);if(gen!==generation)return;
   const bound=await bindLegacyOperations(state.pending,data as Snapshot);if(gen!==generation)return;
   const rejected=bound.find(p=>p.status!=='queued');const queued=state.pending.some(p=>p.status==='queued');const retryError=queued&&state.error;
   emit({confirmedSnapshot:true,data:data as Snapshot,pending:bound,selectedServiceId:selectedFor(data as Snapshot,user),lastSync:(data as Snapshot).server_time||new Date().toISOString(),connection:rejected||retryError?'error':queued?'syncing':realtimeReady?'connected':'connecting',error:rejected?readableError(rejected.error||'Une opération doit être corrigée.'):retryError||''});
  }catch(e){if(gen===generation)emit({connection:navigator.onLine?'error':'offline',error:readableError((e as Error).message)});}
 })().finally(()=>{refreshPromise=null;});
 return refreshPromise;
}
export async function submit(kind:string,entityId:string,baseVersion:number,payload:Record<string,unknown>):Promise<'confirmed'|'queued'>{
 const parents=state.pending.filter(p=>p.entityId===entityId);if(parents.some(p=>p.status!=='queued')||parents.length&&(!chainKinds.has(kind)||parents.some(p=>!chainKinds.has(p.kind))))throw new Error('Une opération doit être vérifiée pour cet élément. Votre saisie reste conservée.');
 baseVersion=nextVersion(state.data,state.pending,kind,entityId,baseVersion);
 const actor=state.mode==='demo'?demoActor:state.session?.user.id;if(!actor)throw new Error('Connectez-vous avant de continuer.');
 const serviceId=operationService(state.data,{kind,entityId,payload})||(scopedKinds.has(kind)?state.selectedServiceId:null);
 if((state.data.schema_version||0)>=2&&scopedKinds.has(kind)){if(!serviceId)throw Error(readableError('SERVICE_REQUIRED'));if(state.data.services?.some(s=>s.id===serviceId&&s.status==='closed'))throw Error(readableError('SERVICE_CLOSED'));}
 const required=state.pending.filter(p=>p.status==='queued'&&(p.kind==='create_service'&&p.entityId===serviceId||p.kind==='save_table'&&(p.entityId===payload.table_id||Array.isArray(payload.table_ids)&&payload.table_ids.includes(p.entityId))||p.kind==='save_product'&&Array.isArray(payload.lines)&&payload.lines.some((l:any)=>l.product_id===p.entityId)));
 const dependsOn=[...new Set([...(parents.length?[parents.at(-1)!.id]:[]),...required.map(p=>p.id)])];
 const op:Operation={dependsOn,serviceId,id:crypto.randomUUID(),actor,kind,entityId,baseVersion,payload,deviceId:deviceId(),status:'queued',createdAt:new Date(Math.max(Date.now(),...state.pending.map(p=>new Date(p.createdAt).getTime()+1))).toISOString()};
 if(state.mode==='demo'){emit({data:applyDemo(state.data,op)});notify('Démo · modification enregistrée localement');return 'confirmed';}
 // Await the durable IndexedDB transaction before any HTTP request.
 try{await saveOperation(actor,op);}catch(e){emit({localSaveError:'Échec de sauvegarde sur cette tablette. Gardez cette page ouverte.',connection:'error',error:'Échec de sauvegarde locale. La saisie est conservée à l’écran.'});throw e;}
 emit({localSaveError:'',pending:state.pending.some(p=>p.id===op.id)?state.pending:[...state.pending,op],connection:navigator.onLine?'syncing':'offline'});
 if(kind==='create_service')selectService(entityId);
 const joined=flushPromise;await flush();
 // A new edit can enter while a previous flush is only refreshing its snapshot.
 // Send that unattempted edit now, without retrying an unknown payment response.
 if(joined&&state.pending.some(p=>p.id===op.id&&p.status==='queued')&&!sentOperationIds.has(op.id))await flush();
 const remaining=state.pending.find(p=>p.id===op.id);if(remaining&&remaining.status!=='queued')throw new Error(readableError(remaining.error||'Échec de l’opération'));
 return remaining?'queued':'confirmed';
}
export async function flush(){
 if(flushPromise)return flushPromise;
 if(state.mode!=='live'||!state.session||!navigator.onLine)return;
 const user=state.session.user.id;const gen=generation;
 const execute=async()=>{
  // Another tab may have confirmed or rejected an entry while this tab waited.
  const known=new Set(state.pending.map(p=>p.id));const persisted=await bindLegacyOperations(await readOperations(user));if(gen!==generation)return;
  const appended=state.pending.filter(p=>!known.has(p.id)&&!persisted.some(saved=>saved.id===p.id));
  emit({pending:[...persisted,...appended].sort((a,b)=>a.createdAt.localeCompare(b.createdAt))});
  const attempted=new Set<string>();
  while(gen===generation&&navigator.onLine){
   for(const child of state.pending.filter(p=>p.status==='queued'&&p.dependsOn?.some(id=>state.pending.some(q=>q.id===id&&q.status!=='queued')))){const failed={...child,status:'failed' as const,error:'DEPENDENCY_FAILED'};await saveOperation(user,failed);emit({pending:state.pending.map(p=>p.id===child.id?failed:p)});}
   const op=state.pending.find(p=>p.status==='queued'&&p.actor===user&&!attempted.has(p.id)&&!p.dependsOn?.some(id=>state.pending.some(q=>q.id===id))&&!state.pending.some(parent=>parent.id!==p.id&&(parent.kind==='create_service'&&parent.entityId===p.serviceId||p.kind==='save_order'&&parent.kind==='save_table'&&parent.entityId===p.payload.table_id)));if(!op)break;attempted.add(op.id);
   try{
    if((state.data.schema_version||0)>=2&&scopedKinds.has(op.kind)&&!op.serviceId){emit({connection:'error',error:'Une ancienne opération attend son rattachement à un service. Ouvrez la synchronisation.'});continue;}
    emit({connection:'syncing',error:''});sentOperationIds.add(op.id);const {error}=await transport().rpc((state.data.schema_version||0)>=2?'caisse_apply_service_operation':'caisse_apply_operation',(state.data.schema_version||0)>=2?{op:wireOperation(op),service_id:op.serviceId||null}:{op:wireOperation(op)}).abortSignal(AbortSignal.timeout(12000));if(error)throw error;
    // Confirmation precedes removing the outbox entry. A crash replays the same key.
    await confirmOperation(user,op);if(gen!==generation)return;emit({acknowledged:state.acknowledged.some(a=>a.id===op.id)?state.acknowledged:[...state.acknowledged,op],pending:state.pending.filter(p=>p.id!==op.id)});sentOperationIds.delete(op.id);
   }catch(e){
    if(gen!==generation)return;const err=e as {code?:string;message:string};
    const network=err.message.includes('DEPENDENCY_PENDING')||!err.code||err.code.startsWith('08')||['57014','53300','57P01','PGRST000','PGRST001','PGRST002','PGRST003'].includes(err.code);
    if(network){emit({connection:navigator.onLine?'error':'offline',error:'Connexion interrompue. Votre opération est conservée et sera vérifiée automatiquement.'});break;}
    const failed:Operation={...op,status:(err.message.includes('VERSION_CONFLICT')||err.message.includes('PRODUCT_LIST_CHANGED'))?'conflict':'failed',error:err.message};await saveOperation(user,failed);emit({pending:state.pending.map(p=>p.id===op.id?failed:p),connection:'error',error:readableError(err.message)});
   }
  }
 };
 flushPromise=(async()=>{
  try{
   // A suspended tab must not block every other tab forever. Never steal its lock.
   if(navigator.locks)await navigator.locks.request(`dipsy-flush-${user}`,{signal:AbortSignal.timeout(15000)},execute);else await execute();
  }catch(e){if(gen===generation){const err=e as Error;emit({connection:'error',error:['AbortError','TimeoutError'].includes(err.name)?'La synchronisation attend un autre onglet. Fermez les autres onglets de caisse puis cliquez sur Vérifier maintenant.':`Impossible de lire la file locale : ${err.message}`});}}
  finally{await refresh();}
 })().finally(()=>{flushPromise=null;});
 return flushPromise;
}
export async function dismissOperation(id:string,onArchived?:()=>void){if(!state.session)return;const op=state.pending.find(p=>p.id===id);if(!op||op.status==='queued')throw new Error('Une opération sans confirmation ne peut pas être supprimée. Reconnectez-vous pour vérifier son état.');await archiveOperation(state.session.user.id,op);onArchived?.();emit({pending:state.pending.filter(p=>p.id!==id)});await refresh();}
export function enterDemo(){if(state.pending.some(p=>p.status==='queued')){notify('Synchronisez les opérations en attente avant de changer de mode.');return;}++generation;channel?.unsubscribe();channel=null;const data=demoSnapshot();emit({confirmedSnapshot:true,selectedServiceId:defaultService(data.services||[])?.id||null,mode:'demo',session:null,publicAccess:false,role:'admin',data,pending:[],connection:'connected',error:'',lastSync:null});}
export async function logout(){if(state.pending.some(p=>p.status==='queued'))throw new Error('Des opérations attendent encore la confirmation du serveur. Synchronisez avant de vous déconnecter.');const user=state.session?.user.id;if(user){await clearCache(user);localStorage.removeItem(`dipsy-role-${user}`);}++generation;channel?.unsubscribe();channel=null;await supabase.auth.signOut();emit({mode:'login',session:null,publicAccess:false,role:null,data:emptySnapshot(),pending:[],error:'',connection:'connecting'});}
export function leaveDemo(){if(publicAvailable){void connectPublic();return;}void bootstrap();}
export function startEngine(){if(started)return;started=true;checkingPublic=true;
 restoreAuthReservation();startReservationHandoff(tokens=>supabase.auth.setSession(tokens));
 supabase.auth.onAuthStateChange((event,session)=>{bootSession=session;if(checkingPublic||state.publicAccess)return;if(event==='TOKEN_REFRESHED'){void refresh();return;}if(session){if(state.session?.user.id!==session.user.id||state.mode!=='live')setTimeout(()=>void connect(session),0);}else if(state.mode!=='demo'){++generation;channel?.unsubscribe();channel=null;emit({mode:'login',session:null,publicAccess:false,role:null,data:emptySnapshot(),pending:[]});}});
 if(!reservationLink().requested&&new URLSearchParams(location.search).get('demo')==='1'){checkingPublic=false;enterDemo();}else void bootstrap();
 window.addEventListener('offline',()=>{if(state.mode==='live')emit({connection:'offline'});});
 window.addEventListener('online',()=>{if(state.mode==='live'){subscribe();void refresh().then(flush);}else if(state.mode==='login'&&!state.session)void bootstrap();});
 document.addEventListener('visibilitychange',()=>{if(document.visibilityState==='visible'&&state.mode==='live')void refresh().then(flush);});
 window.addEventListener('beforeunload',e=>{if(state.pending.some(p=>p.status==='queued')){e.preventDefault();}});
 setInterval(()=>{if(state.mode==='live'&&navigator.onLine)void flush();},15000);
}
