-- Backend only. The gateway, not merchant input, supplies verified issuer, client
-- and token scopes. No mock bearer token or user session is accepted by this API.
create function public.api_credit_posted() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.entry_type in ('release','settle') and not exists (
    select 1 from public.api_credit_ledger
    where organization_id=new.organization_id and request_id=new.request_id and entry_type='reserve'
  ) then
    raise exception 'reservation_required';
  end if;
  update public.api_limits set
    available_credits = available_credits + case new.entry_type
      when 'reserve' then -new.amount when 'settle' then 0 else new.amount end,
    reserved_credits = reserved_credits + case new.entry_type
      when 'reserve' then new.amount when 'top_up' then 0 else -new.amount end
  where organization_id=new.organization_id;
  return new;
end;
$$;
create trigger api_credit_posted after insert on public.api_credit_ledger
for each row execute function public.api_credit_posted();

create function public.api_request_status(
  p_issuer text, p_client_id text, p_scopes text[], p_tracking_id uuid
) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select jsonb_build_object('tracking_id',r.id,'status',r.status)
    from public.api_clients c
    join public.api_limits l on l.organization_id=c.organization_id
    join public.api_requests r on r.organization_id=c.organization_id and r.api_client_id=c.id
    where c.issuer=p_issuer and c.client_id=p_client_id and c.status='active'
      and l.enabled and public.is_organization_active(c.organization_id)
      and 'messages:read'=any(c.scopes) and 'messages:read'=any(p_scopes)
      and r.id=p_tracking_id
  ), '{"error":"not_found"}'::jsonb);
$$;

create function public.api_reserve_template(
  p_issuer text, p_client_id text, p_scopes text[], p_event_id text,
  p_sender text, p_template_id uuid, p_language text, p_recipient text,
  p_variables jsonb, p_consent_verified boolean
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  client public.api_clients;
  limits public.api_limits;
  prior public.api_requests;
  tracking uuid;
  instant timestamptz;
  local_time timestamp;
  day_start timestamptz;
  month_start timestamptz;
  day_count bigint;
  month_count bigint;
begin
  select * into client from public.api_clients c
  where c.issuer=p_issuer and c.client_id=p_client_id and c.status='active'
    and 'templates:send'=any(c.scopes) and 'templates:send'=any(p_scopes)
  for share;
  if not found then return '{"error":"forbidden"}'; end if;

  -- Serialize admission per organization, not per client or globally. Re-read
  -- requests after obtaining the lock so retries see any concurrent winner.
  select * into limits from public.api_limits
    where organization_id=client.organization_id and enabled for update;
  if not found then return '{"error":"forbidden"}'; end if;
  perform 1 from public.organization_lifecycle
    where organization_id=client.organization_id and status='active' for share;
  if not found then return '{"error":"forbidden"}'; end if;

  if p_event_id is null or p_event_id !~ '^[A-Za-z0-9_.:-]{1,128}$'
    or p_recipient is null or p_recipient !~ '^[+][1-9][0-9]{6,14}$'
    or jsonb_typeof(p_variables) is distinct from 'object'
    or octet_length(p_variables::text)>16384 then
    return '{"error":"invalid_request"}';
  end if;
  if exists (select from jsonb_each(p_variables) v
    where v.key !~ '^[a-zA-Z0-9_]{1,64}$' or jsonb_typeof(v.value)<>'string') then
    return '{"error":"invalid_request"}';
  end if;
  select * into prior from public.api_requests
    where organization_id=client.organization_id and event_id=p_event_id;
  if found then
    if prior.api_client_id<>client.id then return '{"error":"not_found"}'; end if;
    if row(prior.sender_address,prior.template_id,prior.language,prior.recipient,prior.variables)
      is distinct from row(p_sender,p_template_id,p_language,p_recipient,p_variables) then
      return '{"error":"event_conflict"}';
    end if;
    return jsonb_build_object('tracking_id',prior.id,'status',prior.status);
  end if;

  perform 1 from public.api_grants g
    join public.message_templates t on t.organization_id=g.organization_id
      and t.id=g.template_id and t.organization_address=g.sender_address
    join public.organizations_addresses a on a.organization_id=g.organization_id
      and a.address=g.sender_address
    where g.organization_id=client.organization_id and g.api_client_id=client.id
      and g.sender_address=p_sender and g.template_id=p_template_id
      and t.status='approved' and t.language=p_language
      and a.service='whatsapp' and a.status='connected'
    for share of g,t,a;
  if not found or p_consent_verified is not true then return '{"error":"forbidden"}'; end if;

  instant := clock_timestamp();
  local_time := instant at time zone limits.accounting_timezone;
  day_start := date_trunc('day',local_time) at time zone limits.accounting_timezone;
  month_start := date_trunc('month',local_time) at time zone limits.accounting_timezone;
  select count(*) filter(where created_at>=day_start),count(*) into day_count,month_count
    from public.api_requests where organization_id=client.organization_id and created_at>=month_start;
  if day_count>=limits.daily_cap or month_count>=limits.monthly_cap then
    return '{"error":"limit_exceeded"}';
  end if;
  if limits.available_credits<1 then return '{"error":"insufficient_credits"}'; end if;

  insert into public.api_requests(organization_id,api_client_id,event_id,sender_address,
    template_id,language,recipient,variables,created_at)
  values(client.organization_id,client.id,p_event_id,p_sender,p_template_id,p_language,
    p_recipient,p_variables,instant) returning id into tracking;
  insert into public.api_credit_ledger(organization_id,request_id,entry_type,amount)
    values(client.organization_id,tracking,'reserve',1);
  insert into public.api_outbox(organization_id,request_id) values(client.organization_id,tracking);
  return jsonb_build_object('tracking_id',tracking,'status','queued');
end;
$$;

revoke execute on function public.api_credit_posted() from public,anon,authenticated,service_role;
revoke execute on function public.api_request_status(text,text,text[],uuid) from public,anon,authenticated;
revoke execute on function public.api_reserve_template(text,text,text[],text,text,uuid,text,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.api_request_status(text,text,text[],uuid) to service_role;
grant execute on function public.api_reserve_template(text,text,text[],text,text,uuid,text,text,jsonb,boolean) to service_role;

-- Trusted worker only: bind the provider ID once. A timeout is not a rejection.
create function public.api_dispatch_result(
  p_org uuid, p_request uuid, p_sender text, p_result text, p_provider_id text
) returns text language plpgsql security definer set search_path = '' as $$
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
$$;

-- Verified receipts only. Neither merchant requests nor broker ACKs are receipts.
create function public.api_delivery_receipt(
  p_org uuid, p_sender text, p_provider_id text, p_status text
) returns text language plpgsql security definer set search_path = '' as $$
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
$$;

revoke execute on function public.api_dispatch_result(uuid,uuid,text,text,text) from public,anon,authenticated;
revoke execute on function public.api_delivery_receipt(uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.api_dispatch_result(uuid,uuid,text,text,text) to service_role;
grant execute on function public.api_delivery_receipt(uuid,text,text,text) to service_role;
