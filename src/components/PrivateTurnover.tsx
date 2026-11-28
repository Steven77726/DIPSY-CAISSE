import {useEffect,useMemo,useState} from 'react';
import {euro} from '../lib/domain';
import {temporaryReveal} from '../lib/private-turnover';
export default function PrivateTurnover({total}:{total:number}){
 const [visible,setVisible]=useState(false);const reveal=useMemo(()=>temporaryReveal(setVisible),[]);
 useEffect(()=>{const hidden=()=>{if(document.hidden)reveal.hide();};window.addEventListener('blur',reveal.hide);document.addEventListener('visibilitychange',hidden);return()=>{reveal.dispose();window.removeEventListener('blur',reveal.hide);document.removeEventListener('visibilitychange',hidden);};},[reveal]);
 return <button type="button" className={`private-turnover ${visible?'revealed':''}`} onClick={reveal.show} aria-label={visible?`Cumul TTC du service : ${euro(total)}`:'Afficher le cumul TTC du service pendant deux secondes'} title="Cumul TTC des tickets du service, hors annulations · appuyer pour voir 2 secondes"><small>CA service</small><strong>{visible?euro(total):'✱ ✱ ✱ ✱'}</strong></button>;
}
