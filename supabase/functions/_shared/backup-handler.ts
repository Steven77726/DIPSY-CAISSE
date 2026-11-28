type Identity={runId:string};type Dependencies={verify:(token:string)=>Promise<Identity>;rpc:(name:string,args:Record<string,unknown>)=>Promise<unknown>};
export function backupHandler(dependencies:Dependencies){return async(req:Request)=>{
 const response=(status:number,body:unknown)=>new Response(JSON.stringify(body),{status,headers:{'Content-Type':'application/json','Cache-Control':'no-store','X-Content-Type-Options':'nosniff'}});
 if(req.method!=='POST')return response(405,{error:'POST_REQUIRED'});
 const bearer=req.headers.get('Authorization');if(!bearer?.startsWith('Bearer '))return response(401,{error:'BACKUP_IDENTITY_REQUIRED'});
 let identity:Identity;try{identity=await dependencies.verify(bearer.slice(7));}catch{return response(401,{error:'BACKUP_IDENTITY_DENIED'});}
 let body:Record<string,unknown>;try{const text=await req.text();if(text.length>4096)return response(413,{error:'REQUEST_TOO_LARGE'});body=JSON.parse(text);if(!body||typeof body!=='object'||Array.isArray(body))return response(400,{error:'INVALID_REQUEST'});}catch{return response(400,{error:'INVALID_REQUEST'});}
 try{
  if(body.action==='pull')return response(200,await dependencies.rpc('caisse_backup_worker_pull',{}));
  if(!['ack','fail'].includes(String(body.action))||!/^[-a-f0-9]{36}$/.test(String(body.id||'')))return response(400,{error:'INVALID_BACKUP_ACTION'});
  if(body.action==='ack'&&(!/^[a-f0-9]{64}$/.test(String(body.sha256||''))||!/^\d+$/.test(String(body.artifact_id||''))))return response(400,{error:'INVALID_BACKUP_PROOF'});
  const url=body.action==='ack'?`https://github.com/Steven77726/DIPSY-CAISSE/actions/runs/${identity.runId}/artifacts/${body.artifact_id}`:'';
  return response(200,await dependencies.rpc('caisse_backup_worker_result',{jid:body.id,digest:body.sha256||'',url,success:body.action==='ack'}));
 }catch{return response(503,{error:'BACKUP_RETRY_REQUIRED'});}
};}
