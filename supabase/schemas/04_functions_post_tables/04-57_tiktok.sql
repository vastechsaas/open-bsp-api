-- All connector writes are backend-only. User/role checks occur in management;
-- these RPCs prevent partial credential publication and duplicate submissions.
create function public.complete_tiktok_connection(p_request_id uuid, p_user_id uuid, p_open_id text, p_profile jsonb, p_credentials jsonb)
returns text language plpgsql security definer set search_path to '' as $$
declare r public.tiktok_oauth_requests; a text;
begin
  select * into r from public.tiktok_oauth_requests where id=p_request_id and user_id=p_user_id for update;
  if not found or r.consumed_at is null or r.expires_at<clock_timestamp() then raise exception 'Authorization expired'; end if;
  if r.result_address is not null then return r.result_address; end if;
  if not public.is_organization_active(r.organization_id) then raise exception 'Organization inactive'; end if;
  if not exists(select 1 from public.agents where organization_id=r.organization_id and user_id=p_user_id and not ai
    and extra->>'role'='owner' and coalesce(extra#>>'{invitation,status}','accepted')='accepted') then raise exception 'Owner access revoked'; end if;
  -- An account cannot silently move between tenants, even after disconnect.
  if exists(select 1 from public.tiktok_credentials where open_id=p_open_id and organization_id<>r.organization_id) then
    raise exception 'TikTok account already belongs to another organization';
  end if;
  a:='tiktok:'||p_open_id;
  insert into public.organizations_addresses(organization_id,service,address,status,extra)
    values(r.organization_id,'tiktok',a,'connected',p_profile || jsonb_build_object('open_id',p_open_id,'needs_reauth',null))
    on conflict (organization_id,address) do update set status='connected',extra=excluded.extra;
  insert into public.tiktok_credentials(organization_id,address,open_id,access_token,refresh_token,expires_at,refresh_expires_at)
    values(r.organization_id,a,p_open_id,p_credentials->>'access_token',p_credentials->>'refresh_token',
      (p_credentials->>'expires_at')::timestamptz,(p_credentials->>'refresh_expires_at')::timestamptz)
    on conflict (organization_id,address) do update set access_token=excluded.access_token,refresh_token=excluded.refresh_token,
      expires_at=excluded.expires_at,refresh_expires_at=excluded.refresh_expires_at,revision=public.tiktok_credentials.revision+1;
  update public.tiktok_oauth_requests set result_address=a where id=r.id;
  return a;
end;
$$;

create function public.ingest_tiktok_message(p_open_id text,p_peer text,p_provider_conversation text,p_external_id text,p_content jsonb,p_timestamp timestamptz,p_outgoing boolean default false)
returns uuid language plpgsql security definer set search_path to '' as $$
declare a public.organizations_addresses; m uuid; peer text:='tiktok:'||p_peer;
begin
  select account.* into a from public.tiktok_credentials credential join public.organizations_addresses account
    on account.organization_id=credential.organization_id and account.address=credential.address
    where credential.open_id=p_open_id and account.status='connected' and account.service='tiktok';
  if not found or not public.is_organization_active(a.organization_id) then return null; end if;
  if coalesce(p_peer,'')='' or coalesce(p_external_id,'')='' or p_timestamp>clock_timestamp()+interval '5 minutes' then raise exception 'Invalid TikTok event'; end if;
  perform pg_advisory_xact_lock(hashtextextended('tiktok:'||a.organization_id::text||':'||a.address||':'||peer,0));
  select id into m from public.messages where external_id='tiktok:'||p_open_id||':'||p_external_id;
  if m is not null then return m; end if;
  insert into public.contacts_addresses(organization_id,service,address,extra) values(a.organization_id,'tiktok',peer,jsonb_build_object('name',p_peer)) on conflict do nothing;
  if coalesce(p_provider_conversation,'')<>'' then
    insert into public.tiktok_threads(organization_id,address,contact_address,provider_conversation_id,last_incoming_at)
      values(a.organization_id,a.address,peer,p_provider_conversation,case when not p_outgoing then p_timestamp end)
      on conflict (organization_id,address,contact_address) do update set provider_conversation_id=excluded.provider_conversation_id,
        last_incoming_at=greatest(public.tiktok_threads.last_incoming_at,excluded.last_incoming_at);
  end if;
  insert into public.messages(organization_id,service,organization_address,contact_address,external_id,direction,content,status,timestamp)
    values(a.organization_id,'tiktok',a.address,peer,'tiktok:'||p_open_id||':'||p_external_id,
      case when p_outgoing then 'outgoing'::public.direction else 'incoming'::public.direction end,p_content,
      case when p_outgoing then jsonb_build_object('sent',p_timestamp) else jsonb_build_object('pending',p_timestamp) end,p_timestamp) returning id into m;
  return m;
end;
$$;

create function public.claim_tiktok_dispatch(p_message_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare m public.messages; a public.organizations_addresses; credential public.tiktok_credentials; t public.tiktok_threads; target public.messages;
begin
  select * into m from public.messages where id=p_message_id for update;
  if not found or m.service<>'tiktok' or m.direction<>'outgoing' or m.status->>'pending' is null then return null; end if;
  if exists(select 1 from public.tiktok_dispatch_attempts where message_id=m.id) then return null; end if;
  if not public.is_organization_active(m.organization_id) then raise exception 'Organization inactive'; end if;
  select * into a from public.organizations_addresses where organization_id=m.organization_id and address=m.organization_address and service='tiktok' and status='connected';
  if not found then raise exception 'TikTok account disconnected'; end if;
  if exists(select 1 from public.contacts_addresses where organization_id=m.organization_id and address=m.contact_address and status='blocked') then raise exception 'Contact blocked'; end if;
  select * into credential from public.tiktok_credentials where organization_id=m.organization_id and address=m.organization_address;
  if not found or credential.expires_at<=clock_timestamp() then raise exception 'TikTok reconnection required'; end if;
  select * into t from public.tiktok_threads where organization_id=m.organization_id and address=m.organization_address and contact_address=m.contact_address;
  select * into target from public.messages where external_id=m.content->>'re_message_id' and organization_id=m.organization_id and conversation_id=m.conversation_id;
  insert into public.tiktok_dispatch_attempts(message_id,organization_id,conversation_id,phase) values(m.id,m.organization_id,m.conversation_id,'prepared');
  return jsonb_build_object('open_id',credential.open_id,'access_token',credential.access_token,
    'provider_conversation_id',t.provider_conversation_id,'comment',target.content->'tiktok_comment');
end;
$$;

create function public.authorize_tiktok_send(p_message_id uuid,p_comment boolean default false)
returns boolean language plpgsql security definer set search_path to '' as $$
declare m public.messages; t public.tiktok_threads;
begin
  select * into m from public.messages where id=p_message_id;
  perform pg_advisory_xact_lock(hashtextextended('tiktok-send:'||m.conversation_id::text,0));
  if not exists(select 1 from public.tiktok_dispatch_attempts where message_id=m.id and phase='prepared') then return false; end if;
  if not public.is_organization_active(m.organization_id) or not exists(select 1 from public.organizations_addresses where organization_id=m.organization_id and address=m.organization_address and status='connected') then return false; end if;
  if not p_comment then
    select * into t from public.tiktok_threads where organization_id=m.organization_id and address=m.organization_address and contact_address=m.contact_address;
    if t.last_incoming_at is null or t.last_incoming_at<=clock_timestamp()-interval '48 hours' then raise exception 'TikTok reply window closed'; end if;
    if (select count(*) from public.tiktok_dispatch_attempts where conversation_id=m.conversation_id and started_at>=t.last_incoming_at)>=10 then raise exception 'TikTok reply allowance exhausted'; end if;
  end if;
  update public.tiktok_dispatch_attempts set phase='sending',started_at=clock_timestamp() where message_id=m.id and phase='prepared';
  return found;
end;
$$;
revoke all on function public.complete_tiktok_connection(uuid,uuid,text,jsonb,jsonb),public.ingest_tiktok_message(text,text,text,text,jsonb,timestamptz,boolean),public.claim_tiktok_dispatch(uuid),public.authorize_tiktok_send(uuid,boolean) from public,anon,authenticated;
grant execute on function public.complete_tiktok_connection(uuid,uuid,text,jsonb,jsonb),public.ingest_tiktok_message(text,text,text,text,jsonb,timestamptz,boolean),public.claim_tiktok_dispatch(uuid),public.authorize_tiktok_send(uuid,boolean) to service_role;
