-- Reapply existing schema-source ACLs after the reviewed QR migrations.
-- Required on self-hosted instances with permissive postgres table defaults.
-- Additive feature rollout only: do not change any other application ACLs.
revoke all on public.whatsapp_web_pairings, public.whatsapp_web_accounts,
  public.whatsapp_web_dispatches, public.whatsapp_web_bot_accounts,
  public.whatsapp_web_bot_jobs, public.whatsapp_web_bot_outputs
  from public, anon, authenticated;
grant all on public.whatsapp_web_pairings, public.whatsapp_web_accounts,
  public.whatsapp_web_dispatches, public.whatsapp_web_bot_accounts,
  public.whatsapp_web_bot_jobs, public.whatsapp_web_bot_outputs to service_role;
