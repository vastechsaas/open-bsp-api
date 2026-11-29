-- Append this scheduling statement to the generated additive migration.
select cron.schedule('whatsapp-web-maintenance','30 seconds',
  $job$ select net.http_post(
    url:=(select decrypted_secret from vault.decrypted_secrets where name='edge_functions_url')||'/whatsapp-web-management/maintenance',
    headers:=jsonb_build_object('content-type','application/json','authorization','Bearer '||
      (select decrypted_secret from vault.decrypted_secrets where name='edge_functions_token')),
    body:='{}'::jsonb,timeout_milliseconds:=10000); $job$);
