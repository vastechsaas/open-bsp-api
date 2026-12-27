set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.wake_whatsapp_call_cleanup()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare base text; token text;
begin
  -- Expiry of private negotiation material must not depend on Edge availability
  -- or on worker secrets having been provisioned correctly.
  with expired as (
    select call_id from public.whatsapp_call_sessions
    where expires_at<=clock_timestamp() and (offer is not null or answer is not null)
    order by expires_at limit 100 for update skip locked
  )
  update public.whatsapp_call_sessions s set offer=null,answer=null
    from expired where s.call_id=expired.call_id;
  if not exists(select 1 from public.whatsapp_call_sessions where next_cleanup_at<=clock_timestamp()) then return; end if;
  select decrypted_secret into base from vault.decrypted_secrets where name='edge_functions_url' limit 1;
  select decrypted_secret into token from vault.decrypted_secrets where name='whatsapp_calling_worker_token' limit 1;
  if coalesce(base,'')='' or coalesce(token,'')='' then return; end if;
  perform net.http_post(url:=rtrim(base,'/')||'/whatsapp-calling/cleanup',
    headers:=jsonb_build_object('Authorization','Bearer '||token,'Content-Type','application/json'),
    body:='{}'::jsonb,timeout_milliseconds:=55000);
end;
$function$
;


