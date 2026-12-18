create function public.refresh_whatsapp_web_bot_state(p_organization_id uuid,p_address text)
returns public.whatsapp_web_bot_accounts
language plpgsql security definer set search_path='' as $$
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
end; $$;

create function public.configure_whatsapp_web_bot(p_organization_id uuid,p_address text,
  p_node_company_id text,p_enabled boolean,p_request_id uuid)
returns public.whatsapp_web_bot_accounts
language plpgsql security definer set search_path='' as $$
declare c public.whatsapp_web_bot_accounts; a public.whatsapp_web_accounts;
begin
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-account:'||p_organization_id::text||':'||p_address,0));
  if not public.is_organization_active(p_organization_id) then raise exception 'Organization inactive' using errcode='42501'; end if;
  select * into strict a from public.whatsapp_web_accounts where organization_id=p_organization_id and address=p_address;
  select * into c from public.whatsapp_web_bot_accounts where organization_id=p_organization_id and address=p_address for update;
  if found then
    if c.node_company_id<>p_node_company_id then raise exception 'Runtime binding cannot be reassigned' using errcode='42501'; end if;
    if c.configuration_request_id=p_request_id then
      if c.enabled<>p_enabled then raise exception 'Request ID already used' using errcode='22023'; end if;
      return public.refresh_whatsapp_web_bot_state(p_organization_id,p_address);
    end if;
    update public.whatsapp_web_bot_accounts set enabled=p_enabled,revision=revision+1,
      configuration_request_id=p_request_id,updated_at=clock_timestamp()
      where organization_id=p_organization_id and address=p_address;
  else
    insert into public.whatsapp_web_bot_accounts(organization_id,address,node_company_id,enabled,generation,configuration_request_id)
      values(p_organization_id,p_address,p_node_company_id,p_enabled,a.pairing_id,p_request_id);
  end if;
  return public.refresh_whatsapp_web_bot_state(p_organization_id,p_address);
end; $$;

create function public.route_whatsapp_web_bot_input() returns trigger
language plpgsql security definer set search_path='' as $$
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
end; $$;
create trigger route_whatsapp_web_bot_input after insert on public.messages
  for each row execute function public.route_whatsapp_web_bot_input();

create function public.refresh_whatsapp_web_bot_account_trigger() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  perform public.refresh_whatsapp_web_bot_state(new.organization_id,new.address);
  return new;
end; $$;
create trigger refresh_whatsapp_web_bot_account after update on public.whatsapp_web_accounts
  for each row execute function public.refresh_whatsapp_web_bot_account_trigger();
create trigger refresh_whatsapp_web_bot_address after update of status on public.organizations_addresses
  for each row when (new.service='whatsapp-web') execute function public.refresh_whatsapp_web_bot_account_trigger();

create function public.refresh_whatsapp_web_bot_lifecycle_trigger() returns trigger
language plpgsql security definer set search_path='' as $$
declare a record;
begin
  for a in select address from public.whatsapp_web_bot_accounts where organization_id=new.organization_id loop
    perform public.refresh_whatsapp_web_bot_state(new.organization_id,a.address);
  end loop;
  return new;
end; $$;
create trigger refresh_whatsapp_web_bot_lifecycle after update of status on public.organization_lifecycle
  for each row execute function public.refresh_whatsapp_web_bot_lifecycle_trigger();

create function public.claim_whatsapp_web_bot_job(p_job_id uuid)
returns public.whatsapp_web_bot_jobs
language plpgsql security definer set search_path='' as $$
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
end; $$;

revoke all on function public.refresh_whatsapp_web_bot_state(uuid,text),
  public.configure_whatsapp_web_bot(uuid,text,text,boolean,uuid),public.route_whatsapp_web_bot_input(),
  public.refresh_whatsapp_web_bot_account_trigger(),public.claim_whatsapp_web_bot_job(uuid)
  from public,anon,authenticated;
grant execute on function public.refresh_whatsapp_web_bot_state(uuid,text),
  public.configure_whatsapp_web_bot(uuid,text,text,boolean,uuid),public.claim_whatsapp_web_bot_job(uuid)
  to service_role;

create function public.complete_whatsapp_web_bot_job(p_job_id uuid,p_lease_until timestamptz,p_result jsonb)
returns boolean language plpgsql security definer set search_path='' as $$
declare j public.whatsapp_web_bot_jobs; m public.messages; c public.whatsapp_web_bot_accounts;
  node_id text; node_revision text; node_state text; qr_episode_number integer; qr_previous_node_id text;
begin
  select * into j from public.whatsapp_web_bot_jobs where id=p_job_id for update;
  if not found or j.status not in ('processing','reconciling') or j.lease_until is distinct from p_lease_until then return false; end if;
  select * into strict c from public.whatsapp_web_bot_accounts where organization_id=j.organization_id and address=j.address for update;
  if c.revision<>j.revision or c.generation<>j.generation then
    update public.whatsapp_web_bot_jobs set status='cancelled',lease_until=null where id=j.id;
    return false;
  end if;
  if j.kind='state' then
    if p_result->>'account_revision' is distinct from j.revision::text
      or p_result->>'generation' is distinct from j.generation::text
      or p_result->>'account_address' is distinct from j.address
      or (p_result->>'connected')::boolean is distinct from j.connected then raise exception 'Invalid account acknowledgment'; end if;
    update public.whatsapp_web_bot_accounts set acknowledged_revision=j.revision
      where organization_id=j.organization_id and address=j.address;
  else
    select * into strict m from public.messages where id=j.source_message_id;
    node_id:=p_result->>'conversation_id'; node_revision:=p_result->>'revision'; node_state:=p_result->>'state';
    if node_id is null or node_id!~'^[0-9]+$' or node_revision is null or node_revision!~'^[0-9]+$'
      or node_state is null or node_state not in ('human_owned','closed','bot_ready','bot_active')
      or p_result->>'openbsp_conversation_id' is distinct from m.conversation_id::text
      or p_result->>'account_address' is distinct from j.address then raise exception 'Invalid intake acknowledgment'; end if;
    if p_result#>>'{episode,node_conversation_id}' is distinct from node_id
      or coalesce(p_result#>>'{episode,episode_number}','')!~'^[1-9][0-9]*$' then
      raise exception 'Invalid linked-device episode acknowledgment'; end if;
    qr_episode_number:=(p_result#>>'{episode,episode_number}')::integer;
    qr_previous_node_id:=p_result#>>'{episode,previous_node_conversation_id}';
    if (qr_episode_number=1 and qr_previous_node_id is not null) or (qr_episode_number>1 and not exists(
      select 1 from public.chatbot_node_conversations n join public.conversations prior on prior.id=n.conversation_id
        where n.organization_id=j.organization_id and n.organization_address=j.address
          and n.node_conversation_id=qr_previous_node_id and n.state='closed' and n.episode_number=qr_episode_number-1
          and prior.contact_address=m.contact_address and n.conversation_id<>m.conversation_id
    )) then raise exception 'Invalid QR episode predecessor'; end if;
    insert into public.chatbot_node_conversations(organization_id,organization_address,node_conversation_id,conversation_id,
      human_owned,lifecycle_enabled,ownership_revision,state,last_inbound_wamid,last_synced_at,support_request,episode_number,previous_node_conversation_id)
      values(j.organization_id,j.address,node_id,m.conversation_id,node_state='human_owned',true,node_revision,node_state,
        p_result->>'last_inbound_wamid',clock_timestamp(),p_result->'support_request',qr_episode_number,qr_previous_node_id)
      on conflict(organization_id,organization_address,node_conversation_id) do update
        set ownership_revision=excluded.ownership_revision,state=excluded.state,human_owned=excluded.human_owned,
          last_inbound_wamid=excluded.last_inbound_wamid,last_synced_at=excluded.last_synced_at,support_request=excluded.support_request
        where public.chatbot_node_conversations.ownership_revision::numeric<=excluded.ownership_revision::numeric
          and public.chatbot_node_conversations.conversation_id=excluded.conversation_id;
  end if;
  update public.whatsapp_web_bot_jobs set status='succeeded',result=p_result-'support_request',lease_until=null,last_error=null where id=j.id;
  return true;
end; $$;

create function public.is_authorized_whatsapp_web_bot_message(p_message_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.whatsapp_web_bot_outputs o
    join public.whatsapp_web_bot_accounts b on b.organization_id=o.organization_id and b.address=o.address
    join public.whatsapp_web_accounts a on a.organization_id=b.organization_id and a.address=b.address
    join public.messages m on m.id=o.message_id and m.organization_id=o.organization_id and m.organization_address=o.address
    join public.conversations c on c.id=m.conversation_id and c.organization_id=m.organization_id
    join public.chatbot_node_bridges r on r.organization_id=b.organization_id and r.organization_address=b.address
    join public.chatbot_flow_versions v on v.organization_id=r.organization_id and v.id=r.flow_version_id and v.flow_id=r.flow_id and v.status='published'
    join public.chatbot_flows f on f.organization_id=r.organization_id and f.id=r.flow_id and f.status='active'
    join public.chatbot_node_conversations n on n.organization_id=o.organization_id
      and n.organization_address=o.address and n.node_conversation_id=o.node_conversation_id and n.conversation_id=c.id
    join public.agents g on g.id=m.agent_id and g.organization_id=m.organization_id
    where o.message_id=p_message_id and m.service='whatsapp-web' and m.direction='outgoing'
      and m.status->>'pending' is not null and b.enabled and b.connected and a.link_connected and not a.logout_pending
      and b.revision=o.revision and b.acknowledged_revision=b.revision and a.pairing_id=o.generation and b.generation=o.generation
      and r.engine='node' and r.sync_status='active' and public.is_organization_active(b.organization_id)
      and g.ai and g.extra->>'kind'='chatbot_runtime' and g.extra->>'mode'='active'
      and ((not n.human_owned and n.state in ('bot_ready','bot_active'))
        or (o.kind='takeover_notice' and n.human_owned and n.support_request->>'status'='handling'
          and m.content->>'text'='A support agent is now handling this chat. The chatbot is paused while they assist you.'))
      and n.pending_request_id is null
      and n.ownership_revision=o.ownership_revision and c.status not in ('closed','spam')
      and not exists(select 1 from public.contacts_addresses where organization_id=m.organization_id
        and address=m.contact_address and status='blocked'));
$$;

create function public.enqueue_whatsapp_web_bot_output(p_request_id uuid,p_organization_id uuid,p_address text,
  p_node_dispatch_id text,p_node_conversation_id text,p_revision bigint,p_generation uuid,p_ownership_revision text,
  p_peer text,p_text text,p_reply_to_id text,p_payload_hash text,p_kind text default 'reply')
returns public.whatsapp_web_bot_outputs language plpgsql security definer set search_path='' as $$
declare c public.whatsapp_web_bot_accounts; n public.chatbot_node_conversations;
  conv public.conversations; old_output public.whatsapp_web_bot_outputs; msg_id uuid; agent uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-account:'||p_organization_id::text||':'||p_address,0));
  select * into old_output from public.whatsapp_web_bot_outputs where request_id=p_request_id
    or (organization_id=p_organization_id and address=p_address and node_dispatch_id=p_node_dispatch_id);
  if found then
    if old_output.organization_id<>p_organization_id or old_output.address<>p_address
      or old_output.node_dispatch_id<>p_node_dispatch_id or old_output.payload_hash<>p_payload_hash
      then raise exception 'Request ID already used' using errcode='22023'; end if;
    return old_output;
  end if;
  select * into strict c from public.whatsapp_web_bot_accounts where organization_id=p_organization_id and address=p_address;
  if c.revision<>p_revision or c.generation<>p_generation or not c.enabled or not c.connected
    or c.acknowledged_revision<>c.revision or not public.is_organization_active(p_organization_id)
    then raise exception 'Account no longer eligible' using errcode='42501'; end if;
  select * into strict n from public.chatbot_node_conversations where organization_id=p_organization_id
    and organization_address=p_address and node_conversation_id=p_node_conversation_id;
  select * into strict conv from public.conversations where id=n.conversation_id and organization_id=p_organization_id for update;
  if p_peer is null or p_peer!~'^([1-9][0-9]{7,14}|[0-9]{1,32}@lid)$'
    or conv.organization_address<>p_address or conv.contact_address<>'whatsapp-web:'||p_peer
    or n.ownership_revision<>p_ownership_revision or n.pending_request_id is not null
    or not ((not n.human_owned and n.state in ('bot_ready','bot_active') and p_kind='reply')
      or (p_kind='takeover_notice' and n.human_owned and n.support_request->>'status'='handling'
        and p_text='A support agent is now handling this chat. The chatbot is paused while they assist you.'))
    or conv.status in ('closed','spam')
    then raise exception 'Conversation no longer eligible' using errcode='42501'; end if;
  if p_text is null or btrim(p_text)='' or length(p_text)>4096 then raise exception 'Invalid bot text'; end if;
  if p_reply_to_id is not null and not exists(select 1 from public.messages where organization_id=p_organization_id
    and organization_address=p_address and contact_address=conv.contact_address and external_id=p_reply_to_id)
    then raise exception 'Quoted message scope mismatch' using errcode='42501'; end if;
  agent:=public.ensure_chatbot_runtime_agent(p_organization_id);
  insert into public.messages(organization_id,service,organization_address,contact_address,conversation_id,agent_id,
    direction,content,status,timestamp)
    values(p_organization_id,'whatsapp-web',p_address,conv.contact_address,conv.id,agent,'outgoing',
      jsonb_build_object('version',1,'type','text','kind','text','text',p_text),jsonb_build_object('pending',clock_timestamp()),clock_timestamp())
    returning id into msg_id;
  insert into public.whatsapp_web_bot_outputs(request_id,organization_id,address,node_dispatch_id,node_conversation_id,
    message_id,revision,generation,ownership_revision,payload_hash,kind)
    values(p_request_id,p_organization_id,p_address,p_node_dispatch_id,p_node_conversation_id,msg_id,p_revision,p_generation,
      p_ownership_revision,p_payload_hash,p_kind) returning * into old_output;
  if not public.is_authorized_whatsapp_web_bot_message(msg_id) then raise exception 'Bot output not authorized' using errcode='42501'; end if;
  return old_output;
end; $$;

revoke all on function public.refresh_whatsapp_web_bot_lifecycle_trigger(),
  public.complete_whatsapp_web_bot_job(uuid,timestamptz,jsonb),public.is_authorized_whatsapp_web_bot_message(uuid),
  public.enqueue_whatsapp_web_bot_output(uuid,uuid,text,text,text,bigint,uuid,text,text,text,text,text,text) from public,anon,authenticated;
grant execute on function public.complete_whatsapp_web_bot_job(uuid,timestamptz,jsonb),
  public.is_authorized_whatsapp_web_bot_message(uuid),
  public.enqueue_whatsapp_web_bot_output(uuid,uuid,text,text,text,bigint,uuid,text,text,text,text,text,text) to service_role;
