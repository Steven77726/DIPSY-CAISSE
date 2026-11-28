import {useRef,useState} from 'react';
import {useEngine,getEngine,selectService,notify} from '../lib/engine';
import {useDraftSyncStatus} from '../lib/draft-sync';
import {localDrafts,prepareLocalDraft,manageLocalDraft} from '../lib/local-drafts';
import type {LocalDraft} from '../lib/local-drafts';
import type {Draft} from '../lib/order-drafts';
import {euro,orderTotal,readableError} from '../lib/domain';
import {independentTable,tableState} from '../lib/table-room';
import {Modal} from './Common';
import TicketLines from './TicketLines';

export default function LocalDrafts({onResume}:{onResume:()=>void}){
 const state=useEngine(),scope=`${state.mode}-${state.session?.user.id||'demo'}`;
 useDraftSyncStatus(scope,state.data,state.pending);
 const entries=localDrafts(scope,state.data,state.pending);
 const [entry,setEntry]=useState<LocalDraft|null>(null),[destination,setDestination]=useState('__choose__'),[busy,setBusy]=useState(false),[error,setError]=useState('');const guard=useRef(false);
 const order=entry&&state.data.orders.find(o=>o.id===entry.draft.id),service=entry&&state.data.services?.find(s=>s.id===entry.serviceId);
 let preview:Draft|undefined,reason='';try{if(entry){if(!order&&destination==='__choose__')reason='Choisissez la destination de cette saisie.';else preview=prepareLocalDraft(entry,state.data,state.pending,order?undefined:destination);}}catch(e){reason=(e as Error).message;}
 const originalTotal=entry?.draft.lines.reduce((n,l)=>n+l.quantity*l.unit_price_cents,0)||0;
 async function act(resume:boolean){if(!entry||guard.current||resume&&!preview)return;guard.current=true;setBusy(true);setError('');try{
  const latest=getEngine();if(resume){const reviewed=prepareLocalDraft(entry,latest.data,latest.pending,order?undefined:destination);if(JSON.stringify(reviewed)!==JSON.stringify(preview))throw Error('Les prix ou le ticket serveur ont changé. Vérifiez la nouvelle proposition avant de reprendre.');}
  await manageLocalDraft(scope,latest.session!.user.id,entry,latest.data,latest.pending,resume?preview:undefined);
  if(resume){selectService(entry.serviceId);setEntry(null);onResume();notify('Saisie reprise avec sa copie conservée · confirmation serveur en cours');}else{setEntry(null);notify('Copie conservée dans Paramètres → Brouillons · aucun ticket ni règlement serveur modifié');}
 }catch(e){setError((e as Error).message);}finally{guard.current=false;setBusy(false);}}
 if(!entries.length)return null;
 return <section className="local-drafts" aria-label="Saisies locales non transmises"><h3>Saisies locales à vérifier</h3><p>Ces articles sont conservés sur cet appareil. Consultez chaque saisie pour la reprendre ou en garder une copie sans la transmettre.</p><div className="draft-recovery-list">{entries.map(e=>{const s=state.data.services?.find(s=>s.id===e.serviceId),t=state.data.tables.find(t=>t.id===e.draft.table_id);return <article key={e.key+e.draft.id}><div><strong>{t?.label||e.draft.label||(e.draft.table_id?'Ticket sans table reconnue':'Commande libre')}</strong><span>{s?`${s.business_date} · ${s.name}`:'Service non reconnu'} · {e.draft.lines.length} ligne(s)</span><small>{euro(e.draft.lines.reduce((n,l)=>n+l.quantity*l.unit_price_cents,0))}{e.draft.saveError?` · ${readableError(e.draft.saveError)}`:''}</small></div><button type="button" className="btn secondary compact" onClick={()=>{setEntry(structuredClone(e));setDestination('__choose__');setError('');}}>Consulter la saisie</button></article>;})}</div>
 {entry&&<Modal wide title="Vérifier la saisie locale" subtitle={service?`${service.business_date} · ${service.name}`:'Service non reconnu'} onClose={()=>{if(!busy)setEntry(null);}}><div className="info-note">Aucun règlement n’est créé par cette reprise. La copie d’origine sera conservée dans Paramètres → Brouillons avant toute action.</div><TicketLines lines={entry.draft.lines} showControls={false} canCorrect={false} quantityDisabled correctionDisabled onQuantity={()=>{}} onCorrect={()=>{}}/><p>Montant de la copie : <strong>{euro(originalTotal)}</strong></p>
 {order?<p>Ticket serveur #{order.number} : <strong>{euro(orderTotal(state.data,order.id))}</strong>. {preview?'La reprise applique les articles de cette copie au ticket ouvert après votre vérification.':'Les données confirmées restent conservées.'}</p>:<label>Destination de cette saisie<select value={destination} disabled={busy} onChange={e=>{setDestination(e.target.value);setError('');}}><option value="__choose__">Choisir explicitement une destination</option><option value="">Commande libre</option>{state.data.tables.filter(t=>t.active&&t.service_id===entry.serviceId&&independentTable(t)&&!tableState(state.data,t.id).order).map(t=><option key={t.id} value={t.id}>{t.label}</option>)}</select></label>}
 {order&&<details><summary>Voir le ticket serveur avant reprise</summary><TicketLines lines={state.data.lines.filter(l=>l.order_id===order.id)} showControls={false} canCorrect={false} quantityDisabled correctionDisabled onQuantity={()=>{}} onCorrect={()=>{}}/></details>}
 {preview&&<p className="info-note">Total après reprise : <strong>{euro(preview.lines.reduce((n,l)=>n+l.quantity*l.unit_price_cents,0))}</strong>. Les nouveaux articles utilisent les tarifs actuels ; les lignes déjà confirmées gardent leur prix et leur TVA.</p>}{reason&&<p className="info-note">{reason}</p>}{error&&<p className="form-error" role="alert">{error}</p>}
 <div className="modal-actions"><button type="button" className="btn secondary" disabled={busy} onClick={()=>void act(false)}>Archiver cette saisie locale</button><button type="button" className="btn primary" disabled={busy||!preview} onClick={()=>void act(true)}>{busy?'Vérification…':'Reprendre et ouvrir le ticket'}</button></div><p className="fine-print">Archiver conserve les articles sur cet appareil et les retire des transmissions actives. Les tickets et paiements déjà enregistrés sur le serveur restent inchangés.</p></Modal>}
 </section>;
}
