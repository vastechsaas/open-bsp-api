-- Scheduling/publication are deployment metadata; include in generated migration.
select cron.schedule('whatsapp-call-cleanup','10 seconds','select public.wake_whatsapp_call_cleanup();');
alter publication supabase_realtime add table public.whatsapp_calls;
