
-- Data definitions are appended to the generated migration: db diff omits rows.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('knowledge-documents','knowledge-documents',false,10485760,
 array['application/pdf','application/vnd.openxmlformats-officedocument.wordprocessingml.document','text/plain','text/markdown'])
on conflict(id) do nothing;

select cron.schedule('knowledge-documents-every-minute','* * * * *',
 $job$ select net.http_post(
  url:=(select decrypted_secret from vault.decrypted_secrets where name='edge_functions_url')||'/knowledge-documents/work',
  headers:=jsonb_build_object('content-type','application/json','authorization','Bearer '||
   (select decrypted_secret from vault.decrypted_secrets where name='edge_functions_token')),
  body:='{}'::jsonb,timeout_milliseconds:=30000); $job$);
