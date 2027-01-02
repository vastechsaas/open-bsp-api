create function public.api_record_consent(p_org uuid,p_sender text,p_template uuid,p_recipient text,
  p_allowed boolean,p_evidence text,p_at timestamptz)
returns boolean language plpgsql security definer set search_path='' as $$
begin
  if p_at is null or not isfinite(p_at) or p_at>clock_timestamp() then return false; end if;
  insert into public.api_recipient_consent as c
    (organization_id,sender_address,template_id,recipient,allowed,evidence_ref,observed_at)
  select p_org,p_sender,p_template,p_recipient,p_allowed,p_evidence,p_at
    from public.message_templates where organization_id=p_org and id=p_template and organization_address=p_sender
  on conflict (organization_id,sender_address,template_id,recipient) do update
    set allowed=excluded.allowed,evidence_ref=excluded.evidence_ref,observed_at=excluded.observed_at
    where c.observed_at<excluded.observed_at or (c.observed_at=excluded.observed_at and not excluded.allowed);
  return found;
end $$;

-- Private transport keys are produced by the Edge Function, never by body variables.
create function public.api_valid_parts(p_components jsonb,p_vars jsonb)
returns boolean language plpgsql immutable set search_path='' as $$
declare
  h jsonb := (p_vars->>'_header')::jsonb;
  buttons jsonb := coalesce((p_vars->>'_buttons')::jsonb,'{}');
  c jsonb; b jsonb; k text; expected text; i int:=0;
  seen_header boolean:=false; seen_buttons boolean:=false;
begin
  if jsonb_typeof(buttons)<>'object' then return false; end if;
  for c in select value from jsonb_array_elements(p_components) loop
    case lower(c->>'type')
    when 'header' then
      if seen_header then return false; end if;
      seen_header:=true;
      expected:=lower(c->>'format');
      if expected='text' then
        if h is not null or coalesce(c->>'text','') like '%{{%' then return false; end if;
      elsif expected in ('image','video','document') then
        if h is null or h->>'type' is distinct from expected or (h ? 'id')=(h ? 'link') then return false; end if;
      else return false; end if;
    when 'buttons' then
      if seen_buttons or jsonb_typeof(c->'buttons') is distinct from 'array' then return false; end if;
      seen_buttons:=true;
      for b in select value from jsonb_array_elements(c->'buttons') loop
        k:=i::text;
        i:=i+1;
        expected:=lower(b->>'type');
        if expected='url' and right(b->>'url',5)='{{1}}' then
          if b->>'url' !~ '^https://[^/{}]+/[^{}]*\{\{1\}\}$' then return false; end if;
        elsif expected='quick_reply' then null;
        elsif expected='phone_number' or (expected='url' and b->>'url' not like '%{{%') then continue;
        else return false; end if;
        if buttons->k->>'type' is distinct from expected then return false; end if;
        buttons:=buttons-k;
      end loop;
    when 'body','footer' then null;
    else return false;
    end case;
  end loop;
  return (seen_header or h is null) and buttons='{}'::jsonb;
exception when invalid_text_representation then return false;
end $$;

create function public.api_template_snapshot(p_org uuid,p_sender text,p_template uuid,p_lang text,p_vars jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare t public.message_templates; body_text text; keys text[]; n integer;
begin
  select * into t from public.message_templates where id=p_template and organization_id=p_org
    and organization_address=p_sender and language=p_lang and status='approved' for share;
  if not found or jsonb_typeof(p_vars) is distinct from 'object' or jsonb_typeof(t.components)<>'array'
    or not public.api_valid_parts(t.components,p_vars)
    or (select count(*) from jsonb_array_elements(t.components) x where lower(x->>'type')='body')<>1 then return null; end if;
  p_vars:=p_vars-'_header'-'_buttons';
  select x->>'text' into body_text from jsonb_array_elements(t.components) x where lower(x->>'type')='body';
  if nullif(trim(body_text),'') is null or regexp_replace(body_text,'\{\{[1-9][0-9]?\}\}','','g') like '%{{%' then return null; end if;
  select array_agg(distinct m[1]) into keys from regexp_matches(body_text,'\{\{([1-9][0-9]?)\}\}','g') m;
  n:=coalesce(cardinality(keys),0);
  if (select count(*) from jsonb_object_keys(p_vars))<>n or exists(
    select from generate_series(1,n) i where not (i::text=any(keys)) or not (p_vars ? i::text)
  ) or exists(select from jsonb_each(p_vars) v where jsonb_typeof(v.value)<>'string'
    or length(trim(p_vars->>v.key)) not between 1 and 1024 or p_vars->>v.key ~ '[[:cntrl:]]') then return null; end if;
  return jsonb_build_object('name',t.name,'components',t.components,'category',t.category);
end $$;

-- Check permission before probing a URL or media ID. Never return credentials to the merchant.
create function public.api_media_preflight(p_org uuid,p_client text,p_version text,p_event text,p_sender text,
  p_template uuid,p_language text,p_recipient text,p_variables jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare token text;
begin
  if p_version is null or public.template_token_guard(p_client,repeat('0',64),null,p_version)->>'org' is distinct from p_org::text
    then return '{"error":"invalid_token"}'; end if;
  if exists(select from public.api_requests where organization_id=p_org and event_id=p_event) then
    return '{"replay":true}';
  end if;
  select a.extra->>'access_token' into token from public.api_grants g
    join public.api_clients c on c.id=g.api_client_id and c.organization_id=g.organization_id
    join public.organizations_addresses a on a.organization_id=g.organization_id and a.address=g.sender_address
    join public.api_recipient_consent s on s.organization_id=g.organization_id and s.sender_address=g.sender_address
      and s.template_id=g.template_id and s.recipient=p_recipient and s.allowed
    where g.organization_id=p_org and c.client_id=p_client and c.issuer='https://template-api.internal'
      and g.sender_address=p_sender and g.template_id=p_template and a.service='whatsapp' and a.status='connected';
  if not found then return '{"error":"forbidden"}'; end if;
  if public.api_template_snapshot(p_org,p_sender,p_template,p_language,p_variables) is null then
    return '{"error":"invalid_request"}'; end if;
  return jsonb_build_object('token',token);
end $$;

revoke execute on function public.api_valid_parts(jsonb,jsonb) from public,anon,authenticated,service_role;
revoke execute on function public.api_media_preflight(uuid,text,text,text,text,uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.api_media_preflight(uuid,text,text,text,text,uuid,text,text,jsonb) to service_role;

create function public.api_submit(p_client text,p_org uuid,p_version text,p_event text,p_sender text,
  p_template uuid,p_language text,p_recipient text,p_variables jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; snap jsonb; consent boolean; existing boolean;
begin
  perform from public.api_clients where client_id=p_client and organization_id=p_org and issuer='https://template-api.internal' for share;
  if not found or p_version is null then return '{"error":"invalid_token"}'; end if;
  perform from public.api_limits where organization_id=p_org for update;
  if public.template_token_guard(p_client,repeat('0',64),null,p_version)->>'org' is distinct from p_org::text
    then return '{"error":"invalid_token"}'; end if;
  existing:=exists(select from public.api_requests where organization_id=p_org and event_id=p_event);
  if not existing then
    select allowed into consent from public.api_recipient_consent where organization_id=p_org and sender_address=p_sender
      and template_id=p_template and recipient=p_recipient for share;
    if consent is not true then return '{"error":"forbidden"}'; end if;
    snap:=public.api_template_snapshot(p_org,p_sender,p_template,p_language,p_variables);
    if snap is null then return '{"error":"invalid_request"}'; end if;
  end if;
  result:=public.api_reserve_template('https://template-api.internal',p_client,array['templates:send'],p_event,
    p_sender,p_template,p_language,p_recipient,p_variables,consent);
  if not existing and result ? 'tracking_id' then
    update public.api_requests set template_snapshot=snap where id=(result->>'tracking_id')::uuid;
  end if;
  return result;
end $$;

-- Re-publish only unclaimed IDs. The consumer atomically fences the external side effect.
create function public.api_lease_dispatch()
returns uuid language sql security definer set search_path='' as $$
  update public.api_outbox set lease_until=now()+interval '2 minutes'
  where request_id=(select o.request_id from public.api_outbox o join public.api_requests r on r.id=o.request_id
    where o.state='pending' and r.status='queued' and r.template_snapshot is not null
      and (o.lease_until is null or o.lease_until<now())
    order by o.created_at,o.request_id limit 1 for update of o skip locked)
  returning request_id;
$$;

create function public.api_claim_dispatch(p_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.api_requests; token text;
begin
  select * into r from public.api_requests where id=p_id and status='queued' and template_snapshot is not null for update;
  if not found then return null; end if;
  perform from public.api_outbox where request_id=r.id and state='pending' and lease_until is not null for update;
  if not found then return null; end if;
  select a.extra->>'access_token' into token from public.api_grants g
    join public.api_clients c on c.id=g.api_client_id and c.organization_id=g.organization_id
    join public.api_limits l on l.organization_id=g.organization_id
    join public.organizations_addresses a on a.organization_id=g.organization_id and a.address=g.sender_address
    join public.api_recipient_consent s on s.organization_id=g.organization_id and s.sender_address=g.sender_address
      and s.template_id=g.template_id and s.recipient=r.recipient
    where g.organization_id=r.organization_id and g.api_client_id=r.api_client_id and g.template_id=r.template_id
      and g.sender_address=r.sender_address and c.status='active' and not c.admin_hold and 'templates:send'=any(c.scopes)
      and l.enabled and public.is_organization_active(l.organization_id) and s.allowed
      and a.service='whatsapp' and a.status='connected' for share of c,l,a,s,g;
  if not found or public.api_template_snapshot(r.organization_id,r.sender_address,r.template_id,r.language,r.variables)
    is distinct from r.template_snapshot then
    perform public.api_dispatch_result(r.organization_id,r.id,r.sender_address,'rejected',null);
    return null;
  end if;
  perform public.api_dispatch_result(r.organization_id,r.id,r.sender_address,'uncertain',null);
  return jsonb_build_object('org',r.organization_id,'sender',r.sender_address,'recipient',r.recipient,
    'name',r.template_snapshot->>'name','language',r.language,'variables',r.variables,'token',token);
end $$;

-- Signed callback may beat the HTTP response. Bind only an already fenced request.
create function public.api_receive_status(p_org uuid,p_sender text,p_id uuid,p_mid text,p_status text)
returns text language plpgsql security definer set search_path='' as $$
declare r public.api_requests;
begin
  if p_status is null or p_status not in ('sent','read','delivered','failed') then return 'invalid_result'; end if;
  if p_id is not null then
    select * into r from public.api_requests where organization_id=p_org and sender_address=p_sender and id=p_id for update;
    if not found then return 'not_found'; end if;
    if r.status='uncertain' then
      if public.api_dispatch_result(p_org,p_id,p_sender,'accepted',p_mid)<>'accepted' then return 'conflict'; end if;
    elsif r.provider_message_id is distinct from p_mid then return 'conflict'; end if;
  end if;
  return public.api_delivery_receipt(p_org,p_sender,p_mid,p_status);
end $$;

revoke execute on function public.api_lease_dispatch() from public,anon,authenticated;
grant execute on function public.api_lease_dispatch() to service_role;
revoke execute on function public.api_record_consent(uuid,text,uuid,text,boolean,text,timestamptz) from public,anon,authenticated,service_role;
grant execute on function public.api_record_consent(uuid,text,uuid,text,boolean,text,timestamptz) to service_role;
revoke execute on function public.api_template_snapshot(uuid,text,uuid,text,jsonb) from public,anon,authenticated,service_role;
revoke execute on function public.api_submit(text,uuid,text,text,text,uuid,text,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.api_submit(text,uuid,text,text,text,uuid,text,text,jsonb) to service_role;
revoke execute on function public.api_claim_dispatch(uuid) from public,anon,authenticated,service_role;
grant execute on function public.api_claim_dispatch(uuid) to service_role;
revoke execute on function public.api_receive_status(uuid,text,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.api_receive_status(uuid,text,uuid,text,text) to service_role;
