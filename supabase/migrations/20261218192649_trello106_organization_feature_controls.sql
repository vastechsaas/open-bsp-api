

  create table "public"."ai_message_authorizations" (
    "message_id" uuid not null,
    "organization_id" uuid not null,
    "control_revision" bigint not null
      );


alter table "public"."ai_message_authorizations" enable row level security;

CREATE INDEX ai_message_authorizations_org_idx ON public.ai_message_authorizations USING btree (organization_id);

CREATE UNIQUE INDEX ai_message_authorizations_pkey ON public.ai_message_authorizations USING btree (message_id);

alter table "public"."ai_message_authorizations" add constraint "ai_message_authorizations_pkey" PRIMARY KEY using index "ai_message_authorizations_pkey";

alter table "public"."ai_message_authorizations" add constraint "ai_message_authorizations_message_id_fkey" FOREIGN KEY (message_id) REFERENCES public.messages(id) ON DELETE CASCADE not valid;

alter table "public"."ai_message_authorizations" validate constraint "ai_message_authorizations_message_id_fkey";

alter table "public"."ai_message_authorizations" add constraint "ai_message_authorizations_organization_id_fkey" FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE not valid;

alter table "public"."ai_message_authorizations" validate constraint "ai_message_authorizations_organization_id_fkey";

set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.ai_feature_authorization(p_organization_id uuid)
 RETURNS bigint
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when public.organization_feature_enabled(p_organization_id,'ai')
      and public.is_organization_active(p_organization_id)
    then coalesce((select revision from public.organization_integration_settings
      where organization_id=p_organization_id),0) else null end;
$function$
;

CREATE OR REPLACE FUNCTION public.apply_feature_availability_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare account record;
begin
  if new.integration_id not in ('ai','whatsapp_web') or (tg_op='UPDATE' and new.enabled is not distinct from old.enabled) then return new; end if;
  if not new.enabled then
    -- Never automatically replay unsent output after an administrator re-enables.
    update public.messages m set status=(m.status-'pending')||jsonb_build_object('failed',clock_timestamp(),
      'errors',jsonb_build_array(jsonb_build_object('code',0,'title','Feature disabled by Super Admin')))
    where m.organization_id=new.organization_id and m.direction='outgoing' and m.status->>'pending' is not null
      and m.status->>'sent' is null and (
        (new.integration_id='whatsapp_web' and m.service='whatsapp-web'
          and not exists(select 1 from public.whatsapp_web_dispatches where message_id=m.id and phase in ('submitting','uncertain'))) or
        (new.integration_id='ai' and (exists(select 1 from public.ai_message_authorizations where message_id=m.id)
          or exists(select 1 from public.agents where id=m.agent_id and ai
            and coalesce(extra->>'kind','') not in ('chatbot_runtime','external_chatbot')))));
    if new.integration_id='whatsapp_web' then
      update public.whatsapp_web_dispatches set phase='failed',lease_until=clock_timestamp()
      where organization_id=new.organization_id and phase in ('prepared','deferred');
    end if;
    if new.integration_id='ai' then
      update public.knowledge_document_jobs set status=case when phase='provider_started' then 'review' else 'failed' end,
        error_code='ai_disabled',lease=null,lease_until=null,updated_at=clock_timestamp()
      where organization_id=new.organization_id and status in ('queued','processing');
      update public.knowledge_document_versions set state='failed',error_code='ai_disabled'
      where organization_id=new.organization_id and state in ('queued','extracting')
        and exists(select 1 from public.knowledge_document_jobs where version_id=knowledge_document_versions.id
          and kind='extract' and error_code='ai_disabled');
    end if;
  end if;
  if new.integration_id='whatsapp_web' then
    -- State revision fences delayed Node input/output without logging out the bridge.
    for account in select address from public.whatsapp_web_bot_accounts where organization_id=new.organization_id loop
      perform public.refresh_whatsapp_web_bot_state(new.organization_id,account.address);
    end loop;
  end if;
  return new;
end; $function$
;

CREATE OR REPLACE FUNCTION public.authorize_feature_message_send(p_message_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m public.messages; control bigint;
begin
  select * into m from public.messages where id=p_message_id;
  if not found or m.direction<>'outgoing' or m.status->>'pending' is null then return false; end if;
  if m.service='whatsapp-web' and not public.organization_feature_enabled(m.organization_id,'whatsapp_web') then return false; end if;
  select control_revision into control from public.ai_message_authorizations where message_id=m.id;
  if found then return public.ai_feature_authorization(m.organization_id)=control; end if;
  if exists(select 1 from public.agents where id=m.agent_id and organization_id=m.organization_id and ai
    and coalesce(extra->>'kind','') not in ('chatbot_runtime','external_chatbot')) then
    return public.organization_feature_enabled(m.organization_id,'ai');
  end if;
  return true;
end; $function$
;

CREATE OR REPLACE FUNCTION public.enforce_outgoing_feature_controls()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- Signed echoes/history and receipts are not new outbound submissions.
  if new.direction<>'outgoing' or new.status->>'pending' is null then return new; end if;
  if new.service='whatsapp-web' and not public.organization_feature_enabled(new.organization_id,'whatsapp_web') then
    raise insufficient_privilege using message='WhatsApp Web is disabled by Super Admin';
  end if;
  if exists(select 1 from public.agents where id=new.agent_id and organization_id=new.organization_id and ai
      and coalesce(extra->>'kind','') not in ('chatbot_runtime','external_chatbot'))
      and not public.organization_feature_enabled(new.organization_id,'ai') then
    raise insufficient_privilege using message='AI module is disabled by Super Admin';
  end if;
  return new;
end; $function$
;

CREATE OR REPLACE FUNCTION public.organization_feature_enabled(p_organization_id uuid, p_feature text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select coalesce(a.enabled,c.default_enabled)
    from public.integration_catalogue c left join public.organization_integration_availability a
      on a.organization_id=p_organization_id and a.integration_id=c.id
    where c.id=p_feature and p_feature in ('ai','whatsapp_web')),false);
$function$
;

CREATE OR REPLACE FUNCTION public.persist_authorized_ai_messages(p_organization_id uuid, p_revision bigint, p_rows jsonb)
 RETURNS SETOF public.messages
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare item jsonb; saved public.messages;
begin
  perform 1 from public.organization_integration_settings where organization_id=p_organization_id for share;
  if public.ai_feature_authorization(p_organization_id) is distinct from p_revision or p_revision is null then
    return;
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows)>100 or octet_length(p_rows::text)>1048576 then
    raise exception 'Invalid AI output batch' using errcode='22023';
  end if;
  for item in select value from jsonb_array_elements(p_rows) loop
    if item->>'organization_id' is distinct from p_organization_id::text
      or item->>'direction' not in ('outgoing','internal')
      or not exists(select 1 from public.conversations where id=(item->>'conversation_id')::uuid
        and organization_id=p_organization_id and organization_address=item->>'organization_address'
        and service::text=item->>'service')
      or (item->>'agent_id' is not null and not exists(select 1 from public.agents
        where id=(item->>'agent_id')::uuid and organization_id=p_organization_id and ai
          and coalesce(extra->>'kind','') not in ('chatbot_runtime','external_chatbot'))) then
      raise insufficient_privilege using message='AI output scope mismatch';
    end if;
    insert into public.messages(organization_id,conversation_id,service,organization_address,
      contact_address,group_address,thread_id,direction,agent_id,content,status,timestamp)
    values(p_organization_id,(item->>'conversation_id')::uuid,(item->>'service')::public.service,
      item->>'organization_address',item->>'contact_address',item->>'group_address',item->>'thread_id',
      (item->>'direction')::public.direction,(item->>'agent_id')::uuid,item->'content',
      coalesce(item->'status',jsonb_build_object('pending',clock_timestamp())),
      coalesce((item->>'timestamp')::timestamptz,clock_timestamp())) returning * into saved;
    insert into public.ai_message_authorizations(message_id,organization_id,control_revision)
      values(saved.id,p_organization_id,p_revision);
    return next saved;
  end loop;
end; $function$
;

CREATE OR REPLACE FUNCTION public.apply_whatsapp_web_session_event(p_pairing_id uuid, p_organization_id uuid, p_phone_number text, p_event text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.whatsapp_web_pairings; a public.whatsapp_web_accounts; addr text:='whatsapp-web:'||p_phone_number;
begin
  select * into r from public.whatsapp_web_pairings where id=p_pairing_id;
  if not found or r.organization_id<>p_organization_id or r.phone_number<>p_phone_number then raise exception 'Session scope mismatch' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-phone:'||p_phone_number,0));
  select * into r from public.whatsapp_web_pairings where id=p_pairing_id for update;
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-account:'||r.organization_id::text||':'||addr,0));
  select * into a from public.whatsapp_web_accounts where organization_id=r.organization_id and address=addr for update;
  if p_event='connected' then
    if a.pairing_id=p_pairing_id then
      -- Socket recovery never undoes an intentional disconnect or a newer pairing.
      if not a.logout_pending and exists(select 1 from public.organizations_addresses where organization_id=a.organization_id and address=addr and status='connected') then
        update public.whatsapp_web_accounts set link_connected=true where organization_id=a.organization_id and address=addr;
      end if;
    else
      if r.phase not in ('starting','pairing','unknown') or r.expires_at<clock_timestamp() or not public.organization_feature_enabled(r.organization_id,'whatsapp_web') or not public.is_organization_active(r.organization_id) or not exists(select 1 from public.agents where organization_id=r.organization_id and user_id=r.user_id and not ai and extra->>'role'='owner' and coalesce(extra#>>'{invitation,status}','accepted')='accepted') then raise exception 'Pairing no longer authorized' using errcode='42501'; end if;
      if exists(select 1 from public.whatsapp_web_accounts where phone_number=p_phone_number and organization_id<>r.organization_id) then raise exception 'Number already owned' using errcode='42501'; end if;
      insert into public.organizations_addresses(organization_id,service,address,status,extra)
        values(r.organization_id,'whatsapp-web',addr,'connected',jsonb_build_object('phone_number',p_phone_number,'connection_method','linked_device','connection_issue',null))
        on conflict(organization_id,address) do update set status='connected',extra=excluded.extra;
      insert into public.whatsapp_web_accounts(organization_id,address,phone_number,pairing_id)
        values(r.organization_id,addr,p_phone_number,r.id) on conflict(organization_id,address) do update
        set pairing_id=excluded.pairing_id,control_revision=public.whatsapp_web_accounts.control_revision+1,link_connected=true,logout_pending=false;
      update public.whatsapp_web_pairings set phase='paired' where id=r.id;
    end if;
  elsif a.pairing_id=p_pairing_id and p_event in ('disconnected','logged_out','temporary_ban') then
    update public.whatsapp_web_accounts set link_connected=false,
      control_revision=control_revision+case when p_event='disconnected' then 0 else 1 end,
      logout_pending=case when p_event='disconnected' then logout_pending else false end
      where organization_id=a.organization_id and address=addr;
    if p_event<>'disconnected' then
      update public.organizations_addresses set status='disconnected',extra=jsonb_build_object('connection_issue',p_event) where organization_id=a.organization_id and address=addr;
    end if;
  end if;
  return jsonb_build_object('address',addr,'phase',(select phase from public.whatsapp_web_pairings where id=r.id));
end; $function$
;

CREATE OR REPLACE FUNCTION public.authorize_whatsapp_web_send(p_message_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.whatsapp_web_dispatches; a public.whatsapp_web_accounts;
begin
  select * into d from public.whatsapp_web_dispatches where message_id=p_message_id;
  if not found then return false; end if;
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-account:'||d.organization_id::text||':'||d.address,0));
  select * into a from public.whatsapp_web_accounts where organization_id=d.organization_id and address=d.address;
  if not found then return false; end if;
  if not public.organization_feature_enabled(a.organization_id,'whatsapp_web') or a.control_revision<>d.account_revision or a.logout_pending or not public.is_organization_active(a.organization_id) or not exists(select 1 from public.organizations_addresses where organization_id=a.organization_id and address=a.address and status='connected') then return false; end if;
  if not exists(select 1 from public.messages m join public.agents g on g.id=m.agent_id and g.organization_id=m.organization_id where m.id=p_message_id and m.status->>'pending' is not null and not g.ai and coalesce(g.extra#>>'{invitation,status}','accepted')='accepted' and g.extra->>'role' in ('owner','admin','supervisor','member','agent') and not exists(select 1 from public.contacts_addresses c where c.organization_id=m.organization_id and c.address=m.contact_address and c.status='blocked'))
    and not public.is_authorized_whatsapp_web_bot_message(p_message_id) then return false; end if;
  update public.whatsapp_web_dispatches set phase='submitting',lease_until=clock_timestamp()+interval '2 minutes'
    where message_id=p_message_id and phase='prepared' and lease_until>clock_timestamp();
  return found;
end; $function$
;

CREATE OR REPLACE FUNCTION public.claim_whatsapp_web_bot_job(p_job_id uuid)
 RETURNS public.whatsapp_web_bot_jobs
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare j public.whatsapp_web_bot_jobs; c public.whatsapp_web_bot_accounts;
begin
  select * into j from public.whatsapp_web_bot_jobs where id=p_job_id for update skip locked;
  if not found or j.status not in ('pending','processing','reconciling') or j.next_attempt_at>clock_timestamp()
    or j.lease_until>clock_timestamp() then return null; end if;
  select * into strict c from public.whatsapp_web_bot_accounts where organization_id=j.organization_id and address=j.address;
  if c.revision<>j.revision or c.generation<>j.generation
    or (j.kind='inbound' and (not public.organization_feature_enabled(c.organization_id,'whatsapp_web') or not c.enabled or not c.connected or not public.is_organization_active(c.organization_id)
      or exists(select 1 from public.messages m join public.contacts_addresses ca
        on ca.organization_id=m.organization_id and ca.address=m.contact_address
        where m.id=j.source_message_id and ca.status='blocked'))) then
    update public.whatsapp_web_bot_jobs set status='cancelled',lease_until=null where id=j.id;
    return null;
  end if;
  if j.kind='inbound' and (c.acknowledged_revision<>c.revision or exists(
    select 1 from public.whatsapp_web_bot_jobs before_job
      join public.messages before_message on before_message.id=before_job.source_message_id
      join public.messages current_message on current_message.id=j.source_message_id
    where before_job.organization_id=j.organization_id and before_job.address=j.address
      and before_job.kind='inbound' and before_job.status in ('pending','processing','reconciling')
      and before_message.contact_address=current_message.contact_address
      and (before_job.created_at,before_job.id)<(j.created_at,j.id)
  )) then return null; end if;
  if j.attempts>=5 and j.status='pending' then
    update public.whatsapp_web_bot_jobs set status='failed',last_error='Routing retry limit reached' where id=j.id;
    return null;
  end if;
  update public.whatsapp_web_bot_jobs set status=case when status='pending' then 'processing' else 'reconciling' end,
    attempts=least(5,attempts+case when status='pending' then 1 else 0 end),lease_until=clock_timestamp()+interval '90 seconds'
    where id=j.id returning * into j;
  return j;
end; $function$
;

CREATE OR REPLACE FUNCTION public.claim_whatsapp_web_dispatch(p_message_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m public.messages; a public.whatsapp_web_accounts; d public.whatsapp_web_dispatches;
begin
  select * into m from public.messages where id=p_message_id for update;
  if not found or m.service<>'whatsapp-web' or m.direction<>'outgoing' or m.status->>'pending' is null then return null; end if;
  select * into a from public.whatsapp_web_accounts where organization_id=m.organization_id and address=m.organization_address;
  if not found then raise exception 'Account not found'; end if;
  select * into d from public.whatsapp_web_dispatches where message_id=m.id for update;
  if found and (d.phase not in ('prepared','deferred') or d.next_attempt_at>clock_timestamp() or (d.phase='prepared' and d.lease_until>clock_timestamp())) then return null; end if;
  if not public.organization_feature_enabled(m.organization_id,'whatsapp_web') then return null; end if;
  if not public.is_organization_active(m.organization_id) or a.logout_pending or not exists(select 1 from public.organizations_addresses where organization_id=a.organization_id and address=a.address and status='connected') then raise exception 'Account disconnected or organization inactive'; end if;
  if not exists(select 1 from public.agents where id=m.agent_id and organization_id=m.organization_id and not ai and coalesce(extra#>>'{invitation,status}','accepted')='accepted' and extra->>'role' in ('owner','admin','supervisor','member','agent'))
    and not public.is_authorized_whatsapp_web_bot_message(m.id) then raise exception 'Authorized human or bound runtime sender required'; end if;
  if exists(select 1 from public.contacts_addresses where organization_id=m.organization_id and address=m.contact_address and status='blocked') then raise exception 'Contact blocked'; end if;
  insert into public.whatsapp_web_dispatches(message_id,organization_id,address,account_revision)
    values(m.id,m.organization_id,m.organization_address,a.control_revision)
    on conflict(message_id) do update set phase='prepared',lease_until=clock_timestamp()+interval '2 minutes',preparations=public.whatsapp_web_dispatches.preparations+1,account_revision=a.control_revision;
  return jsonb_build_object('message',to_jsonb(m),'phone_number',a.phone_number,'peer',substring(m.contact_address from length('whatsapp-web:')+1),'revision',a.control_revision);
end; $function$
;

CREATE OR REPLACE FUNCTION public.knowledge_document_worker(p_action text, p_job uuid DEFAULT NULL::uuid, p_lease uuid DEFAULT NULL::uuid, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare j public.knowledge_document_jobs; v public.knowledge_document_versions; d public.knowledge_documents; eid uuid; item jsonb; ord integer[]; i integer; next_cursor integer;
begin
 if auth.role() is distinct from 'service_role' then raise insufficient_privilege; end if;
 if p_action='confirm' then
   select * into v from public.knowledge_document_versions where id=p_job for update;
   if not found or v.state<>'uploading' then return jsonb_build_object('unchanged',true); end if;
   if not exists(select 1 from public.knowledge_documents where id=v.document_id and not disabled)
     or not exists(select 1 from public.knowledge_document_settings where organization_id=v.organization_id and enabled) then raise exception 'document_disabled'; end if;
   if (p_data->>'bytes')::integer is distinct from v.bytes or p_data->>'sha256' is distinct from v.sha256 then raise exception 'checksum_mismatch'; end if;
   update public.knowledge_document_versions set state='queued',error_code=null where id=v.id;
   insert into public.knowledge_document_jobs(organization_id,version_id,kind,actor) values(v.organization_id,v.id,'extract',v.created_by) on conflict do nothing;
   return jsonb_build_object('ok',true);
 end if;
 if p_action='claim' then
   -- A model call may already have been billed: never automatically retry it.
   update public.knowledge_document_jobs set status='review',error_code='generation_uncertain',lease=null,lease_until=null,updated_at=clock_timestamp()
   where status='processing' and kind='generate' and phase='provider_started' and lease_until<clock_timestamp();
   update public.knowledge_document_jobs set status='failed',error_code='processing_exhausted',lease=null,lease_until=null
   where status='processing' and phase='pending' and attempts>=3 and lease_until<clock_timestamp();
   update public.knowledge_document_versions target set state='failed',error_code='processing_exhausted'
   from public.knowledge_document_jobs x where x.version_id=target.id and x.kind='extract' and x.status='failed'
    and x.error_code='processing_exhausted' and target.state='extracting';
   select x.* into j from public.knowledge_document_jobs x join public.knowledge_document_versions y on y.id=x.version_id
     join public.knowledge_documents z on z.id=y.document_id join public.knowledge_document_settings s on s.organization_id=x.organization_id and s.enabled
   where public.organization_feature_enabled(x.organization_id,'ai') and not z.disabled and public.is_organization_active(x.organization_id) and x.attempts<3 and (x.status='queued' and x.next_at<=clock_timestamp()
     or x.status='processing' and x.phase='pending' and x.lease_until<clock_timestamp())
   order by x.next_at,x.id for update of x skip locked limit 1;
   if not found then return null; end if;
   update public.knowledge_document_jobs set status='processing',attempts=attempts+1,lease=gen_random_uuid(),lease_until=clock_timestamp()+interval '3 minutes',updated_at=clock_timestamp()
   where id=j.id returning * into j;
   update public.knowledge_document_versions set state='extracting' where id=j.version_id and j.kind='extract';
 else
   select * into j from public.knowledge_document_jobs where id=p_job for update;
   if not found or j.status<>'processing' or j.lease is distinct from p_lease or j.lease_until<clock_timestamp() then raise serialization_failure using message='stale_job'; end if;
 end if;
 select * into v from public.knowledge_document_versions where id=j.version_id;
 select * into d from public.knowledge_documents where id=v.document_id for update;
 if not public.organization_feature_enabled(j.organization_id,'ai') or d.disabled or not public.is_organization_active(j.organization_id) or not exists(select 1 from public.knowledge_document_settings where organization_id=j.organization_id and enabled) then
   update public.knowledge_document_jobs set status='cancelled',lease=null,lease_until=null where id=j.id;
   update public.knowledge_document_versions set state='failed',error_code='processing_cancelled' where id=v.id and state in ('queued','extracting');
   return null;
 end if;
 if not exists(select 1 from public.agents where organization_id=j.organization_id and user_id=j.actor and extra->>'role' in ('owner','admin')) then
   update public.knowledge_document_jobs set status='cancelled',lease=null,lease_until=null,error_code='access_revoked' where id=j.id;
   update public.knowledge_document_versions set state='failed',error_code='access_revoked' where id=v.id and state in ('queued','extracting');
   return null;
 end if;
 if p_action='claim' then return jsonb_build_object('job',to_jsonb(j),'version',to_jsonb(v),'document',to_jsonb(d),
   'questions',coalesce((select jsonb_agg(s.question) from public.knowledge_document_answers l
     join public.knowledge_entries e on e.id=l.entry_id join public.knowledge_entry_revisions s on s.entry_id=e.id and s.version=e.version
     where l.version_id=v.id),'[]'::jsonb)); end if;
 if p_action='authorize_generation' then
   if j.kind<>'generate' or j.phase<>'pending' or j.calls>=10 then raise exception 'generation_limit'; end if;
   if not exists(select 1 from public.agents where id=j.agent_id and organization_id=j.organization_id and ai and user_id is null
     and coalesce(extra->>'kind','') not in ('chatbot_runtime','external_chatbot')) then raise insufficient_privilege; end if;
   update public.knowledge_document_jobs set phase='provider_started',calls=calls+1,updated_at=clock_timestamp() where id=j.id;
   return jsonb_build_object('ok',true);
 elsif p_action='error' then
   if length(coalesce(p_data->>'code','')) not between 1 and 64 then raise exception 'invalid_error'; end if;
   update public.knowledge_document_jobs set status=case when j.phase='provider_started' then 'review'
     when coalesce((p_data->>'retry')::boolean,false) and j.attempts<3 then 'queued' else 'failed' end,
     next_at=clock_timestamp()+make_interval(secs=>case when j.attempts=1 then 30 else 120 end),
     error_code=p_data->>'code',lease=null,lease_until=null,updated_at=clock_timestamp() where id=j.id;
   if j.kind='extract' then update public.knowledge_document_versions set state=case when coalesce((p_data->>'retry')::boolean,false) and j.attempts<3 then 'queued' else 'failed' end,error_code=p_data->>'code' where id=v.id; end if;
   return jsonb_build_object('ok',true);
 elsif p_action='extracted' then
   if j.kind<>'extract' or jsonb_typeof(p_data->'sections') is distinct from 'array' or jsonb_array_length(p_data->'sections') not between 1 and 50 then raise exception 'invalid_sections'; end if;
   if octet_length((p_data->'sections')::text)>1400000 or
     (select sum(length(x->>'text')) from jsonb_array_elements(p_data->'sections') x)>200000 then raise exception 'text_limit'; end if;
   update public.knowledge_document_versions set sections=p_data->'sections',state='ready',error_code=null where id=v.id;
   update public.knowledge_document_jobs set status='finished',lease=null,lease_until=null,updated_at=clock_timestamp() where id=j.id;
 elsif p_action='generated' then
   if j.kind<>'generate' or j.phase<>'provider_started' or jsonb_typeof(p_data->'items') is distinct from 'array'
     or jsonb_array_length(p_data->'items')>5 then raise exception 'invalid_candidates'; end if;
   next_cursor:=case when coalesce((p_data->>'has_more')::boolean,false) then j.cursor else least(jsonb_array_length(v.sections),j.cursor+5) end;
   if (select count(*) from public.knowledge_document_answers where version_id=v.id)+jsonb_array_length(p_data->'items')>50 then raise exception 'candidate_limit'; end if;
   i:=0;
   for item in select value from jsonb_array_elements(p_data->'items') loop
     ord:=array(select value::integer from jsonb_array_elements_text(item->'sections'));
     if cardinality(ord) not between 1 and 5 or exists(select 1 from unnest(ord) x where x<=j.cursor or x>least(jsonb_array_length(v.sections),j.cursor+5)) then raise exception 'invalid_citation'; end if;
     eid:=gen_random_uuid();
     insert into public.knowledge_entries(id,organization_id,source_key) values(eid,j.organization_id,'doc:'||v.id||':call:'||j.calls||':'||i)
       on conflict(organization_id,source_key) do nothing returning id into eid;
     if eid is not null then
       insert into public.knowledge_entry_revisions(organization_id,entry_id,version,action,actor,question,answer,aliases,tags,category,branch,source)
       values(j.organization_id,eid,1,'save',j.actor,btrim(item->>'question'),btrim(item->>'answer'),array(select value from jsonb_array_elements_text(coalesce(item->'aliases','[]'))),
         '{}',d.category,d.branch,left(d.title||' v'||v.number||' · '||array_to_string(ord,', '),1000));
       insert into public.knowledge_document_answers(organization_id,entry_id,version_id,sections) values(j.organization_id,eid,v.id,ord);
     end if;
     i:=i+1;
   end loop;
   update public.knowledge_document_jobs set cursor=next_cursor,status=case when next_cursor>=jsonb_array_length(v.sections) then 'finished' else 'queued' end,
     phase='pending',attempts=0,lease=null,lease_until=null,next_at=clock_timestamp()+interval '2 seconds',updated_at=clock_timestamp() where id=j.id;
 else raise exception 'unknown_action'; end if;
 return jsonb_build_object('ok',true);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.match_knowledge(p_organization_id uuid, p_question text, p_drafts boolean DEFAULT false)
 RETURNS TABLE(entry_id uuid, version integer, question text, answer text, branch text, source text, exact_match boolean, score integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  normalized text := btrim(regexp_replace(lower(left(p_question,1000)), '[[:space:][:punct:]،؟]+', ' ', 'g'));
  terms text[];
begin
  if auth.role()='service_role' then
    if not public.organization_feature_enabled(p_organization_id,'ai') or p_drafts or not public.is_organization_active(p_organization_id) then
      raise insufficient_privilege;
    end if;
  else
    perform public.require_knowledge_admin(p_organization_id);
  end if;
  terms := tsvector_to_array(to_tsvector('pg_catalog.simple',normalized));
  return query
  with eligible as (
    select r.* from public.knowledge_entries e join public.knowledge_entry_revisions r
      on r.entry_id=e.id and r.version=case when p_drafts then e.version else e.published_version end
    where e.organization_id=p_organization_id and not e.disabled
      and not exists(select 1 from public.knowledge_document_answers l
        join public.knowledge_document_versions v on v.id=l.version_id
        join public.knowledge_documents d on d.id=v.document_id
        where l.entry_id=e.id and d.disabled)
  ), ranked as (
    select r.*,
      exists(select 1 from unnest(array_append(r.aliases,r.question)) a
        where btrim(regexp_replace(lower(a),'[[:space:][:punct:]،؟]+',' ','g'))=normalized) as hit,
      (select count(*)::integer from unnest(terms) t where t not in
        ('i','what','the','is','in','where','to','of','do','you','a','your','are','please','an','at','my','can','for','me','about','how','ka','ki','hai','kya','کیا','ہے')
        and t=any(tsvector_to_array(to_tsvector('pg_catalog.simple',
          concat_ws(' ',r.question,r.branch,array_to_string(r.aliases||r.tags,' ')))))) as matches
    from eligible r
  )
  select t.entry_id,t.version,t.question,t.answer,t.branch,t.source,t.hit,t.matches
  from ranked t where t.hit or t.matches>0
  order by t.hit desc,t.matches desc,t.entry_id limit 12;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.refresh_whatsapp_web_bot_state(p_organization_id uuid, p_address text)
 RETURNS public.whatsapp_web_bot_accounts
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.whatsapp_web_bot_accounts; a public.whatsapp_web_accounts;
  current_connected boolean; reset_required boolean;
begin
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-account:'||p_organization_id::text||':'||p_address,0));
  select * into c from public.whatsapp_web_bot_accounts
    where organization_id=p_organization_id and address=p_address for update;
  if not found then return null; end if;
  select * into strict a from public.whatsapp_web_accounts
    where organization_id=p_organization_id and address=p_address;
  current_connected := public.organization_feature_enabled(p_organization_id,'whatsapp_web') and c.enabled and a.link_connected and not a.logout_pending
    and public.is_organization_active(p_organization_id)
    and exists(select 1 from public.organizations_addresses where organization_id=p_organization_id
      and address=p_address and service='whatsapp-web' and status='connected');
  reset_required := not public.organization_feature_enabled(p_organization_id,'whatsapp_web') or c.generation<>a.pairing_id or not c.enabled or a.logout_pending
    or not public.is_organization_active(p_organization_id)
    or not exists(select 1 from public.organizations_addresses where organization_id=p_organization_id
      and address=p_address and status='connected');
  if c.generation<>a.pairing_id or c.connected is distinct from current_connected then
    update public.whatsapp_web_bot_accounts set revision=revision+1,generation=a.pairing_id,
      connected=current_connected,updated_at=clock_timestamp()
      where organization_id=p_organization_id and address=p_address returning * into c;
  end if;
  insert into public.whatsapp_web_bot_jobs(organization_id,address,kind,revision,generation,connected,reset_session)
    values(c.organization_id,c.address,'state',c.revision,c.generation,c.connected,reset_required)
    on conflict (organization_id,address,revision) where kind='state' do nothing;
  update public.whatsapp_web_bot_accounts set checked_at=clock_timestamp()
    where organization_id=p_organization_id and address=p_address;
  return c;
end; $function$
;

CREATE OR REPLACE FUNCTION public.require_knowledge_admin(p_organization_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_integration_available(p_organization_id,'ai') or auth.uid() is null or not exists (
    select 1 from public.get_authorized_orgs('admin') as scope(id) where scope.id=p_organization_id
  ) then
    raise insufficient_privilege using message='Knowledge admin access required';
  end if;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.route_whatsapp_web_bot_input()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.whatsapp_web_bot_accounts;
begin
  if new.service<>'whatsapp-web' or new.direction<>'incoming'
    or new.content->>'type'<>'text' or new.content->>'kind'<>'text'
    or nullif(btrim(new.content->>'text'),'') is null then return new; end if;
  select * into c from public.whatsapp_web_bot_accounts where organization_id=new.organization_id
    and address=new.organization_address and enabled and connected;
  if not found or not public.organization_feature_enabled(new.organization_id,'whatsapp_web') or not public.is_organization_active(new.organization_id)
    or not exists(select 1 from public.chatbot_node_bridges r join public.chatbot_flow_versions v
      on v.organization_id=r.organization_id and v.id=r.flow_version_id and v.flow_id=r.flow_id and v.status='published'
      join public.chatbot_flows f on f.organization_id=r.organization_id and f.id=r.flow_id and f.status='active'
      where r.organization_id=c.organization_id and r.organization_address=c.address and r.engine='node' and r.sync_status='active')
    or exists(select 1 from public.contacts_addresses where organization_id=new.organization_id
      and address=new.contact_address and status='blocked') then return new; end if;
  insert into public.whatsapp_web_bot_jobs(organization_id,address,kind,revision,generation,connected,source_message_id)
    values(c.organization_id,c.address,'inbound',c.revision,c.generation,c.connected,new.id)
    on conflict(source_message_id) where kind='inbound' do nothing;
  return new;
end; $function$
;

grant delete on table "public"."ai_message_authorizations" to "service_role";

grant insert on table "public"."ai_message_authorizations" to "service_role";

grant references on table "public"."ai_message_authorizations" to "service_role";

grant select on table "public"."ai_message_authorizations" to "service_role";

grant trigger on table "public"."ai_message_authorizations" to "service_role";

grant truncate on table "public"."ai_message_authorizations" to "service_role";

grant update on table "public"."ai_message_authorizations" to "service_role";


  create policy "AI module availability"
  on "public"."agents"
  as restrictive
  for all
  to authenticated, anon
using (((NOT ai) OR (COALESCE((extra ->> 'kind'::text), ''::text) = ANY (ARRAY['chatbot_runtime'::text, 'external_chatbot'::text])) OR public.is_integration_available(organization_id, 'ai'::text)))
with check (((NOT ai) OR (COALESCE((extra ->> 'kind'::text), ''::text) = ANY (ARRAY['chatbot_runtime'::text, 'external_chatbot'::text])) OR public.is_integration_available(organization_id, 'ai'::text)));

  create policy "AI availability for document provenance"
  on "public"."knowledge_document_answers"
  as restrictive
  for select
  to authenticated
using (public.is_integration_available(organization_id, 'ai'::text));

  create policy "AI availability for document jobs"
  on "public"."knowledge_document_jobs"
  as restrictive
  for select
  to authenticated
using (public.is_integration_available(organization_id, 'ai'::text));

  create policy "AI availability for document settings"
  on "public"."knowledge_document_settings"
  as restrictive
  for select
  to authenticated
using (public.is_integration_available(organization_id, 'ai'::text));

  create policy "AI availability for document versions"
  on "public"."knowledge_document_versions"
  as restrictive
  for select
  to authenticated
using (public.is_integration_available(organization_id, 'ai'::text));

  create policy "AI availability for documents"
  on "public"."knowledge_documents"
  as restrictive
  for select
  to authenticated
using (public.is_integration_available(organization_id, 'ai'::text));

  create policy "AI availability for knowledge history"
  on "public"."knowledge_entry_revisions"
  as restrictive
  for select
  to authenticated
using (public.is_integration_available(organization_id, 'ai'::text));


CREATE TRIGGER enforce_outgoing_feature_controls BEFORE INSERT ON public.messages FOR EACH ROW EXECUTE FUNCTION public.enforce_outgoing_feature_controls();

CREATE TRIGGER apply_feature_availability_change AFTER INSERT OR UPDATE ON public.organization_integration_availability FOR EACH ROW EXECUTE FUNCTION public.apply_feature_availability_change();


  create policy "AI availability for document originals"
  on "storage"."objects"
  as restrictive
  for select
  to authenticated, anon
using (((bucket_id <> 'knowledge-documents'::text) OR public.is_integration_available(public.media_storage_path_organization_id(bucket_id, name), 'ai'::text)));


-- Trello 106 explicit ACLs and data backfill (diff generators omit these).

revoke all on public.ai_message_authorizations from public,anon,authenticated;
grant all on public.ai_message_authorizations to service_role;
revoke all on function public.organization_feature_enabled(uuid,text),public.ai_feature_authorization(uuid),
  public.persist_authorized_ai_messages(uuid,bigint,jsonb),public.authorize_feature_message_send(uuid),
  public.enforce_outgoing_feature_controls(),public.apply_feature_availability_change() from public,anon,authenticated;
grant execute on function public.organization_feature_enabled(uuid,text),public.ai_feature_authorization(uuid),
  public.persist_authorized_ai_messages(uuid,bigint,jsonb),public.authorize_feature_message_send(uuid) to service_role;

-- Preserve existing organization access; future organization default stays off.
insert into public.integration_catalogue(id,name,default_enabled) values('ai','AI module',false) on conflict do nothing;
insert into public.organization_integration_settings(organization_id) select id from public.organizations on conflict do nothing;
insert into public.organization_integration_availability(organization_id,integration_id,enabled) select id,'ai',true from public.organizations on conflict do nothing;
