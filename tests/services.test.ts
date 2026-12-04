import {it,expect,vi,afterEach} from 'vitest';
import {demoSnapshot} from '../src/lib/demo';import {accounting,emptySnapshot} from '../src/lib/domain';
import {scopeService,defaultService,operationService} from '../src/lib/services';
import {freshDraft,readServiceDraftBook,writeDraftBook,serviceDraftKey} from '../src/lib/order-drafts';
afterEach(()=>vi.unstubAllGlobals());
it('sépare les services en conservant la carte, et rattache les paiements après minuit au service',()=>{
 const data=demoSnapshot(),a=data.services![0];a.business_date='2026-11-27';const b={...a,id:'other',business_date:'2027-02-03'};data.services!.push(b);const unrelated={...data.orders[0],id:'other-order',service_id:b.id};data.orders.push(unrelated);data.tables.push({...data.tables[0],id:'other-table',service_id:b.id});data.payments.forEach(p=>p.created_at='2026-11-28T02:00:00Z');
 const selected=scopeService(data,a.id);expect(selected.orders.some(o=>o.id===unrelated.id)).toBe(false);expect(selected.tables.some(t=>t.id==='other-table')).toBe(false);expect(selected.products).toBe(data.products);
 const report=accounting(selected,'2026-11-27','2026-11-27');expect(report.total.gross).toBe(selected.payments.reduce((n,p)=>n+p.amount_cents,0));expect(accounting(selected,'2026-11-28','2026-11-28').total.gross).toBe(0);
 expect(defaultService(data.services!,'2026-11-27')!.id).toBe(a.id);
});
it('conserve la destination d’une opération même si la caisse sélectionnée change',()=>{const s=demoSnapshot();const o=s.orders[0];expect(operationService(s,{kind:'pay',entityId:o.id,payload:{},serviceId:'captured'})).toBe('captured');expect(operationService(s,{kind:'pay',entityId:o.id,payload:{}})).toBe(o.service_id);expect(operationService(s,{kind:'save_product',entityId:'p',payload:{}})).toBeNull();});
it('importe un ancien brouillon une seule fois, en conservant sa saisie et son ancien fichier',()=>{
 const memory=new Map<string,string>();vi.stubGlobal('localStorage',{getItem:(k:string)=>memory.get(k)||null,setItem:(k:string,v:string)=>memory.set(k,v)});vi.stubGlobal('sessionStorage',{getItem:()=>null});
 const s=demoSnapshot(),a=s.services![0].id;const original={...freshDraft(),edited:true,revision:7,lines:[{...s.lines[0],id:'draft-line'}]};writeDraftBook('dipsy-order-book-v2-live-user',{selected:original.id,drafts:{[original.id]:original}});const raw=memory.get('dipsy-order-book-v2-live-user');
 const first=readServiceDraftBook('live-user',a,s,[]);expect(first.drafts[original.id]).toMatchObject({revision:7,edited:true,service_id:a});writeDraftBook(serviceDraftKey('live-user',a),first);
 const other=readServiceDraftBook('live-user','other-service',s,[]);expect(other.drafts[original.id]).toBeUndefined();expect(memory.get('dipsy-order-book-v2-live-user')).toBe(raw);
});
it('les clôtures utilisent leur copie figée des articles, sans changer la carte partagée',()=>{const data=demoSnapshot(),v=data.services![0];const old=data.lines.map(l=>({...l}));data.service_closures=[{service_id:v.id,operation_id:'x',closed_at:'',closed_by:'x',sha256:'x',report:{schema_version:1,service:v,summary:{} as any,data:{orders:data.orders,lines:old,payments:data.payments,tables:data.tables,clients:data.clients}}}];data.lines[0].name='Nouvelle saisie';expect(scopeService(data,v.id).lines[0].name).toBe(old[0].name);expect(scopeService(data,v.id).products).toBe(data.products);});

it('la reprise garde le service créé avant le dernier cache, par preuve durable de création',async()=>{const {retainedServiceId}=await import('../src/lib/services');const s=emptySnapshot();s.services=[{id:'old',business_date:'2026-12-04',name:'Ancien',status:'open',version:1,created_at:''}];const op={kind:'create_service',entityId:'new',payload:{business_date:'2027-01-01',name:'Futur'},createdAt:''}as any;expect(retainedServiceId(s,[op],[],'new')).toBe('new');expect(retainedServiceId(s,[],[op],'new')).toBe('new');expect(retainedServiceId(s,[],[],'new')).toBe('old');});
