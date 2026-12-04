-- Only the service-role backup RPC needs this longer execution budget.
-- No permissions, encryption rules or payment timeouts are changed.
alter function public.caisse_backup_worker_pull() set statement_timeout='55s';
notify pgrst,'reload schema';
