create function public.begin_whatsapp_web_pairing(p_organization_id uuid,p_user_id uuid,p_request_id uuid,p_phone_number text,p_method text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare r public.whatsapp_web_pairings;
begin
  if not public.is_organization_active(p_organization_id) or not exists(select 1 from public.agents where organization_id=p_organization_id and user_id=p_user_id and not ai and extra->>'role'='owner' and coalesce(extra#>>'{invitation,status}','accepted')='accepted') then raise exception 'Owner access required' using errcode='42501'; end if;
  if not public.is_integration_available(p_organization_id,'whatsapp_web') then raise exception 'Integration unavailable' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-pair:'||p_organization_id::text,0));
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-phone:'||p_phone_number,0));
  select * into r from public.whatsapp_web_pairings where id=p_request_id;
  if found then
    if r.organization_id<>p_organization_id or r.user_id<>p_user_id or r.phone_number<>p_phone_number or r.method<>p_method then raise exception 'Request ID already used' using errcode='22023'; end if;
    return to_jsonb(r)||jsonb_build_object('start',false);
  end if;
  update public.whatsapp_web_pairings set phase='expired' where expires_at<=clock_timestamp() and phase in ('new','starting','pairing','unknown');
  if exists(select 1 from public.whatsapp_web_pairings where phone_number=p_phone_number and phase in ('new','starting','pairing','unknown')) then raise exception 'A pairing for this number is already active' using errcode='23505'; end if;
  if exists(select 1 from public.whatsapp_web_accounts where phone_number=p_phone_number and organization_id<>p_organization_id) then raise exception 'Number belongs to another organization' using errcode='23505'; end if;
  if exists(select 1 from public.whatsapp_web_accounts a join public.organizations_addresses o on o.organization_id=a.organization_id and o.address=a.address where a.phone_number=p_phone_number and (o.status='connected' or a.logout_pending)) then raise exception 'Disconnect the existing session first' using errcode='23505'; end if;
  if exists(select 1 from public.whatsapp_web_pairings where organization_id=p_organization_id and phase in ('new','starting','pairing','unknown') and expires_at>clock_timestamp()) then raise exception 'Another pairing is active. Cancel it first.' using errcode='23505'; end if;
  insert into public.whatsapp_web_pairings(id,organization_id,user_id,phone_number,method,phase) values(p_request_id,p_organization_id,p_user_id,p_phone_number,p_method,'starting') returning * into r;
  return to_jsonb(r)||jsonb_build_object('start',true);
end; $$;

create function public.apply_whatsapp_web_session_event(p_pairing_id uuid,p_organization_id uuid,p_phone_number text,p_event text)
returns jsonb language plpgsql security definer set search_path to '' as $$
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
end; $$;

create function public.disconnect_whatsapp_web_account(p_organization_id uuid,p_address text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare a public.whatsapp_web_accounts;
begin
  select * into a from public.whatsapp_web_accounts where organization_id=p_organization_id and address=p_address;
  if not found then raise exception 'Account not found' using errcode='P0002'; end if;
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-phone:'||a.phone_number,0));
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-account:'||p_organization_id::text||':'||p_address,0));
  select * into a from public.whatsapp_web_accounts where organization_id=p_organization_id and address=p_address for update;
  if not found then raise exception 'Account not found' using errcode='P0002'; end if;
  if not a.logout_pending then
    update public.whatsapp_web_accounts set logout_pending=true,link_connected=false,control_revision=control_revision+1 where organization_id=p_organization_id and address=p_address;
    update public.organizations_addresses set status='disconnected' where organization_id=p_organization_id and address=p_address;
  end if;
  update public.whatsapp_web_pairings set phase='cancelled' where phone_number=a.phone_number and phase in ('new','starting','pairing','unknown');
  return jsonb_build_object('phone_number',a.phone_number,'pending',true);
end; $$;

create function public.ingest_whatsapp_web_batch(p_pairing_id uuid,p_batch jsonb)
returns integer language plpgsql security definer set search_path to '' as $$
declare a public.whatsapp_web_accounts; item jsonb; peer text; external text; incoming boolean; total integer:=0; content jsonb; stamp timestamptz; receipt jsonb;
  canonical_id uuid; latest_mapping public.chatbot_node_conversations;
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
    canonical_id:=null;
    select * into latest_mapping from public.chatbot_node_conversations n where n.organization_id=a.organization_id
      and n.organization_address=a.address and n.episode_number is not null
      and exists(select 1 from public.conversations c where c.id=n.conversation_id and c.contact_address='whatsapp-web:'||peer)
      order by n.episode_number desc limit 1;
    if found then
      -- QR history is canonical before Node intake. Never move an old message
      -- between conversations or relax the generic immutable-message trigger.
      canonical_id:=latest_mapping.conversation_id;
      if incoming and latest_mapping.state='closed' then
        select id into canonical_id from public.conversations c where c.organization_id=a.organization_id
          and c.organization_address=a.address and c.contact_address='whatsapp-web:'||peer and c.status='active'
          and not exists(select 1 from public.chatbot_node_conversations n where n.organization_id=a.organization_id and n.conversation_id=c.id)
          order by c.created_at desc,c.id desc limit 1;
        if canonical_id is null then
          insert into public.conversations(organization_id,service,organization_address,contact_address)
            values(a.organization_id,'whatsapp-web',a.address,'whatsapp-web:'||peer) returning id into canonical_id;
        end if;
      end if;
    end if;
    insert into public.messages(organization_id,service,organization_address,contact_address,external_id,direction,content,status,timestamp,conversation_id)
      values(a.organization_id,'whatsapp-web',a.address,'whatsapp-web:'||peer,external,
        case when incoming then 'incoming'::public.direction else 'outgoing'::public.direction end,content,
        case when incoming then jsonb_build_object('pending',stamp) else coalesce(item->'status',jsonb_build_object('sent',stamp))-'pending' end,stamp,canonical_id)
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
end; $$;

create function public.claim_whatsapp_web_dispatch(p_message_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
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
end; $$;

create function public.authorize_whatsapp_web_send(p_message_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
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
end; $$;

create function public.defer_whatsapp_web_dispatch(p_message_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare d public.whatsapp_web_dispatches;
begin
  select * into d from public.whatsapp_web_dispatches where message_id=p_message_id for update;
  if not found or d.phase<>'prepared' then return; end if;
  if d.preparations>=4 then
    update public.whatsapp_web_dispatches set phase='failed' where message_id=p_message_id;
    update public.messages set status=jsonb_build_object('pending',null,'failed',now(),'errors',jsonb_build_array(jsonb_build_object('code',0,'title','WhatsApp Web unavailable','error_data',jsonb_build_object('details','The linked device could not be reached. Check its connection before sending again.')))) where id=p_message_id;
  else
    update public.whatsapp_web_dispatches set phase='deferred',next_attempt_at=clock_timestamp()+case d.preparations when 1 then interval '30 seconds' when 2 then interval '2 minutes' else interval '10 minutes' end where message_id=p_message_id;
  end if;
end; $$;

create function public.recover_whatsapp_web_dispatches()
returns setof uuid language plpgsql security definer set search_path to '' as $$
declare d public.whatsapp_web_dispatches;
begin
  for d in select * from public.whatsapp_web_dispatches where phase='submitting' and lease_until<clock_timestamp() for update skip locked limit 20 loop
    update public.whatsapp_web_dispatches set phase='uncertain' where message_id=d.message_id;
    update public.messages set status=jsonb_build_object('pending',null,'failed',now(),'errors',jsonb_build_array(jsonb_build_object('code',0,'title','Needs review','error_data',jsonb_build_object('details','Delivery outcome unknown. Check the phone before sending again.')))) where id=d.message_id and status->>'sent' is null;
  end loop;
  return query select message_id from public.whatsapp_web_dispatches where (phase='prepared' and lease_until<clock_timestamp()) or (phase='deferred' and next_attempt_at<=clock_timestamp()) order by created_at,message_id limit 20;
end; $$;

revoke all on function public.begin_whatsapp_web_pairing(uuid,uuid,uuid,text,text),public.apply_whatsapp_web_session_event(uuid,uuid,text,text),public.disconnect_whatsapp_web_account(uuid,text),public.ingest_whatsapp_web_batch(uuid,jsonb),public.claim_whatsapp_web_dispatch(uuid),public.authorize_whatsapp_web_send(uuid),public.defer_whatsapp_web_dispatch(uuid),public.recover_whatsapp_web_dispatches() from public,anon,authenticated;
grant execute on function public.begin_whatsapp_web_pairing(uuid,uuid,uuid,text,text),public.apply_whatsapp_web_session_event(uuid,uuid,text,text),public.disconnect_whatsapp_web_account(uuid,text),public.ingest_whatsapp_web_batch(uuid,jsonb),public.claim_whatsapp_web_dispatch(uuid),public.authorize_whatsapp_web_send(uuid),public.defer_whatsapp_web_dispatch(uuid),public.recover_whatsapp_web_dispatches() to service_role;

create function public.cancel_whatsapp_web_pairing(p_organization_id uuid,p_user_id uuid,p_request_id uuid,p_phone_number text,p_method text)
returns void language plpgsql security definer set search_path to '' as $$
declare r public.whatsapp_web_pairings;
begin
  if not exists(select 1 from public.agents where organization_id=p_organization_id and user_id=p_user_id and not ai and extra->>'role'='owner' and coalesce(extra#>>'{invitation,status}','accepted')='accepted') then raise exception 'Owner access required' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-pair:'||p_organization_id::text,0));
  perform pg_advisory_xact_lock(hashtextextended('whatsapp-web-phone:'||p_phone_number,0));
  select * into r from public.whatsapp_web_pairings where id=p_request_id for update;
  if found then
    if r.organization_id<>p_organization_id or r.user_id<>p_user_id or r.phone_number<>p_phone_number or r.method<>p_method then raise exception 'Request ID already used' using errcode='22023'; end if;
    update public.whatsapp_web_pairings set phase='cancelled' where id=p_request_id and phase in ('new','starting','pairing','unknown');
  else
    insert into public.whatsapp_web_pairings(id,organization_id,user_id,phone_number,method,phase) values(p_request_id,p_organization_id,p_user_id,p_phone_number,p_method,'cancelled');
  end if;
end; $$;
revoke all on function public.cancel_whatsapp_web_pairing(uuid,uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.cancel_whatsapp_web_pairing(uuid,uuid,uuid,text,text) to service_role;
