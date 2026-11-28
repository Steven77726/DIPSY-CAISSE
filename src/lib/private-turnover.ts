import type {Snapshot} from './domain';
// Confirmed TTC on the selected service, including open and paid tickets; never count cancellations twice.
export function confirmedServiceTurnover(data:Snapshot){const ids=new Set(data.orders.filter(o=>o.status!=='cancelled').map(o=>o.id));return data.lines.reduce((sum,line)=>sum+(ids.has(line.order_id)?line.total_cents:0),0);}
export function temporaryReveal(onChange:(visible:boolean)=>void){let timer:ReturnType<typeof setTimeout>|undefined;const hide=()=>{clearTimeout(timer);timer=undefined;onChange(false);};return{show(){clearTimeout(timer);onChange(true);timer=setTimeout(hide,2000);},hide,dispose(){clearTimeout(timer);}};}
