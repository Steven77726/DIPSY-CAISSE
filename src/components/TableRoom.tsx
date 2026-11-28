import {useState} from 'react';
import {Plus,Pencil,UtensilsCrossed,Trash2,History} from 'lucide-react';
import type {Table,Order} from '../lib/domain';
import {euro,orderBalance,orderTotal,time} from '../lib/domain';
import {useServiceEngine,submit,notify} from '../lib/engine';
import {tableState,independentTable} from '../lib/table-room';
import {TableForm} from './Settings';
import {Modal,Badge,Empty} from './Common';
import OperationNotice from './OperationNotice';
import TableRemoval from './TableRemoval';
import PaymentRecap from './PaymentRecap';
export default function TableRoom({selected,onSelect,draftTables,serviceId}:{serviceId:string;selected:string;onSelect:(t:Table)=>void;draftTables:Set<string>}){
 const {data,pending,role,serviceReadOnly}=useServiceEngine(serviceId);const[marking,setMarking]=useState(''),[managementError,setManagementError]=useState('');const [edit,setEdit]=useState<Table|null|undefined>();const [remove,setRemove]=useState<Table|null>(null);const [filter,setFilter]=useState('all');const [history,setHistory]=useState<Table|null>(null);const [detail,setDetail]=useState<Order|null>(null);
 const tables=data.tables.filter(t=>t.active&&independentTable(t)),selectedTable=tables.find(t=>t.id===selected);const state=tableState(data,selected);
 const waiting=(t:Table)=>pending.some(p=>p.entityId===t.id||p.kind==='save_order'&&p.payload.table_id===t.id||p.entityId===tableState(data,t.id).order?.id);
 const color=(t:Table)=>draftTables.has(t.id)&&tableState(data,t.id).state==='free'?'occupied':tableState(data,t.id).state;
 const free=tables.filter(t=>color(t)==='free'&&!waiting(t)).length,shown=tables.filter(t=>filter==='all'||color(t)===filter);
 const blocked=serviceReadOnly||!!selectedTable&&waiting(selectedTable);const roomOperation=pending.find(p=>p.entityId===selected||p.entityId===state.session?.id);
 const tickets=history?data.orders.filter(o=>o.table_id===history.id).sort((a,b)=>b.created_at.localeCompare(a.created_at)):[];
 async function mark(t:Table){if(marking||waiting(t)||draftTables.has(t.id))return;const current=tableState(data,t.id),occupied=current.state==='free';setMarking(t.id);setManagementError('');try{const r=await submit('set_table_availability',t.id,t.version,{occupied,session_id:current.session?.id||null});notify(r==='queued'?'État de la table en attente de confirmation':occupied?'Table marquée occupée':current.order?`Table disponible · ticket #${current.order.number} conservé dans Encaissements`:'Table disponible');}catch(e){setManagementError((e as Error).message);}finally{setMarking('');}}
 return <section className="caisse-room" aria-label="Tables de Dipsy Caisse"><div className="room-heading"><div><h2>Vos tables <span className="room-availability" aria-live="polite">{free} disponible{free>1?'s':''} / {tables.length}</span></h2><p>Vert : libre · Rouge : occupée · Orange : à encaisser</p></div>{role==='admin'&&<button className="btn primary compact" disabled={serviceReadOnly} onClick={()=>setEdit(null)}><Plus size={17}/>Créer une table</button>}</div>
 <div className="room-filters" aria-label="Filtrer les tables">{[{id:'all',label:'Toutes'},{id:'free',label:'Libres'},{id:'occupied',label:'Occupées'},{id:'due',label:'À encaisser'}].map(f=><button key={f.id} aria-pressed={filter===f.id} className={filter===f.id?'active':''} onClick={()=>setFilter(f.id)}>{f.label}<b>{f.id==='all'?tables.length:tables.filter(t=>color(t)===f.id).length}</b></button>)}</div>
 <div className="room-grid">{shown.map(t=>{const s=tableState(data,t.id),busy=serviceReadOnly||waiting(t)||marking===t.id||draftTables.has(t.id);return <article className="room-table-wrap" key={t.id}>
  <button className={`room-table ${color(t)} ${selected===t.id?'selected':''}`} aria-pressed={selected===t.id} onClick={()=>onSelect(t)}><span><UtensilsCrossed size={18}/><small>{waiting(t)?'Confirmation en cours':draftTables.has(t.id)?'Modification locale':s.label}</small></span><strong>{t.label}</strong><span><small>{t.seats} places</small><b>{s.order&&s.state!=='free'?euro(orderBalance(data,s.order.id)):s.state==='occupied'?'Sans ticket':'Disponible'}</b></span></button>
  {role==='admin'&&<div className="room-table-tools"><button aria-label={`Renommer la table ${t.label}`} disabled={busy} onClick={()=>setEdit(t)}><Pencil size={14}/>Renommer</button>{data.table_availability&&<button className={s.state==='free'?'table-mark-occupied':'table-mark-free'} aria-label={`Marquer ${t.label} ${s.state==='free'?'occupée':'disponible'}`} disabled={busy} onClick={()=>void mark(t)}>{s.state==='free'?'Occupée':'Disponible'}</button>}</div>}
 </article>;})}</div>{managementError&&<p className="form-error" role="alert">{managementError}</p>}

 {!shown.length&&<div className="room-empty">{tables.length?'Aucune table dans ce filtre.':'Créez vos tables avec le nom de votre choix : Cohen, David, Anniversaire…'}</div>}
 {selectedTable&&<div className="room-selected"><span><strong>{selectedTable.label}</strong> · {state.label}</span><div><button className="btn secondary compact" onClick={()=>setHistory(selectedTable)}><History size={16}/>Anciens tickets</button>{role==='admin'&&<><button className="btn secondary compact" disabled={blocked} onClick={()=>setEdit(selectedTable)}><Pencil size={15}/>Renommer</button><button className="btn secondary compact danger-text" disabled={blocked} onClick={()=>setRemove(selectedTable)}><Trash2 size={16}/>Supprimer</button></>}</div></div>}
 {history&&<Modal title={`Tickets · ${history.label}`} subtitle="Tous les tickets de cette table dans le service sélectionné." wide onClose={()=>{setHistory(null);setDetail(null);}}>{tickets.length?<div className="table-ticket-history">{tickets.map(o=><button key={o.id} className="btn secondary full" onClick={()=>setDetail(o)}><span>Ticket #{o.number} · {time(o.created_at)}</span><Badge status={o.status}/><strong>{euro(orderTotal(data,o.id))}</strong></button>)}</div>:<Empty title="Aucun ancien ticket">Les commandes de cette table apparaîtront ici.</Empty>}{detail&&<PaymentRecap data={data} order={data.orders.find(o=>o.id===detail.id)||detail} showItems/>}</Modal>}
 {remove&&<TableRemoval table={remove} onClose={()=>setRemove(null)}/>} {roomOperation&&<OperationNotice operation={roomOperation}/>} {edit!==undefined&&<TableForm serviceId={serviceId} table={edit||undefined} onClose={()=>setEdit(undefined)}/>}
 </section>;
}
