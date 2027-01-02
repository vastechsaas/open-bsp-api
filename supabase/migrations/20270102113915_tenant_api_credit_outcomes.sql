alter table "public"."api_requests" add column "provider_message_id" text;

CREATE UNIQUE INDEX api_requests_provider_message_id_key ON public.api_requests USING btree (provider_message_id);

alter table "public"."api_requests" add constraint "api_requests_provider_message_id_key" UNIQUE using index "api_requests_provider_message_id_key";

set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.api_delivery_receipt(p_org uuid, p_sender text, p_provider_id text, p_status text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r public.api_requests;
  next_status text;
begin
  if p_status is null or p_status not in ('sent','delivered','read','failed') then
    return 'invalid_result';
  end if;
  select * into r from public.api_requests where organization_id=p_org
    and sender_address=p_sender and provider_message_id=p_provider_id for update;
  if not found then return 'not_found'; end if;
  if p_status='sent' then return r.status; end if;
  next_status := case when p_status='failed' then 'failed' else 'delivered' end;
  if r.status=next_status then return r.status; end if;
  if r.status<>'accepted' then return 'conflict'; end if;
  update public.api_requests set status=next_status where id=r.id;
  insert into public.api_credit_ledger(organization_id,request_id,entry_type,amount)
    values(r.organization_id,r.id,case when next_status='failed' then 'release' else 'settle' end,1);
  return next_status;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.api_dispatch_result(p_org uuid, p_request uuid, p_sender text, p_result text, p_provider_id text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r public.api_requests;
  next_status text;
begin
  if p_result is null or p_result not in ('accepted','uncertain','rejected')
    or (p_result='accepted' and (nullif(btrim(p_provider_id),'') is null or length(p_provider_id)>512))
    or (p_result<>'accepted' and p_provider_id is not null) then
    return 'invalid_result';
  end if;
  select * into r from public.api_requests where id=p_request and organization_id=p_org
    and sender_address=p_sender for update;
  if not found then return 'not_found'; end if;
  if r.provider_message_id is not null and r.provider_message_id is distinct from p_provider_id then
    return 'conflict';
  end if;
  if r.status not in ('queued','uncertain') then return r.status; end if;
  next_status := case when p_result='rejected' then 'failed' else p_result end;
  update public.api_requests set status=next_status,provider_message_id=p_provider_id where id=r.id;
  update public.api_outbox set state='published' where request_id=r.id;
  if next_status='failed' then
    insert into public.api_credit_ledger(organization_id,request_id,entry_type,amount)
      values(r.organization_id,r.id,'release',1);
  end if;
  return next_status;
end;
$function$
;

revoke execute on function public.api_dispatch_result(uuid,uuid,text,text,text) from public,anon,authenticated;
revoke execute on function public.api_delivery_receipt(uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.api_dispatch_result(uuid,uuid,text,text,text) to service_role;
grant execute on function public.api_delivery_receipt(uuid,text,text,text) to service_role;


