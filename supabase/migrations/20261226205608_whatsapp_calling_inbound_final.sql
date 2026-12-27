-- Generated with npm run db:diff; consolidated before first application.
-- Removed known unrelated grant-revoke noise. Explicit new-object ACLs,
-- cron scheduling and publication metadata are retained from schema sources.
create table "public"."whatsapp_call_actions" (
    "id" uuid not null,
    "call_id" uuid not null,
    "user_id" uuid,
    "session_hash" text,
    "action" text not null,
    "payload_hash" text not null,
    "state" text not null default 'reserved'::text,
    "reserved_at" timestamp with time zone not null default now(),
    "finished_at" timestamp with time zone,
    "error_category" text
      );


alter table "public"."whatsapp_call_actions" enable row level security;


  create table "public"."whatsapp_call_events" (
    "call_id" uuid not null,
    "identity" text not null,
    "event_type" text not null,
    "provider_at" timestamp with time zone not null,
    "received_at" timestamp with time zone not null default now()
      );


alter table "public"."whatsapp_call_events" enable row level security;


  create table "public"."whatsapp_call_sessions" (
    "call_id" uuid not null,
    "offer" text,
    "answer" text,
    "user_id" uuid,
    "session_hash" text,
    "lease_until" timestamp with time zone,
    "pending_action_id" uuid,
    "expires_at" timestamp with time zone not null,
    "cleanup_attempts" integer not null default 0,
    "next_cleanup_at" timestamp with time zone not null default now()
      );


alter table "public"."whatsapp_call_sessions" enable row level security;


  create table "public"."whatsapp_call_settings" (
    "organization_id" uuid not null,
    "organization_address" text not null,
    "enabled" boolean not null default false,
    "capability_confirmed" boolean not null default false,
    "updated_at" timestamp with time zone not null default now()
      );


alter table "public"."whatsapp_call_settings" enable row level security;


  create table "public"."whatsapp_calls" (
    "id" uuid not null default gen_random_uuid(),
    "organization_id" uuid not null,
    "organization_address" text not null,
    "provider_call_id" text not null,
    "contact_address" text not null,
    "conversation_id" uuid,
    "answering_agent_id" uuid,
    "state" text not null,
    "outcome" text,
    "revision" bigint not null default 0,
    "created_at" timestamp with time zone not null default now(),
    "ring_expires_at" timestamp with time zone not null,
    "accepted_at" timestamp with time zone,
    "ended_at" timestamp with time zone
      );


alter table "public"."whatsapp_calls" enable row level security;

CREATE INDEX whatsapp_call_actions_call_idx ON public.whatsapp_call_actions USING btree (call_id, reserved_at);

CREATE UNIQUE INDEX whatsapp_call_actions_pkey ON public.whatsapp_call_actions USING btree (id);

CREATE UNIQUE INDEX whatsapp_call_events_pkey ON public.whatsapp_call_events USING btree (call_id, identity);

CREATE UNIQUE INDEX whatsapp_call_sessions_pkey ON public.whatsapp_call_sessions USING btree (call_id);

CREATE UNIQUE INDEX whatsapp_call_settings_pkey ON public.whatsapp_call_settings USING btree (organization_id, organization_address);

CREATE INDEX whatsapp_calls_conversation_idx ON public.whatsapp_calls USING btree (organization_id, conversation_id, created_at DESC, id DESC);

CREATE INDEX whatsapp_calls_history_idx ON public.whatsapp_calls USING btree (organization_id, created_at DESC, id DESC);

CREATE UNIQUE INDEX whatsapp_calls_organization_id_organization_address_provide_key ON public.whatsapp_calls USING btree (organization_id, organization_address, provider_call_id);

CREATE INDEX whatsapp_calls_pending_idx ON public.whatsapp_calls USING btree (ring_expires_at) WHERE (state <> 'ended'::text);

CREATE UNIQUE INDEX whatsapp_calls_pkey ON public.whatsapp_calls USING btree (id);

alter table "public"."whatsapp_call_actions" add constraint "whatsapp_call_actions_pkey" PRIMARY KEY using index "whatsapp_call_actions_pkey";

alter table "public"."whatsapp_call_events" add constraint "whatsapp_call_events_pkey" PRIMARY KEY using index "whatsapp_call_events_pkey";

alter table "public"."whatsapp_call_sessions" add constraint "whatsapp_call_sessions_pkey" PRIMARY KEY using index "whatsapp_call_sessions_pkey";

alter table "public"."whatsapp_call_settings" add constraint "whatsapp_call_settings_pkey" PRIMARY KEY using index "whatsapp_call_settings_pkey";

alter table "public"."whatsapp_calls" add constraint "whatsapp_calls_pkey" PRIMARY KEY using index "whatsapp_calls_pkey";

alter table "public"."whatsapp_call_actions" add constraint "whatsapp_call_actions_action_check" CHECK ((action = ANY (ARRAY['pre_accept'::text, 'accept'::text, 'reject'::text, 'terminate'::text]))) not valid;

alter table "public"."whatsapp_call_actions" validate constraint "whatsapp_call_actions_action_check";

alter table "public"."whatsapp_call_actions" add constraint "whatsapp_call_actions_call_id_fkey" FOREIGN KEY (call_id) REFERENCES public.whatsapp_calls(id) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_call_actions" validate constraint "whatsapp_call_actions_call_id_fkey";

alter table "public"."whatsapp_call_actions" add constraint "whatsapp_call_actions_error_category_check" CHECK ((error_category = ANY (ARRAY['credentials'::text, 'provider'::text, 'timeout'::text, 'network'::text]))) not valid;

alter table "public"."whatsapp_call_actions" validate constraint "whatsapp_call_actions_error_category_check";

alter table "public"."whatsapp_call_actions" add constraint "whatsapp_call_actions_state_check" CHECK ((state = ANY (ARRAY['reserved'::text, 'succeeded'::text, 'failed'::text, 'uncertain'::text]))) not valid;

alter table "public"."whatsapp_call_actions" validate constraint "whatsapp_call_actions_state_check";

alter table "public"."whatsapp_call_events" add constraint "whatsapp_call_events_call_id_fkey" FOREIGN KEY (call_id) REFERENCES public.whatsapp_calls(id) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_call_events" validate constraint "whatsapp_call_events_call_id_fkey";

alter table "public"."whatsapp_call_events" add constraint "whatsapp_call_events_event_type_check" CHECK ((event_type = ANY (ARRAY['connect'::text, 'terminate'::text]))) not valid;

alter table "public"."whatsapp_call_events" validate constraint "whatsapp_call_events_event_type_check";

alter table "public"."whatsapp_call_sessions" add constraint "whatsapp_call_sessions_answer_check" CHECK ((octet_length(answer) <= 131072)) not valid;

alter table "public"."whatsapp_call_sessions" validate constraint "whatsapp_call_sessions_answer_check";

alter table "public"."whatsapp_call_sessions" add constraint "whatsapp_call_sessions_call_id_fkey" FOREIGN KEY (call_id) REFERENCES public.whatsapp_calls(id) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_call_sessions" validate constraint "whatsapp_call_sessions_call_id_fkey";

alter table "public"."whatsapp_call_sessions" add constraint "whatsapp_call_sessions_offer_check" CHECK ((octet_length(offer) <= 131072)) not valid;

alter table "public"."whatsapp_call_sessions" validate constraint "whatsapp_call_sessions_offer_check";

alter table "public"."whatsapp_call_sessions" add constraint "whatsapp_call_sessions_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL not valid;

alter table "public"."whatsapp_call_sessions" validate constraint "whatsapp_call_sessions_user_id_fkey";

alter table "public"."whatsapp_call_settings" add constraint "whatsapp_call_settings_organization_id_organization_addres_fkey" FOREIGN KEY (organization_id, organization_address) REFERENCES public.organizations_addresses(organization_id, address) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_call_settings" validate constraint "whatsapp_call_settings_organization_id_organization_addres_fkey";

alter table "public"."whatsapp_calls" add constraint "whatsapp_calls_contact_address_check" CHECK (((length(contact_address) >= 1) AND (length(contact_address) <= 256))) not valid;

alter table "public"."whatsapp_calls" validate constraint "whatsapp_calls_contact_address_check";

alter table "public"."whatsapp_calls" add constraint "whatsapp_calls_organization_id_answering_agent_id_fkey" FOREIGN KEY (organization_id, answering_agent_id) REFERENCES public.agents(organization_id, id) ON DELETE SET NULL (answering_agent_id) not valid;

alter table "public"."whatsapp_calls" validate constraint "whatsapp_calls_organization_id_answering_agent_id_fkey";

alter table "public"."whatsapp_calls" add constraint "whatsapp_calls_organization_id_conversation_id_fkey" FOREIGN KEY (organization_id, conversation_id) REFERENCES public.conversations(organization_id, id) ON DELETE SET NULL (conversation_id) not valid;

alter table "public"."whatsapp_calls" validate constraint "whatsapp_calls_organization_id_conversation_id_fkey";

alter table "public"."whatsapp_calls" add constraint "whatsapp_calls_organization_id_organization_address_fkey" FOREIGN KEY (organization_id, organization_address) REFERENCES public.organizations_addresses(organization_id, address) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_calls" validate constraint "whatsapp_calls_organization_id_organization_address_fkey";

alter table "public"."whatsapp_calls" add constraint "whatsapp_calls_organization_id_organization_address_provide_key" UNIQUE using index "whatsapp_calls_organization_id_organization_address_provide_key";

alter table "public"."whatsapp_calls" add constraint "whatsapp_calls_outcome_check" CHECK ((outcome = ANY (ARRAY['completed'::text, 'failed'::text, 'rejected'::text, 'unknown'::text]))) not valid;

alter table "public"."whatsapp_calls" validate constraint "whatsapp_calls_outcome_check";

alter table "public"."whatsapp_calls" add constraint "whatsapp_calls_provider_call_id_check" CHECK (((length(provider_call_id) >= 1) AND (length(provider_call_id) <= 256))) not valid;

alter table "public"."whatsapp_calls" validate constraint "whatsapp_calls_provider_call_id_check";

alter table "public"."whatsapp_calls" add constraint "whatsapp_calls_state_check" CHECK ((state = ANY (ARRAY['ringing'::text, 'claimed'::text, 'negotiating'::text, 'active'::text, 'ending'::text, 'uncertain'::text, 'ended'::text]))) not valid;

alter table "public"."whatsapp_calls" validate constraint "whatsapp_calls_state_check";

set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.can_read_whatsapp_call(p_organization_id uuid, p_conversation_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select auth.uid() is not null and public.get_current_human_agent_id(p_organization_id) is not null
    and (public.get_request_organization_role(p_organization_id) in ('owner','admin','supervisor','member')
      or (p_conversation_id is not null and public.agent_can_read_conversation(p_organization_id,p_conversation_id)));
$function$
;

CREATE OR REPLACE FUNCTION public.claim_whatsapp_call(p_call_id uuid, p_session uuid, p_expected_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.whatsapp_calls; s public.whatsapp_call_sessions; actor uuid; session_key text;
begin
  if p_session is null then raise exception 'Session required' using errcode='22023'; end if;
  select * into c from public.whatsapp_calls where id=p_call_id for update;
  if not found or not public.can_read_whatsapp_call(c.organization_id,c.conversation_id) then
    raise exception 'Call unavailable' using errcode='42501'; end if;
  actor:=public.get_current_human_agent_id(c.organization_id);
  if not exists(select 1 from public.whatsapp_call_settings where organization_id=c.organization_id
    and organization_address=c.organization_address and enabled and capability_confirmed)
    or not exists(select 1 from public.organizations_addresses where organization_id=c.organization_id
    and address=c.organization_address and service='whatsapp' and status='connected') then
    raise exception 'Calling unavailable' using errcode='42501'; end if;
  select * into s from public.whatsapp_call_sessions where call_id=c.id for update;
  session_key:=encode(extensions.digest(convert_to(p_session::text,'UTF8'),'sha256'),'hex');
  if s.call_id is null or c.state not in ('ringing','claimed') or c.ring_expires_at<=clock_timestamp()
    or s.pending_action_id is not null then raise exception 'Call no longer answerable' using errcode='40001'; end if;
  if c.state='claimed' and s.user_id=auth.uid() and s.session_hash=session_key then
    return jsonb_build_object('call',to_jsonb(c),'offer',s.offer); end if;
  if c.revision<>p_expected_revision or (s.lease_until>clock_timestamp() and s.session_hash is distinct from session_key) then
    raise exception 'Another session has this call' using errcode='40001'; end if;
  update public.whatsapp_call_sessions set user_id=auth.uid(),session_hash=session_key,
    lease_until=least(c.ring_expires_at,clock_timestamp()+interval '45 seconds') where call_id=c.id;
  update public.whatsapp_calls set state='claimed',answering_agent_id=actor,revision=revision+1 where id=c.id returning * into c;
  return jsonb_build_object('call',to_jsonb(c),'offer',s.offer);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.claim_whatsapp_call_cleanup()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.whatsapp_calls; s public.whatsapp_call_sessions; request_id uuid;
begin
  select c0.* into c from public.whatsapp_calls c0 join public.whatsapp_call_sessions s0 on s0.call_id=c0.id
    where c0.state<>'ended' and s0.next_cleanup_at<=clock_timestamp()
    and (s0.pending_action_id is null or exists(select 1 from public.whatsapp_call_actions a
      where a.id=s0.pending_action_id and a.reserved_at<clock_timestamp()-interval '20 seconds'))
    and (c0.state='uncertain' or s0.lease_until<clock_timestamp() or s0.expires_at<clock_timestamp()
      or (c0.state<>'active' and c0.ring_expires_at<clock_timestamp())
      or not public.is_organization_active(c0.organization_id)
      or not exists(select 1 from public.whatsapp_call_settings cs where cs.organization_id=c0.organization_id
        and cs.organization_address=c0.organization_address and cs.enabled and cs.capability_confirmed)
      or (s0.user_id is not null and not exists(select 1 from public.agents agent where agent.organization_id=c0.organization_id
        and agent.user_id=s0.user_id and not agent.ai and agent.extra->>'role' in ('owner','admin','supervisor','member','agent')
        and (agent.extra->'invitation' is null or agent.extra->'invitation'->>'status'='accepted'))))
    order by c0.ring_expires_at limit 1 for update of c0 skip locked;
  if not found then return null; end if;
  select * into s from public.whatsapp_call_sessions where call_id=c.id for update;
  update public.whatsapp_call_actions set state='uncertain',finished_at=clock_timestamp(),error_category='timeout'
    where id=s.pending_action_id and state='reserved';
  if s.cleanup_attempts>=3 then
    update public.whatsapp_calls set state='ended',outcome='unknown',ended_at=clock_timestamp(),revision=revision+1 where id=c.id;
    delete from public.whatsapp_call_sessions where call_id=c.id;
    return jsonb_build_object('execute',false);
  end if;
  request_id:=gen_random_uuid();
  insert into public.whatsapp_call_actions(id,call_id,action,payload_hash) values(request_id,c.id,'terminate','cleanup');
  update public.whatsapp_call_sessions set pending_action_id=request_id,cleanup_attempts=cleanup_attempts+1,
    next_cleanup_at=clock_timestamp()+interval '20 seconds',offer=null,answer=null where call_id=c.id;
  update public.whatsapp_calls set state='ending',revision=revision+1 where id=c.id;
  return jsonb_build_object('execute',true,'call',to_jsonb(c),'request_id',request_id);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.configure_whatsapp_calling(p_organization_id uuid, p_address text, p_enabled boolean, p_capability_confirmed boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not exists(select 1 from public.organizations_addresses a where a.organization_id=p_organization_id
    and a.address=p_address and a.service='whatsapp' and a.status='connected') then
    raise exception 'Connected Cloud API number required' using errcode='22023'; end if;
  if p_enabled is null or p_capability_confirmed is null or (p_enabled and not p_capability_confirmed) then
    raise exception 'Calling capability must be verified before enablement' using errcode='22023'; end if;
  insert into public.whatsapp_call_settings(organization_id,organization_address,enabled,capability_confirmed)
    values(p_organization_id,p_address,p_enabled,p_capability_confirmed)
    on conflict(organization_id,organization_address) do update set enabled=excluded.enabled,
      capability_confirmed=excluded.capability_confirmed,updated_at=clock_timestamp();
end;
$function$
;

CREATE OR REPLACE FUNCTION public.finish_whatsapp_call_action(p_request_id uuid, p_result text, p_error_category text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.whatsapp_call_actions; c public.whatsapp_calls;
begin
  if p_result is null or p_result not in ('succeeded','failed','uncertain') then raise exception 'Invalid result' using errcode='22023'; end if;
  select * into a from public.whatsapp_call_actions where id=p_request_id;
  if not found then return null; end if;
  select * into c from public.whatsapp_calls where id=a.call_id for update;
  select * into a from public.whatsapp_call_actions where id=p_request_id for update;
  if a.state<>'reserved' then return to_jsonb(c); end if;
  update public.whatsapp_call_actions set state=p_result,finished_at=clock_timestamp(),error_category=p_error_category where id=a.id;
  if c.state='ended' then return to_jsonb(c); end if;
  update public.whatsapp_calls set state=case when p_result<>'succeeded' then 'uncertain'
      when a.action='pre_accept' then 'negotiating' when a.action='accept' then 'active' else 'ended' end,
    accepted_at=case when a.action='accept' and p_result='succeeded' then clock_timestamp() else accepted_at end,
    ended_at=case when a.action in ('reject','terminate') and p_result='succeeded' then clock_timestamp() else ended_at end,
    outcome=case when a.action='reject' and p_result='succeeded' then 'rejected'
      when a.action='terminate' and p_result='succeeded' then 'unknown' else outcome end,
    revision=revision+1 where id=c.id returning * into c;
  update public.whatsapp_call_sessions set pending_action_id=null,
    offer=case when c.state='active' then null else offer end,
    answer=case when c.state='active' then null else answer end,
    lease_until=case when c.state='active' then clock_timestamp()+interval '45 seconds' else lease_until end,
    expires_at=case when c.state='active' then clock_timestamp()+interval '60 seconds' else expires_at end
    where call_id=c.id;
  if c.state='ended' then delete from public.whatsapp_call_sessions where call_id=c.id; end if;
  return to_jsonb(c);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.heartbeat_whatsapp_call(p_call_id uuid, p_session uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.whatsapp_calls;
begin
  select * into c from public.whatsapp_calls where id=p_call_id for update;
  if not found or c.state not in ('claimed','negotiating','active')
    or not public.can_read_whatsapp_call(c.organization_id,c.conversation_id)
    or not exists(select 1 from public.whatsapp_call_settings where organization_id=c.organization_id
      and organization_address=c.organization_address and enabled and capability_confirmed)
    or not exists(select 1 from public.organizations_addresses where organization_id=c.organization_id
      and address=c.organization_address and service='whatsapp' and status='connected') then return false; end if;
  update public.whatsapp_call_sessions set lease_until=clock_timestamp()+interval '45 seconds',
    expires_at=clock_timestamp()+interval '60 seconds'
    where call_id=c.id and user_id=auth.uid() and lease_until>clock_timestamp()
    and session_hash=encode(extensions.digest(convert_to(p_session::text,'UTF8'),'sha256'),'hex');
  return found;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.ingest_whatsapp_call(p_phone text, p_waba text, p_event jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  org uuid; target public.whatsapp_calls; contact text; conv uuid; event_at timestamptz;
  inserted_count integer; identity_value text; finished boolean; final_outcome text;
begin
  if p_event->>'event' not in ('connect','terminate') or p_event->>'id' is null
    or p_event->>'contact' is null or p_event->>'timestamp' is null then
    raise exception 'Invalid call event' using errcode='22023'; end if;
  select case when count(*)=1 then (array_agg(a.organization_id))[1] end into org
    from public.organizations_addresses a where a.service='whatsapp' and a.address=p_phone
    and a.extra->>'waba_id'=p_waba and a.status='connected'
    and public.is_organization_active(a.organization_id);
  if org is null then return null; end if;
  -- Keep termination convergence for calls already recorded even after disable.
  if p_event->>'event'='connect' and not exists(select 1 from public.whatsapp_call_settings s
    where s.organization_id=org and s.organization_address=p_phone and s.enabled and s.capability_confirmed) then return null; end if;
  contact:=p_event->>'contact'; event_at:=(p_event->>'timestamp')::timestamptz;
  finished:=p_event->>'event'='terminate' or event_at < clock_timestamp()-interval '45 seconds';
  final_outcome:=case when p_event->>'status'='COMPLETED' then 'completed'
    when p_event->>'status'='FAILED' then 'failed' else 'unknown' end;
  select c.id into conv from public.conversations c where c.organization_id=org
    and c.organization_address=p_phone and c.contact_address=contact and c.service='whatsapp'
    and c.created_at<=event_at order by c.created_at desc,c.id desc limit 1;
  insert into public.whatsapp_calls(organization_id,organization_address,provider_call_id,contact_address,
    conversation_id,state,outcome,ring_expires_at,ended_at)
    values(org,p_phone,p_event->>'id',contact,conv,case when finished then 'ended' else 'ringing' end,
      case when finished then final_outcome end,event_at+interval '45 seconds',case when finished then event_at end)
    on conflict(organization_id,organization_address,provider_call_id) do nothing;
  select * into target from public.whatsapp_calls where organization_id=org
    and organization_address=p_phone and provider_call_id=p_event->>'id' for update;
  if target.contact_address<>contact then raise exception 'Call identity mismatch' using errcode='22023'; end if;
  identity_value:=encode(extensions.digest(convert_to((p_event-'sdp')::text,'UTF8'),'sha256'),'hex');
  insert into public.whatsapp_call_events(call_id,identity,event_type,provider_at)
    values(target.id,identity_value,p_event->>'event',event_at) on conflict do nothing;
  get diagnostics inserted_count=row_count;
  if inserted_count=0 then return target.id; end if;
  if p_event->>'event'='terminate' then
    update public.whatsapp_calls set state='ended',ended_at=coalesce(ended_at,event_at),
      outcome=case when final_outcome<>'unknown' then final_outcome else coalesce(outcome,'unknown') end,
      revision=revision+1 where id=target.id;
    delete from public.whatsapp_call_sessions where call_id=target.id;
  elsif target.state='ringing' and target.ring_expires_at>clock_timestamp() and p_event->>'sdp' is not null then
    insert into public.whatsapp_call_sessions(call_id,offer,expires_at)
      values(target.id,p_event->>'sdp',target.ring_expires_at+interval '60 seconds') on conflict do nothing;
  end if;
  return target.id;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.list_whatsapp_calls_page(p_organization_id uuid, p_page integer DEFAULT 1, p_page_size integer DEFAULT 25, p_search text DEFAULT NULL::text, p_conversation_id uuid DEFAULT NULL::uuid, p_current_only boolean DEFAULT false)
 RETURNS TABLE(call jsonb, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null or public.get_current_human_agent_id(p_organization_id) is null then
    raise exception 'Organization access required' using errcode='42501'; end if;
  if p_page is null or p_page<1 or p_page>10000 or p_page_size is null or p_page_size<1 then
    raise exception 'Invalid page' using errcode='22023'; end if;
  return query select to_jsonb(c),count(*) over() from public.whatsapp_calls c
    where c.organization_id=p_organization_id and public.can_read_whatsapp_call(c.organization_id,c.conversation_id)
    and (p_conversation_id is null or c.conversation_id=p_conversation_id)
    and (not p_current_only or c.state<>'ended')
    and (nullif(p_search,'') is null or c.contact_address ilike '%'||left(p_search,128)||'%')
    order by c.created_at desc,c.id desc limit least(p_page_size,50) offset (p_page-1)*least(p_page_size,50);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.reserve_whatsapp_call_action(p_call_id uuid, p_session uuid, p_request_id uuid, p_action text, p_sdp text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.whatsapp_calls; s public.whatsapp_call_sessions; previous public.whatsapp_call_actions;
  session_key text; payload_key text;
begin
  if p_action is null or p_action not in ('pre_accept','accept','reject','terminate') or p_session is null or p_request_id is null then
    raise exception 'Invalid call action' using errcode='22023'; end if;
  select * into c from public.whatsapp_calls where id=p_call_id for update;
  if not found or not public.can_read_whatsapp_call(c.organization_id,c.conversation_id) then
    raise exception 'Call unavailable' using errcode='42501'; end if;
  select * into s from public.whatsapp_call_sessions where call_id=c.id for update;
  session_key:=encode(extensions.digest(convert_to(p_session::text,'UTF8'),'sha256'),'hex');
  if s.user_id is distinct from auth.uid() or s.session_hash is distinct from session_key then
    raise exception 'Call belongs to another session' using errcode='42501'; end if;
  payload_key:=encode(extensions.digest(convert_to(coalesce(p_sdp,''),'UTF8'),'sha256'),'hex');
  select * into previous from public.whatsapp_call_actions where id=p_request_id;
  if found then
    if previous.call_id<>c.id or previous.user_id is distinct from auth.uid() or previous.session_hash<>session_key
      or previous.action<>p_action or previous.payload_hash<>payload_key then raise exception 'Request identity mismatch' using errcode='22023'; end if;
    return jsonb_build_object('execute',false,'state',previous.state,'call',to_jsonb(c));
  end if;
  if c.state='ended' or s.pending_action_id is not null or s.lease_until<=clock_timestamp() then
    raise exception 'Call action unavailable' using errcode='40001'; end if;
  if p_action in ('pre_accept','accept') then
    if c.ring_expires_at<=clock_timestamp() or not exists(select 1 from public.whatsapp_call_settings
      where organization_id=c.organization_id and organization_address=c.organization_address and enabled and capability_confirmed)
      or not exists(select 1 from public.organizations_addresses where organization_id=c.organization_id
        and address=c.organization_address and service='whatsapp' and status='connected') then
      raise exception 'Calling unavailable' using errcode='42501'; end if;
    if p_action='pre_accept' and (c.state<>'claimed' or p_sdp is null or octet_length(p_sdp)>131072 or p_sdp not like 'v=0%') then
      raise exception 'Invalid negotiation' using errcode='22023'; end if;
    if p_action='accept' and (c.state<>'negotiating' or s.answer is null) then
      raise exception 'Call not negotiated' using errcode='40001'; end if;
  elsif p_action='reject' and c.state<>'claimed' then
    raise exception 'Call already negotiating' using errcode='40001'; end if;
  if (select count(*) from public.whatsapp_call_actions where call_id=c.id)>32 then
    raise exception 'Call action limit reached' using errcode='54000'; end if;
  insert into public.whatsapp_call_actions(id,call_id,user_id,session_hash,action,payload_hash)
    values(p_request_id,c.id,auth.uid(),session_key,p_action,payload_key);
  update public.whatsapp_call_sessions set pending_action_id=p_request_id,
    answer=case when p_action='pre_accept' then p_sdp else answer end where call_id=c.id;
  return jsonb_build_object('execute',true,'call',to_jsonb(c),'request_id',p_request_id,
    'answer',case when p_action='pre_accept' then p_sdp when p_action='accept' then s.answer end);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.wake_whatsapp_call_cleanup()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare base text; token text;
begin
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

grant delete on table "public"."whatsapp_call_actions" to "service_role";

grant insert on table "public"."whatsapp_call_actions" to "service_role";

grant references on table "public"."whatsapp_call_actions" to "service_role";

grant select on table "public"."whatsapp_call_actions" to "service_role";

grant trigger on table "public"."whatsapp_call_actions" to "service_role";

grant truncate on table "public"."whatsapp_call_actions" to "service_role";

grant update on table "public"."whatsapp_call_actions" to "service_role";

grant delete on table "public"."whatsapp_call_events" to "service_role";

grant insert on table "public"."whatsapp_call_events" to "service_role";

grant references on table "public"."whatsapp_call_events" to "service_role";

grant select on table "public"."whatsapp_call_events" to "service_role";

grant trigger on table "public"."whatsapp_call_events" to "service_role";

grant truncate on table "public"."whatsapp_call_events" to "service_role";

grant update on table "public"."whatsapp_call_events" to "service_role";

grant delete on table "public"."whatsapp_call_sessions" to "service_role";

grant insert on table "public"."whatsapp_call_sessions" to "service_role";

grant references on table "public"."whatsapp_call_sessions" to "service_role";

grant select on table "public"."whatsapp_call_sessions" to "service_role";

grant trigger on table "public"."whatsapp_call_sessions" to "service_role";

grant truncate on table "public"."whatsapp_call_sessions" to "service_role";

grant update on table "public"."whatsapp_call_sessions" to "service_role";

grant delete on table "public"."whatsapp_call_settings" to "service_role";

grant insert on table "public"."whatsapp_call_settings" to "service_role";

grant references on table "public"."whatsapp_call_settings" to "service_role";

grant select on table "public"."whatsapp_call_settings" to "service_role";

grant trigger on table "public"."whatsapp_call_settings" to "service_role";

grant truncate on table "public"."whatsapp_call_settings" to "service_role";

grant update on table "public"."whatsapp_call_settings" to "service_role";

grant select on table "public"."whatsapp_calls" to "authenticated";

grant delete on table "public"."whatsapp_calls" to "service_role";

grant insert on table "public"."whatsapp_calls" to "service_role";

grant references on table "public"."whatsapp_calls" to "service_role";

grant select on table "public"."whatsapp_calls" to "service_role";

grant trigger on table "public"."whatsapp_calls" to "service_role";

grant truncate on table "public"."whatsapp_calls" to "service_role";

grant update on table "public"."whatsapp_calls" to "service_role";


  create policy "humans can read authorized call metadata"
  on "public"."whatsapp_calls"
  as permissive
  for select
  to authenticated
using (public.can_read_whatsapp_call(organization_id, conversation_id));




CREATE UNIQUE INDEX whatsapp_calls_one_agent_session_idx ON public.whatsapp_calls USING btree (organization_id, answering_agent_id) WHERE ((answering_agent_id IS NOT NULL) AND (state = ANY (ARRAY['claimed'::text, 'negotiating'::text, 'active'::text, 'ending'::text])));

set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.claim_whatsapp_call(p_call_id uuid, p_session uuid, p_expected_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.whatsapp_calls; s public.whatsapp_call_sessions; actor uuid; session_key text;
begin
  if p_session is null or p_expected_revision is null or p_expected_revision<0 then raise exception 'Session and revision required' using errcode='22023'; end if;
  select * into c from public.whatsapp_calls where id=p_call_id for update;
  if not found or not public.can_read_whatsapp_call(c.organization_id,c.conversation_id) then
    raise exception 'Call unavailable' using errcode='42501'; end if;
  actor:=public.get_current_human_agent_id(c.organization_id);
  if not exists(select 1 from public.whatsapp_call_settings where organization_id=c.organization_id
    and organization_address=c.organization_address and enabled and capability_confirmed)
    or not exists(select 1 from public.organizations_addresses where organization_id=c.organization_id
    and address=c.organization_address and service='whatsapp' and status='connected') then
    raise exception 'Calling unavailable' using errcode='42501'; end if;
  select * into s from public.whatsapp_call_sessions where call_id=c.id for update;
  session_key:=encode(extensions.digest(convert_to(p_session::text,'UTF8'),'sha256'),'hex');
  if s.call_id is null or c.state not in ('ringing','claimed') or c.ring_expires_at<=clock_timestamp()
    or s.pending_action_id is not null then raise exception 'Call no longer answerable' using errcode='40001'; end if;
  if c.state='claimed' and s.user_id=auth.uid() and s.session_hash=session_key then
    return jsonb_build_object('call',to_jsonb(c),'offer',s.offer); end if;
  if c.revision<>p_expected_revision or (s.lease_until>clock_timestamp() and s.session_hash is distinct from session_key) then
    raise exception 'Another session has this call' using errcode='40001'; end if;
  update public.whatsapp_call_sessions set user_id=auth.uid(),session_hash=session_key,
    lease_until=least(c.ring_expires_at,clock_timestamp()+interval '45 seconds') where call_id=c.id;
  update public.whatsapp_calls set state='claimed',answering_agent_id=actor,revision=revision+1 where id=c.id returning * into c;
  return jsonb_build_object('call',to_jsonb(c),'offer',s.offer);
end;
$function$
;

CREATE OR REPLACE FUNCTION public.ingest_whatsapp_call(p_phone text, p_waba text, p_event jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  org uuid; target public.whatsapp_calls; contact text; conv uuid; event_at timestamptz;
  inserted_count integer; identity_value text; finished boolean; final_outcome text;
begin
  if p_event->>'event' not in ('connect','terminate') or p_event->>'id' is null
    or p_event->>'contact' is null or p_event->>'timestamp' is null then
    raise exception 'Invalid call event' using errcode='22023'; end if;
  select case when count(*)=1 then (array_agg(a.organization_id))[1] end into org
    from public.organizations_addresses a where a.service='whatsapp' and a.address=p_phone
    and a.extra->>'waba_id'=p_waba and a.status='connected'
    and public.is_organization_active(a.organization_id);
  if org is null then return null; end if;
  -- Keep termination convergence for calls already recorded even after disable.
  if p_event->>'event'='connect' and not exists(select 1 from public.whatsapp_call_settings s
    where s.organization_id=org and s.organization_address=p_phone and s.enabled and s.capability_confirmed) then return null; end if;
  contact:=p_event->>'contact'; event_at:=(p_event->>'timestamp')::timestamptz;
  finished:=p_event->>'event'='terminate' or event_at < clock_timestamp()-interval '45 seconds';
  final_outcome:=case when p_event->>'status'='COMPLETED' then 'completed'
    when p_event->>'status'='FAILED' then 'failed' else 'unknown' end;
  select c.id into conv from public.conversations c where c.organization_id=org
    and c.organization_address=p_phone and c.contact_address=contact and c.service='whatsapp'
    and c.created_at<=event_at order by c.created_at desc,c.id desc limit 1;
  insert into public.whatsapp_calls(organization_id,organization_address,provider_call_id,contact_address,
    conversation_id,state,outcome,ring_expires_at,ended_at,created_at)
    values(org,p_phone,p_event->>'id',contact,conv,case when finished then 'ended' else 'ringing' end,
      case when finished then final_outcome end,event_at+interval '45 seconds',case when finished then event_at end,event_at)
    on conflict(organization_id,organization_address,provider_call_id) do nothing;
  select * into target from public.whatsapp_calls where organization_id=org
    and organization_address=p_phone and provider_call_id=p_event->>'id' for update;
  if target.contact_address<>contact then raise exception 'Call identity mismatch' using errcode='22023'; end if;
  identity_value:=encode(extensions.digest(convert_to((p_event-'sdp')::text,'UTF8'),'sha256'),'hex');
  insert into public.whatsapp_call_events(call_id,identity,event_type,provider_at)
    values(target.id,identity_value,p_event->>'event',event_at) on conflict do nothing;
  get diagnostics inserted_count=row_count;
  if inserted_count=0 then return target.id; end if;
  if p_event->>'event'='terminate' then
    update public.whatsapp_calls set state='ended',ended_at=coalesce(ended_at,event_at),
      outcome=case when final_outcome<>'unknown' then final_outcome else coalesce(outcome,'unknown') end,
      revision=revision+1 where id=target.id;
    delete from public.whatsapp_call_sessions where call_id=target.id;
  elsif target.state='ringing' and target.ring_expires_at>clock_timestamp() and p_event->>'sdp' is not null then
    insert into public.whatsapp_call_sessions(call_id,offer,expires_at)
      values(target.id,p_event->>'sdp',target.ring_expires_at+interval '60 seconds') on conflict do nothing;
  end if;
  return target.id;
end;
$function$
;



revoke all on public.whatsapp_call_settings, public.whatsapp_calls,
  public.whatsapp_call_sessions, public.whatsapp_call_events, public.whatsapp_call_actions from anon, authenticated;

grant select on public.whatsapp_calls to authenticated;

grant all on public.whatsapp_call_settings, public.whatsapp_calls,
  public.whatsapp_call_sessions, public.whatsapp_call_events, public.whatsapp_call_actions to service_role;

revoke all on function public.can_read_whatsapp_call(uuid,uuid) from public, anon;

grant execute on function public.can_read_whatsapp_call(uuid,uuid) to authenticated, service_role;

revoke all on function public.configure_whatsapp_calling(uuid,text,boolean,boolean) from public,anon,authenticated;

grant execute on function public.configure_whatsapp_calling(uuid,text,boolean,boolean) to service_role;

revoke all on function public.ingest_whatsapp_call(text,text,jsonb) from public,anon,authenticated;

grant execute on function public.ingest_whatsapp_call(text,text,jsonb) to service_role;

revoke all on function public.list_whatsapp_calls_page(uuid,integer,integer,text,uuid,boolean) from public,anon;

grant execute on function public.list_whatsapp_calls_page(uuid,integer,integer,text,uuid,boolean) to authenticated;

revoke all on function public.claim_whatsapp_call(uuid,uuid,bigint) from public,anon;

grant execute on function public.claim_whatsapp_call(uuid,uuid,bigint) to authenticated;

revoke all on function public.heartbeat_whatsapp_call(uuid,uuid) from public,anon;

grant execute on function public.heartbeat_whatsapp_call(uuid,uuid) to authenticated;

revoke all on function public.reserve_whatsapp_call_action(uuid,uuid,uuid,text,text) from public,anon;

grant execute on function public.reserve_whatsapp_call_action(uuid,uuid,uuid,text,text) to authenticated;

revoke all on function public.finish_whatsapp_call_action(uuid,text,text) from public,anon,authenticated;

grant execute on function public.finish_whatsapp_call_action(uuid,text,text) to service_role;

revoke all on function public.claim_whatsapp_call_cleanup() from public,anon,authenticated;

grant execute on function public.claim_whatsapp_call_cleanup() to service_role;

revoke all on function public.wake_whatsapp_call_cleanup() from public,anon,authenticated;

grant execute on function public.wake_whatsapp_call_cleanup() to service_role;

-- Scheduling/publication are deployment metadata; include in generated migration.
select cron.schedule('whatsapp-call-cleanup','10 seconds','select public.wake_whatsapp_call_cleanup();');
alter publication supabase_realtime add table public.whatsapp_calls;


