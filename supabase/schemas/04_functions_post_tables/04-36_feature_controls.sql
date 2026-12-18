-- Private policy lookup: callers cannot use it to inspect another tenant.
-- Public boolean wrapper keeps the path parser private and cannot bypass the
-- existing Storage tenant policy. Ordinary attachment access stays unchanged.
create function public.ai_document_original_available(p_bucket text,p_name text)
returns boolean language sql stable security definer set search_path='' as $$
  select p_bucket is distinct from 'knowledge-documents' or
    public.is_integration_available(public.media_storage_path_organization_id(p_bucket,p_name),'ai');
$$;
revoke all on function public.ai_document_original_available(text,text) from public;
grant execute on function public.ai_document_original_available(text,text) to authenticated,anon,service_role;

-- Tenant-facing checks continue to use is_integration_available with scope checks.
create function public.organization_feature_enabled(p_organization_id uuid,p_feature text)
returns boolean language sql stable security definer set search_path='' as $$
  select coalesce((select coalesce(a.enabled,c.default_enabled)
    from public.integration_catalogue c left join public.organization_integration_availability a
      on a.organization_id=p_organization_id and a.integration_id=c.id
    where c.id=p_feature and p_feature in ('ai','whatsapp_web')),false);
$$;

create function public.ai_feature_authorization(p_organization_id uuid)
returns bigint language sql volatile security definer set search_path='' as $$
  select case when public.organization_feature_enabled(p_organization_id,'ai')
      and public.is_organization_active(p_organization_id)
    then coalesce((select revision from public.organization_integration_settings
      where organization_id=p_organization_id),0) else null end;
$$;

-- Serialize persisted AI output with Super Admin changes. A response from an
-- older control revision cannot arrive after disable/re-enable and be sent.
create function public.persist_authorized_ai_messages(p_organization_id uuid,p_revision bigint,p_rows jsonb)
returns setof public.messages language plpgsql security definer set search_path='' as $$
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
end; $$;

create function public.authorize_feature_message_send(p_message_id uuid)
returns boolean language plpgsql volatile security definer set search_path='' as $$
declare m public.messages; control bigint;
begin
  select * into m from public.messages where id=p_message_id;
  if not found or m.direction<>'outgoing' or m.status->>'pending' is null or m.status ? 'failed' then return false; end if;
  if m.service='whatsapp-web' and not public.organization_feature_enabled(m.organization_id,'whatsapp_web') then return false; end if;
  select control_revision into control from public.ai_message_authorizations where message_id=m.id;
  if found then return coalesce(public.ai_feature_authorization(m.organization_id)=control,false); end if;
  if exists(select 1 from public.agents where id=m.agent_id and organization_id=m.organization_id and ai
    and coalesce(extra->>'kind','') not in ('chatbot_runtime','external_chatbot')) then
    return public.organization_feature_enabled(m.organization_id,'ai');
  end if;
  return true;
end; $$;

create function public.enforce_outgoing_feature_controls() returns trigger
language plpgsql security definer set search_path='' as $$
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
end; $$;
create trigger enforce_outgoing_feature_controls before insert on public.messages
for each row execute function public.enforce_outgoing_feature_controls();

-- RLS is restrictive so broad existing Owner policies cannot bypass the switch.
-- Deterministic chatbot runtime actors and human memberships stay accessible.
create policy "AI module availability" on public.agents as restrictive for all to authenticated,anon
using(not ai or coalesce(extra->>'kind','') in ('chatbot_runtime','external_chatbot')
  or public.is_integration_available(organization_id,'ai'))
with check(not ai or coalesce(extra->>'kind','') in ('chatbot_runtime','external_chatbot')
  or public.is_integration_available(organization_id,'ai'));

create function public.apply_feature_availability_change() returns trigger
language plpgsql security definer set search_path='' as $$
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
end; $$;
create trigger apply_feature_availability_change after insert or update on public.organization_integration_availability
for each row execute function public.apply_feature_availability_change();

revoke all on function public.organization_feature_enabled(uuid,text),public.ai_feature_authorization(uuid),
  public.persist_authorized_ai_messages(uuid,bigint,jsonb),public.authorize_feature_message_send(uuid),
  public.enforce_outgoing_feature_controls(),public.apply_feature_availability_change() from public,anon,authenticated;
grant execute on function public.organization_feature_enabled(uuid,text),public.ai_feature_authorization(uuid),
  public.persist_authorized_ai_messages(uuid,bigint,jsonb),public.authorize_feature_message_send(uuid) to service_role;
