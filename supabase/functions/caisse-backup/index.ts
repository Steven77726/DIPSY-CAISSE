import{verifyBackupIdentity}from'../_shared/backup-auth.ts';import{backupHandler}from'../_shared/backup-handler.ts';
const endpoint=Deno.env.get('SUPABASE_URL');const serverKey=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
if(!endpoint||!serverKey)throw Error('BACKUP_SERVER_CONFIGURATION_MISSING');
Deno.serve(backupHandler({verify:verifyBackupIdentity,rpc:async(name,args)=>{
 const response=await fetch(endpoint+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:serverKey,Authorization:'Bearer '+serverKey,'Content-Type':'application/json'},body:JSON.stringify(args),signal:AbortSignal.timeout(60000)});
 if(!response.ok)throw Error('BACKUP_DATABASE_ERROR');return await response.json();
}}));
