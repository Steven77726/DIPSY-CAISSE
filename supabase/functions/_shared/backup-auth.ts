import {createRemoteJWKSet,jwtVerify} from 'jose';
const issuer='https://token.actions.githubusercontent.com';const keys=createRemoteJWKSet(new URL(issuer+'/.well-known/jwks'));
export const BACKUP_AUDIENCE='dipsy-caisse-encrypted-backups';
export async function verifyBackupIdentity(token:string,keySet:Parameters<typeof jwtVerify>[1]=keys){
 const {payload}=await jwtVerify(token,keySet,{issuer,audience:BACKUP_AUDIENCE,algorithms:['RS256'],maxTokenAge:'10m',clockTolerance:30});
 if(payload.repository_id!=='1460579277'||payload.repository_owner_id!=='282904749'||payload.repository!=='Steven77726/DIPSY-CAISSE'||payload.ref!=='refs/heads/main'||payload.workflow_ref!=='Steven77726/DIPSY-CAISSE/.github/workflows/backup.yml@refs/heads/main'||!/^\d+$/.test(String(payload.run_id||'')))throw Error('BACKUP_IDENTITY_DENIED');
 return{runId:String(payload.run_id)};
}
