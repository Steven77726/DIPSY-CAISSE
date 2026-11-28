import type{BackupJob}from'./domain';
export function backupHealth(jobs:BackupJob[]=[],now=Date.now()){
 const sorted=[...jobs].sort((a,b)=>b.created_at.localeCompare(a.created_at));const lastDaily=sorted.find(j=>j.kind==='daily'&&j.status==='complete');const failed=sorted.filter(j=>j.status==='failed');const pending=sorted.filter(j=>['pending','processing'].includes(j.status));const delayed=pending.filter(j=>now-new Date(j.created_at).getTime()>45*60*1000);const dailyLate=lastDaily?now-new Date(lastDaily.completed_at||lastDaily.created_at).getTime()>26*3600000:sorted.length>0&&now-new Date(sorted.at(-1)!.created_at).getTime()>45*60*1000;
 return{lastDaily,failed,pending,delayed,dailyLate,needsAttention:!!(failed.length||delayed.length||dailyLate)};
}
