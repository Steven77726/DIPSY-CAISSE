import {useState} from 'react';
import {RefreshCw} from 'lucide-react';
import type {Operation} from '../lib/domain';
import {readableError} from '../lib/domain';
import {flush,refresh,dismissOperation,useEngine,bindLegacyOperation} from '../lib/engine';

export default function OperationNotice({operation,resumeLabel='Reprendre après vérification',detail,onResolved}:{operation:Operation;resumeLabel?:string;detail?:string;onResolved?:()=>void}){
 const engine=useEngine();const unbound=(engine.data.schema_version||0)>=2&&!operation.serviceId&&['save_order','save_table'].includes(operation.kind);const [target,setTarget]=useState(engine.selectedServiceId||'');
 const [busy,setBusy]=useState(false);const [error,setError]=useState('');
 const queued=operation.status==='queued';
 async function recover(){if(busy)return;setBusy(true);setError('');try{
  if(unbound){await bindLegacyOperation(operation.id,target);await refresh();}
  else if(queued){await flush();await refresh();}
  else{await refresh();await dismissOperation(operation.id,onResolved);}
 }catch(e){setError((e as Error).message);}finally{setBusy(false);}}
 return <div className={queued?'info-note operation-notice':'form-error operation-notice'} role={queued?'status':'alert'}>
  <strong>{queued?'Vérification en cours':'Cette opération n’a pas été enregistrée'}</strong>
  <p>{queued?'Votre ticket est conservé sur cet appareil. La connexion doit confirmer l’enregistrement avant de continuer.':detail||readableError(operation.error||'Le serveur a refusé cette modification.')}</p>
  {!queued&&<p>La tentative refusée sera conservée dans les archives locales. Le ticket serveur et les encaissements restent conservés.</p>}
  {unbound&&<label>Service de cette ancienne opération<select value={target} onChange={e=>setTarget(e.target.value)}><option value="">Choisir un service</option>{engine.data.services?.filter(s=>s.status==='open').map(s=><option value={s.id} key={s.id}>{s.business_date} · {s.name}</option>)}</select></label>}
  <button type="button" className="btn secondary full" disabled={busy||unbound&&!target} onClick={()=>void recover()}><RefreshCw size={15} className={busy?'spin':''}/>{busy?'Vérification…':unbound?'Rattacher et vérifier avec le même identifiant':queued?'Vérifier maintenant':resumeLabel}</button>
  {error&&<p role="alert">{error}</p>}
 </div>;
}
