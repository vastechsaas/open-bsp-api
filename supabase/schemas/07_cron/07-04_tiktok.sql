-- Data exception: append to generated migration. Disabled/unconfigured accounts
-- are not contacted; no webhook subscriptions are changed by this cron.
select cron.schedule('tiktok-token-refresh','17 */4 * * *',
  $job$ select net.http_post(
    url:=(select decrypted_secret from vault.decrypted_secrets where name='edge_functions_url')||'/tiktok-management/refresh-tokens',
    headers:=jsonb_build_object('content-type','application/json','authorization','Bearer '||
      (select decrypted_secret from vault.decrypted_secrets where name='edge_functions_token')),
    body:='{}'::jsonb,timeout_milliseconds:=30000); $job$);
