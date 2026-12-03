-- Generated schema diff; omit known unrelated Supabase table-grant revokes.
set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.ingest_whatsapp_web_batch(p_pairing_id uuid, p_batch jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.whatsapp_web_accounts; item jsonb; peer text; external text; incoming boolean; total integer:=0; content jsonb; stamp timestamptz; receipt jsonb;
begin
  select * into a from public.whatsapp_web_accounts where pairing_id=p_pairing_id;
  if not found or a.phone_number is distinct from p_batch->>'organization_address' then raise exception 'Unknown session' using errcode='42501'; end if;
  if coalesce((p_batch->>'history')::boolean,false) then return 0; end if;
  if jsonb_array_length(coalesce(p_batch->'messages','[]'))>200 or jsonb_array_length(coalesce(p_batch->'statuses','[]'))>200 then raise exception 'Batch too large'; end if;
  -- Receipts for known sends survive disconnect; they never create messages.
  for item in select value from jsonb_array_elements(coalesce(p_batch->'statuses','[]')) loop
    select coalesce(jsonb_object_agg(key,value),'{}') into receipt from jsonb_each(coalesce(item->'status','{}')) where key in ('sent','delivered','read','failed') and jsonb_typeof(value)='string';
    update public.messages set status=case when status->>'read' is not null or status->>'delivered' is not null then receipt-'failed' else receipt end
      where organization_id=a.organization_id and organization_address=a.address and external_id=item->>'external_id' and service='whatsapp-web';
  end loop;
  if a.logout_pending or not public.is_organization_active(a.organization_id) or not exists(select 1 from public.organizations_addresses where organization_id=a.organization_id and address=a.address and status='connected') then return 0; end if;
  for item in select value from jsonb_array_elements(coalesce(p_batch->'messages','[]')) loop
    peer:=item->>'conversation_address';
    if coalesce(peer,'') !~ '^([1-9][0-9]{7,14}|[0-9]+@lid)$' then continue; end if;
    external:=item->>'external_id';
    if coalesce(external,'') not like 'wmw.'||a.phone_number||'.%' then raise exception 'Message account mismatch' using errcode='42501'; end if;
    stamp:=(item->>'timestamp')::timestamptz;
    if stamp is null or stamp>clock_timestamp()+interval '5 minutes' then raise exception 'Invalid message time'; end if;
    -- Current bridges stamp the connected account as the sender of phone echoes.
    -- Older bridges omit it. Neither form is a new inbound customer message.
    incoming:=coalesce(item->>'sender_address','') not in ('',a.phone_number);
    content:=item->'content';
    if content->>'version' is distinct from '1' or coalesce(content->>'type','') not in ('text','file','data') or content->>'kind' is null then raise exception 'Unsupported message shape'; end if;
    if content->>'type'='file' and coalesce(content#>>'{file,uri}','')<>'' and content#>>'{file,uri}' not like 'internal://media/organizations/'||a.organization_id::text||'/attachments/%' then raise exception 'Media scope mismatch' using errcode='42501'; end if;
    perform pg_advisory_xact_lock(hashtextextended(a.address||':'||peer,158));
    insert into public.contacts_addresses(organization_id,service,address,extra)
      values(a.organization_id,'whatsapp-web','whatsapp-web:'||peer,jsonb_strip_nulls(jsonb_build_object('name',coalesce(item->>'conversation_name',item->>'sender_name'),'phone_number',case when peer not like '%@lid' then peer end))) on conflict(organization_id,address) do update set extra=excluded.extra;
    insert into public.messages(organization_id,service,organization_address,contact_address,external_id,direction,content,status,timestamp)
      values(a.organization_id,'whatsapp-web',a.address,'whatsapp-web:'||peer,external,
        case when incoming then 'incoming'::public.direction else 'outgoing'::public.direction end,content,
        case when incoming then jsonb_build_object('pending',stamp) else coalesce(item->'status',jsonb_build_object('sent',stamp))-'pending' end,stamp)
      on conflict(external_id) do nothing;
    total:=total+1;
  end loop;
  -- Apply edits/deletions only to known messages in this account.
  for item in select value from jsonb_array_elements(coalesce(p_batch->'edits','[]')) loop
    update public.messages set content=jsonb_build_object('text',item->>'text'),status=jsonb_build_object('edited',item->>'timestamp')
      where organization_id=a.organization_id and organization_address=a.address and external_id=item->>'original_message_id';
  end loop;
  for item in select value from jsonb_array_elements(coalesce(p_batch->'revokes','[]')) loop
    update public.messages set status=jsonb_build_object('deleted',item->>'timestamp') where organization_id=a.organization_id and organization_address=a.address and external_id=item->>'original_message_id';
  end loop;
  return total;
end; $function$
;


