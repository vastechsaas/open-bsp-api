














































































































































































































































  create table "public"."whatsapp_web_bot_accounts" (
    "organization_id" uuid not null,
    "address" text not null,
    "node_company_id" text not null,
    "enabled" boolean not null default false,
    "revision" bigint not null default 1,
    "acknowledged_revision" bigint not null default 0,
    "generation" uuid not null,
    "connected" boolean not null default false,
    "configuration_request_id" uuid not null,
    "updated_at" timestamp with time zone not null default now(),
    "checked_at" timestamp with time zone not null default now()
      );


alter table "public"."whatsapp_web_bot_accounts" enable row level security;


  create table "public"."whatsapp_web_bot_jobs" (
    "id" uuid not null default gen_random_uuid(),
    "organization_id" uuid not null,
    "address" text not null,
    "kind" text not null,
    "revision" bigint not null,
    "generation" uuid not null,
    "connected" boolean not null,
    "reset_session" boolean not null default false,
    "source_message_id" uuid,
    "status" text not null default 'pending'::text,
    "attempts" integer not null default 0,
    "lease_until" timestamp with time zone,
    "next_attempt_at" timestamp with time zone not null default now(),
    "result" jsonb,
    "last_error" text,
    "created_at" timestamp with time zone not null default now()
      );


alter table "public"."whatsapp_web_bot_jobs" enable row level security;


  create table "public"."whatsapp_web_bot_outputs" (
    "request_id" uuid not null,
    "organization_id" uuid not null,
    "address" text not null,
    "node_dispatch_id" text not null,
    "node_conversation_id" text not null,
    "message_id" uuid not null,
    "revision" bigint not null,
    "generation" uuid not null,
    "ownership_revision" text not null,
    "kind" text not null default 'reply'::text,
    "payload_hash" text not null,
    "created_at" timestamp with time zone not null default now()
      );


alter table "public"."whatsapp_web_bot_outputs" enable row level security;

CREATE UNIQUE INDEX whatsapp_web_bot_accounts_pkey ON public.whatsapp_web_bot_accounts USING btree (organization_id, address);

CREATE UNIQUE INDEX whatsapp_web_bot_inbound_message_idx ON public.whatsapp_web_bot_jobs USING btree (source_message_id) WHERE (kind = 'inbound'::text);

CREATE INDEX whatsapp_web_bot_jobs_due_idx ON public.whatsapp_web_bot_jobs USING btree (kind, next_attempt_at, id) WHERE (status = ANY (ARRAY['pending'::text, 'processing'::text, 'reconciling'::text]));

CREATE UNIQUE INDEX whatsapp_web_bot_jobs_pkey ON public.whatsapp_web_bot_jobs USING btree (id);

CREATE UNIQUE INDEX whatsapp_web_bot_outputs_message_id_key ON public.whatsapp_web_bot_outputs USING btree (message_id);

CREATE UNIQUE INDEX whatsapp_web_bot_outputs_organization_id_address_node_dispa_key ON public.whatsapp_web_bot_outputs USING btree (organization_id, address, node_dispatch_id);

CREATE UNIQUE INDEX whatsapp_web_bot_outputs_pkey ON public.whatsapp_web_bot_outputs USING btree (request_id);

CREATE UNIQUE INDEX whatsapp_web_bot_state_revision_idx ON public.whatsapp_web_bot_jobs USING btree (organization_id, address, revision) WHERE (kind = 'state'::text);

alter table "public"."whatsapp_web_bot_accounts" add constraint "whatsapp_web_bot_accounts_pkey" PRIMARY KEY using index "whatsapp_web_bot_accounts_pkey";

alter table "public"."whatsapp_web_bot_jobs" add constraint "whatsapp_web_bot_jobs_pkey" PRIMARY KEY using index "whatsapp_web_bot_jobs_pkey";

alter table "public"."whatsapp_web_bot_outputs" add constraint "whatsapp_web_bot_outputs_pkey" PRIMARY KEY using index "whatsapp_web_bot_outputs_pkey";

alter table "public"."whatsapp_web_bot_accounts" add constraint "whatsapp_web_bot_accounts_node_company_id_check" CHECK ((node_company_id ~ '^[0-9]+$'::text)) not valid;

alter table "public"."whatsapp_web_bot_accounts" validate constraint "whatsapp_web_bot_accounts_node_company_id_check";

alter table "public"."whatsapp_web_bot_accounts" add constraint "whatsapp_web_bot_accounts_organization_id_address_fkey" FOREIGN KEY (organization_id, address) REFERENCES public.whatsapp_web_accounts(organization_id, address) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_web_bot_accounts" validate constraint "whatsapp_web_bot_accounts_organization_id_address_fkey";

alter table "public"."whatsapp_web_bot_accounts" add constraint "whatsapp_web_bot_accounts_revision_check" CHECK (((revision > 0) AND (revision <= '9007199254740991'::bigint))) not valid;

alter table "public"."whatsapp_web_bot_accounts" validate constraint "whatsapp_web_bot_accounts_revision_check";

alter table "public"."whatsapp_web_bot_jobs" add constraint "whatsapp_web_bot_jobs_attempts_check" CHECK (((attempts >= 0) AND (attempts <= 5))) not valid;

alter table "public"."whatsapp_web_bot_jobs" validate constraint "whatsapp_web_bot_jobs_attempts_check";

alter table "public"."whatsapp_web_bot_jobs" add constraint "whatsapp_web_bot_jobs_check" CHECK (((kind = 'inbound'::text) = (source_message_id IS NOT NULL))) not valid;

alter table "public"."whatsapp_web_bot_jobs" validate constraint "whatsapp_web_bot_jobs_check";

alter table "public"."whatsapp_web_bot_jobs" add constraint "whatsapp_web_bot_jobs_kind_check" CHECK ((kind = ANY (ARRAY['state'::text, 'inbound'::text]))) not valid;

alter table "public"."whatsapp_web_bot_jobs" validate constraint "whatsapp_web_bot_jobs_kind_check";

alter table "public"."whatsapp_web_bot_jobs" add constraint "whatsapp_web_bot_jobs_organization_id_address_fkey" FOREIGN KEY (organization_id, address) REFERENCES public.whatsapp_web_bot_accounts(organization_id, address) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_web_bot_jobs" validate constraint "whatsapp_web_bot_jobs_organization_id_address_fkey";

alter table "public"."whatsapp_web_bot_jobs" add constraint "whatsapp_web_bot_jobs_revision_check" CHECK ((revision > 0)) not valid;

alter table "public"."whatsapp_web_bot_jobs" validate constraint "whatsapp_web_bot_jobs_revision_check";

alter table "public"."whatsapp_web_bot_jobs" add constraint "whatsapp_web_bot_jobs_source_message_id_fkey" FOREIGN KEY (source_message_id) REFERENCES public.messages(id) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_web_bot_jobs" validate constraint "whatsapp_web_bot_jobs_source_message_id_fkey";

alter table "public"."whatsapp_web_bot_jobs" add constraint "whatsapp_web_bot_jobs_status_check" CHECK ((status = ANY (ARRAY['pending'::text, 'processing'::text, 'reconciling'::text, 'succeeded'::text, 'failed'::text, 'cancelled'::text]))) not valid;

alter table "public"."whatsapp_web_bot_jobs" validate constraint "whatsapp_web_bot_jobs_status_check";

alter table "public"."whatsapp_web_bot_outputs" add constraint "whatsapp_web_bot_outputs_kind_check" CHECK ((kind = ANY (ARRAY['reply'::text, 'takeover_notice'::text]))) not valid;

alter table "public"."whatsapp_web_bot_outputs" validate constraint "whatsapp_web_bot_outputs_kind_check";

alter table "public"."whatsapp_web_bot_outputs" add constraint "whatsapp_web_bot_outputs_message_id_fkey" FOREIGN KEY (message_id) REFERENCES public.messages(id) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_web_bot_outputs" validate constraint "whatsapp_web_bot_outputs_message_id_fkey";

alter table "public"."whatsapp_web_bot_outputs" add constraint "whatsapp_web_bot_outputs_message_id_key" UNIQUE using index "whatsapp_web_bot_outputs_message_id_key";

alter table "public"."whatsapp_web_bot_outputs" add constraint "whatsapp_web_bot_outputs_node_conversation_id_check" CHECK ((node_conversation_id ~ '^[0-9]+$'::text)) not valid;

alter table "public"."whatsapp_web_bot_outputs" validate constraint "whatsapp_web_bot_outputs_node_conversation_id_check";

alter table "public"."whatsapp_web_bot_outputs" add constraint "whatsapp_web_bot_outputs_node_dispatch_id_check" CHECK ((node_dispatch_id ~ '^[0-9]+$'::text)) not valid;

alter table "public"."whatsapp_web_bot_outputs" validate constraint "whatsapp_web_bot_outputs_node_dispatch_id_check";

alter table "public"."whatsapp_web_bot_outputs" add constraint "whatsapp_web_bot_outputs_organization_id_address_fkey" FOREIGN KEY (organization_id, address) REFERENCES public.whatsapp_web_bot_accounts(organization_id, address) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_web_bot_outputs" validate constraint "whatsapp_web_bot_outputs_organization_id_address_fkey";

alter table "public"."whatsapp_web_bot_outputs" add constraint "whatsapp_web_bot_outputs_organization_id_address_node_dispa_key" UNIQUE using index "whatsapp_web_bot_outputs_organization_id_address_node_dispa_key";

alter table "public"."whatsapp_web_bot_outputs" add constraint "whatsapp_web_bot_outputs_ownership_revision_check" CHECK ((ownership_revision ~ '^[0-9]+$'::text)) not valid;

alter table "public"."whatsapp_web_bot_outputs" validate constraint "whatsapp_web_bot_outputs_ownership_revision_check";

alter table "public"."whatsapp_web_bot_outputs" add constraint "whatsapp_web_bot_outputs_payload_hash_check" CHECK ((payload_hash ~ '^[a-f0-9]{64}$'::text)) not valid;

alter table "public"."whatsapp_web_bot_outputs" validate constraint "whatsapp_web_bot_outputs_payload_hash_check";

set check_function_bodies = off;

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
    or (j.kind='inbound' and (not c.enabled or not c.connected or not public.is_organization_active(c.organization_id)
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

CREATE OR REPLACE FUNCTION public.complete_whatsapp_web_bot_job(p_job_id uuid, p_lease_until timestamp with time zone, p_result jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end; $function$
;

CREATE OR REPLACE FUNCTION public.configure_whatsapp_web_bot(p_organization_id uuid, p_address text, p_node_company_id text, p_enabled boolean, p_request_id uuid)
 RETURNS public.whatsapp_web_bot_accounts
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end; $function$
;

CREATE OR REPLACE FUNCTION public.enqueue_whatsapp_web_bot_output(p_request_id uuid, p_organization_id uuid, p_address text, p_node_dispatch_id text, p_node_conversation_id text, p_revision bigint, p_generation uuid, p_ownership_revision text, p_peer text, p_text text, p_reply_to_id text, p_payload_hash text, p_kind text DEFAULT 'reply'::text)
 RETURNS public.whatsapp_web_bot_outputs
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end; $function$
;

CREATE OR REPLACE FUNCTION public.is_authorized_whatsapp_web_bot_message(p_message_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
$function$
;

CREATE OR REPLACE FUNCTION public.refresh_whatsapp_web_bot_account_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform public.refresh_whatsapp_web_bot_state(new.organization_id,new.address);
  return new;
end; $function$
;

CREATE OR REPLACE FUNCTION public.refresh_whatsapp_web_bot_lifecycle_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a record;
begin
  for a in select address from public.whatsapp_web_bot_accounts where organization_id=new.organization_id loop
    perform public.refresh_whatsapp_web_bot_state(new.organization_id,a.address);
  end loop;
  return new;
end; $function$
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
  current_connected := c.enabled and a.link_connected and not a.logout_pending
    and public.is_organization_active(p_organization_id)
    and exists(select 1 from public.organizations_addresses where organization_id=p_organization_id
      and address=p_address and service='whatsapp-web' and status='connected');
  reset_required := c.generation<>a.pairing_id or not c.enabled or a.logout_pending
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
  if not found or not public.is_organization_active(new.organization_id)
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
  if a.control_revision<>d.account_revision or a.logout_pending or not public.is_organization_active(a.organization_id) or not exists(select 1 from public.organizations_addresses where organization_id=a.organization_id and address=a.address and status='connected') then return false; end if;
  if not exists(select 1 from public.messages m join public.agents g on g.id=m.agent_id and g.organization_id=m.organization_id where m.id=p_message_id and m.status->>'pending' is not null and not g.ai and coalesce(g.extra#>>'{invitation,status}','accepted')='accepted' and g.extra->>'role' in ('owner','admin','supervisor','member','agent') and not exists(select 1 from public.contacts_addresses c where c.organization_id=m.organization_id and c.address=m.contact_address and c.status='blocked'))
    and not public.is_authorized_whatsapp_web_bot_message(p_message_id) then return false; end if;
  update public.whatsapp_web_dispatches set phase='submitting',lease_until=clock_timestamp()+interval '2 minutes'
    where message_id=p_message_id and phase='prepared' and lease_until>clock_timestamp();
  return found;
end; $function$
;

CREATE OR REPLACE FUNCTION public.begin_node_conversation_operation(p_organization_id uuid, p_conversation_id uuid, p_request_id uuid, p_action text, p_observed_last_inbound_wamid text, p_expected_revision text)
 RETURNS public.chatbot_node_operations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  target public.conversations;
  mapping public.chatbot_node_conversations;
  actor uuid;
  role public.role;
  latest_wamid text;
  operation public.chatbot_node_operations;
  body jsonb;
begin
  if auth.uid() is null or p_action not in ('resolve-and-close','resume','takeover') then
    raise exception 'authenticated conversation action required' using errcode = '42501'; end if;
  select * into target from public.conversations where organization_id = p_organization_id and id = p_conversation_id for update;
  actor := public.get_current_human_agent_id(p_organization_id);
  role := public.get_request_organization_role(p_organization_id);
  if target.id is null or actor is null or role not in ('owner','admin','supervisor','agent')
    or (role = 'agent' and (p_action = 'resume' or (target.assigned_agent_id is distinct from actor
      and not (p_action = 'takeover' and target.assigned_agent_id is null and (
        (target.routing_queue_id is not null and exists(select 1 from public.routing_queue_members
          where organization_id = p_organization_id and routing_queue_id = target.routing_queue_id and agent_id = actor))
        or exists(select 1 from public.chatbot_node_conversations where organization_id=p_organization_id
          and conversation_id=target.id and support_request->>'status'='waiting'
          and support_request->'target'->>'agent_id'=actor::text)))))) then
    raise exception 'conversation action is not permitted' using errcode = '42501'; end if;
  body := jsonb_build_object('observed_last_inbound_wamid',p_observed_last_inbound_wamid,
    'expected_revision',p_expected_revision,'actor_agent_id',actor);
  if target.organization_address like 'whatsapp-web:%' then
    body:=body||(select jsonb_build_object('account_revision',revision::text,'generation',generation::text)
      from public.whatsapp_web_bot_accounts where organization_id=p_organization_id and address=target.organization_address);
  end if;
  select * into operation from public.chatbot_node_operations where request_id = p_request_id;
  if found then
    if operation.organization_id <> p_organization_id or operation.conversation_id is distinct from p_conversation_id
      or operation.action <> p_action or operation.payload - 'node_conversation_id' <> body then
      raise exception 'request ID cannot be reused with different data' using errcode = '23514'; end if;
    if operation.status <> 'failed' then return operation; end if;
  end if;
  select * into mapping from public.chatbot_node_conversations where organization_id = p_organization_id and conversation_id = p_conversation_id for update;
  if not found or (case when p_action = 'takeover' then mapping.human_owned or mapping.support_request->>'status' is distinct from 'waiting' else not mapping.human_owned end)
    or target.status <> 'active' or not public.is_organization_active(p_organization_id) then
    raise exception 'conversation is not in active human support' using errcode = '23514'; end if;
  if p_expected_revision !~ '^[0-9]+$' or p_expected_revision::numeric < mapping.ownership_revision::numeric
    or (p_action = 'takeover' and p_expected_revision::numeric <> mapping.ownership_revision::numeric) then
    raise exception 'conversation ownership changed' using errcode = '40001'; end if;
  if p_action='takeover' and role='agent' and
    (public.business_hours_status(p_organization_id,target.routing_queue_id)->>'open')::boolean is not true then
    raise exception 'Support is outside business hours. A manager can override the schedule.' using errcode='23514';
  end if;
  latest_wamid := mapping.last_inbound_wamid;
  if latest_wamid is null then
    select external_id into latest_wamid from public.messages where organization_id = p_organization_id and conversation_id = p_conversation_id
      and direction = 'incoming' and external_id is not null order by created_at desc, id desc limit 1;
  end if;
  if p_action <> 'takeover' and latest_wamid is distinct from p_observed_last_inbound_wamid then
    raise exception 'A new customer message arrived—review it before closing.' using errcode = '40001'; end if;
  if exists(select 1 from public.messages m join public.agents a on a.id = m.agent_id where m.conversation_id = target.id
    and m.direction = 'outgoing' and not a.ai and m.status ? 'pending' and not m.status ?| array['sent','delivered','read','failed']) then
    raise exception 'Wait for pending human messages to finish sending.' using errcode = '23514'; end if;
  if exists(select 1 from public.chatbot_node_operations where organization_id = p_organization_id
    and organization_address = mapping.organization_address and action <> 'account-sync' and status not in ('succeeded','failed')
    and (conversation_id is null or conversation_id = target.id)) then
    raise exception 'conversation has an unresolved bridge operation' using errcode = '23514'; end if;
  if operation.request_id is not null then
    -- Manual retry reclaims ownership and its durable operation atomically, with
    -- exactly the same access/message/send checks as the original request.
    update public.chatbot_node_operations set status='reconciling',attempts=0,next_attempt_at=null
      where request_id=p_request_id returning * into operation;
  else
    insert into public.chatbot_node_operations(request_id,organization_id,organization_address,conversation_id,action,phase,payload)
      values(p_request_id,p_organization_id,mapping.organization_address,target.id,p_action,p_action,
        body || jsonb_build_object('node_conversation_id',mapping.node_conversation_id)) returning * into operation;
  end if;
  if p_action = 'takeover' and target.assigned_agent_id is distinct from actor then
    -- Manager override can claim a queued chat without pretending to be a queue
    -- member. The original queue remains in support_request.target for history.
    update public.conversations set assigned_agent_id = actor,
      routing_queue_id = case when role in ('owner','admin','supervisor') and not exists(
        select 1 from public.routing_queue_members where organization_id=p_organization_id
          and routing_queue_id=target.routing_queue_id and agent_id=actor) then null else routing_queue_id end
      where id = target.id;
  end if;
  update public.chatbot_node_conversations set pending_request_id = p_request_id, lifecycle_enabled = true,
    last_inbound_wamid = latest_wamid where organization_id = p_organization_id and conversation_id = target.id;
  return operation;
end;
$function$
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

CREATE OR REPLACE FUNCTION public.complete_node_chatbot_operation(p_request_id uuid, p_phase text, p_result jsonb)
 RETURNS public.chatbot_node_operations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  operation public.chatbot_node_operations;
begin
  select * into operation from public.chatbot_node_operations where request_id = p_request_id for update;
  if not found then raise exception 'operation not found' using errcode = 'P0002'; end if;
  if operation.phase <> p_phase or operation.status = 'succeeded' then return operation; end if;
  if operation.status not in ('in_flight', 'reconciling') then raise exception 'operation is not outstanding' using errcode = '23514'; end if;
  if operation.organization_address like 'whatsapp-web:%' and not exists(select 1 from public.whatsapp_web_bot_accounts
    where organization_id=operation.organization_id and address=operation.organization_address
      and revision::text=operation.payload->>'account_revision' and generation::text=operation.payload->>'generation') then
    update public.chatbot_node_operations set status='failed',last_error='Superseded by linked-device account state',next_attempt_at=null
      where request_id=p_request_id returning * into operation;
    return operation;
  end if;
  if operation.conversation_id is not null then
    perform public.apply_node_conversation_lifecycle(operation.organization_id, operation.organization_address,
      operation.payload->>'node_conversation_id', (select contact_address from public.conversations where id = operation.conversation_id),
      p_result->>'revision',p_result->>'state',p_result->>'last_inbound_wamid',p_result->>'last_inbound_wamid',operation.request_id,p_result->'support_request');
    update public.chatbot_node_operations set status = 'succeeded', result = p_result, next_attempt_at = null, last_error = null
      where request_id = p_request_id returning * into operation;
    if operation.action = 'resolve-and-close' then
      -- Resolution attribution survives even if reconciliation already sees a
      -- newer reopened/human-owned revision. Do not change its ownership/status.
      update public.chatbot_node_conversations set resolved_by = (operation.payload->>'actor_agent_id')::uuid,
        closed_at = coalesce(closed_at, operation.created_at) where conversation_id = operation.conversation_id;
    end if;
    update public.chatbot_node_conversations set pending_request_id = null where conversation_id = operation.conversation_id and pending_request_id = p_request_id;
    return operation;
  end if;
  if p_phase = 'prepare' then
    if p_result->>'flow_id' is null or p_result->>'version_id' is null then raise exception 'invalid remote version' using errcode = '23514'; end if;
    update public.chatbot_node_operations set phase = 'activate', status = 'pending', attempts = 0,
      result = p_result, next_attempt_at = null, last_error = null where request_id = p_request_id returning * into operation;
    return operation;
  end if;
  update public.chatbot_node_operations set status = 'succeeded', result = p_result,
    next_attempt_at = null, last_error = null where request_id = p_request_id returning * into operation;
  update public.chatbot_node_bridges set
    engine = case when p_phase = 'deactivate' or (p_phase = 'restore' and p_result->>'enabled' = 'false') then 'disabled' else 'node' end,
    sync_status = case when p_phase = 'deactivate' or (p_phase = 'restore' and p_result->>'enabled' = 'false') then 'disabled' when p_phase = 'suspend' then 'suspended' else 'active' end,
    node_flow_id = case when p_phase = 'activate' then p_result->>'flow_id' else node_flow_id end,
    node_version_id = case when p_phase = 'activate' then p_result->>'version_id' else node_version_id end,
    flow_id = case when p_phase = 'activate' then (operation.payload->>'source_flow_id')::uuid else flow_id end,
    flow_version_id = case when p_phase = 'activate' then (operation.payload->>'source_version_id')::uuid else flow_version_id end,
    definition_hash = case when p_phase = 'activate' then operation.payload->>'definition_hash' else definition_hash end,
    last_error = null, updated_at = now()
    where organization_id = operation.organization_id and organization_address = operation.organization_address;
  if p_phase = 'resume' then
    update public.chatbot_node_conversations set human_owned = false where organization_id = operation.organization_id
      and organization_address = operation.organization_address and node_conversation_id = operation.payload->>'node_conversation_id';
  end if;
  return operation;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.enqueue_node_chatbot_operation(p_organization_id uuid, p_address text, p_company_id text, p_request_id uuid, p_action text, p_payload jsonb)
 RETURNS public.chatbot_node_operations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  operation public.chatbot_node_operations;
  binding public.chatbot_node_bridges;
begin
  perform 1 from public.organizations_addresses where organization_id = p_organization_id
    and address = p_address and (service = 'whatsapp' or (service='whatsapp-web'
      and exists(select 1 from public.whatsapp_web_bot_accounts w where w.organization_id=p_organization_id
        and w.address=p_address and w.node_company_id=p_company_id))) for update;
  if not found then raise exception 'WhatsApp number not found' using errcode = 'P0002'; end if;
  select * into operation from public.chatbot_node_operations where request_id = p_request_id;
  if found then
    if operation.organization_id <> p_organization_id or operation.organization_address <> p_address
      or operation.action <> p_action or (case when p_address like 'whatsapp-web:%'
        then operation.payload-'account_revision'-'generation'<>p_payload-'account_revision'-'generation'
        else operation.payload<>p_payload end) then
      raise exception 'request ID cannot be reused with different data' using errcode = '23514';
    end if;
    return operation;
  end if;
  if p_action in ('activate', 'restore', 'resume') and not exists (
    select 1 from public.organization_lifecycle where organization_id = p_organization_id and status = 'active'
  ) then raise exception 'organization is archived' using errcode = '42501'; end if;
  if exists (select 1 from public.chatbot_node_operations where organization_id = p_organization_id
    and organization_address = p_address and action <> 'account-sync' and status not in ('succeeded', 'failed')) then
    raise exception 'number has an unresolved bridge operation' using errcode = '23514';
  end if;
  if p_action = 'activate' then
    if exists (select 1 from public.chatbot_flow_deployments where organization_id = p_organization_id
      and organization_address = p_address) or exists (
      select 1 from public.chatbot_flow_runs r join public.conversations c on c.id = r.conversation_id
      where c.organization_id = p_organization_id and c.organization_address = p_address and r.status in ('running', 'waiting')
    ) then raise exception 'deactivate native deployment and finish active native sessions first' using errcode = '23514'; end if;
    if not exists (select 1 from public.chatbot_flow_versions v join public.chatbot_flows f on f.id = v.flow_id
      where v.organization_id = p_organization_id and v.id = (p_payload->>'source_version_id')::uuid
      and v.flow_id = (p_payload->>'source_flow_id')::uuid and v.status = 'published' and f.status = 'active') then
      raise exception 'published tenant flow not found' using errcode = '23514';
    end if;
  end if;
  if p_address like 'whatsapp-web:%' then
    p_payload:=p_payload||(select jsonb_build_object('account_revision',revision::text,'generation',generation::text)
      from public.whatsapp_web_bot_accounts where organization_id=p_organization_id and address=p_address);
  end if;
  insert into public.chatbot_node_bridges(organization_id, organization_address, node_company_id)
    values(p_organization_id, p_address, p_company_id) on conflict do nothing;
  select * into binding from public.chatbot_node_bridges where organization_id = p_organization_id
    and organization_address = p_address for update;
  if binding.node_company_id <> p_company_id then raise exception 'Node tenant mapping mismatch' using errcode = '23514'; end if;
  insert into public.chatbot_node_operations(request_id, organization_id, organization_address, action, phase, payload)
    values(p_request_id, p_organization_id, p_address, p_action,
      case when p_action = 'activate' then 'prepare' else p_action end, p_payload) returning * into operation;
  -- Until acknowledged, suppress native execution; failures cannot silently
  -- restore native mode because the remote result may be ambiguous.
  update public.chatbot_node_bridges set engine = 'transitioning', sync_status = 'pending',
    flow_id = case when p_action = 'activate' then (p_payload->>'source_flow_id')::uuid else flow_id end,
    flow_version_id = case when p_action = 'activate' then (p_payload->>'source_version_id')::uuid else flow_version_id end,
    request_id = p_request_id, last_error = null, updated_at = now()
    where organization_id = p_organization_id and organization_address = p_address;
  return operation;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.sync_node_bridge_lifecycle()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  binding public.chatbot_node_bridges;
  operation_id uuid;
begin
  if old.status = new.status then return new; end if;
  for binding in select * from public.chatbot_node_bridges where organization_id = new.organization_id
    and engine <> 'native' for update loop
    -- Stop stale activation retries locally. Node's suspended flag rejects any
    -- old activation that arrives after the suspension acknowledgment.
    update public.chatbot_node_operations set status = 'failed', last_error = 'Superseded by organization lifecycle change'
      where organization_id = binding.organization_id and organization_address = binding.organization_address
        and status not in ('succeeded', 'failed');
    operation_id := gen_random_uuid();
    insert into public.chatbot_node_operations(request_id, organization_id, organization_address, action, phase, payload)
      values(operation_id, binding.organization_id, binding.organization_address,
        case when new.status = 'archived' then 'suspend' else 'restore' end,
        case when new.status = 'archived' then 'suspend' else 'restore' end,
        case when binding.organization_address like 'whatsapp-web:%' then
          (select jsonb_build_object('account_revision',revision::text,'generation',generation::text)
            from public.whatsapp_web_bot_accounts where organization_id=binding.organization_id and address=binding.organization_address)
          else '{}'::jsonb end);
    update public.chatbot_node_bridges set sync_status = 'pending', request_id = operation_id,
      engine = 'transitioning', updated_at = now()
      where organization_id = binding.organization_id and organization_address = binding.organization_address;
  end loop;
  return new;
end;
$function$
;

grant delete on table "public"."whatsapp_web_bot_accounts" to "service_role";

grant insert on table "public"."whatsapp_web_bot_accounts" to "service_role";

grant references on table "public"."whatsapp_web_bot_accounts" to "service_role";

grant select on table "public"."whatsapp_web_bot_accounts" to "service_role";

grant trigger on table "public"."whatsapp_web_bot_accounts" to "service_role";

grant truncate on table "public"."whatsapp_web_bot_accounts" to "service_role";

grant update on table "public"."whatsapp_web_bot_accounts" to "service_role";

grant delete on table "public"."whatsapp_web_bot_jobs" to "service_role";

grant insert on table "public"."whatsapp_web_bot_jobs" to "service_role";

grant references on table "public"."whatsapp_web_bot_jobs" to "service_role";

grant select on table "public"."whatsapp_web_bot_jobs" to "service_role";

grant trigger on table "public"."whatsapp_web_bot_jobs" to "service_role";

grant truncate on table "public"."whatsapp_web_bot_jobs" to "service_role";

grant update on table "public"."whatsapp_web_bot_jobs" to "service_role";

grant delete on table "public"."whatsapp_web_bot_outputs" to "service_role";

grant insert on table "public"."whatsapp_web_bot_outputs" to "service_role";

grant references on table "public"."whatsapp_web_bot_outputs" to "service_role";

grant select on table "public"."whatsapp_web_bot_outputs" to "service_role";

grant trigger on table "public"."whatsapp_web_bot_outputs" to "service_role";

grant truncate on table "public"."whatsapp_web_bot_outputs" to "service_role";

grant update on table "public"."whatsapp_web_bot_outputs" to "service_role";

CREATE TRIGGER route_whatsapp_web_bot_input AFTER INSERT ON public.messages FOR EACH ROW EXECUTE FUNCTION public.route_whatsapp_web_bot_input();

CREATE TRIGGER refresh_whatsapp_web_bot_lifecycle AFTER UPDATE OF status ON public.organization_lifecycle FOR EACH ROW EXECUTE FUNCTION public.refresh_whatsapp_web_bot_lifecycle_trigger();

CREATE TRIGGER refresh_whatsapp_web_bot_address AFTER UPDATE OF status ON public.organizations_addresses FOR EACH ROW WHEN ((new.service = 'whatsapp-web'::public.service)) EXECUTE FUNCTION public.refresh_whatsapp_web_bot_account_trigger();

CREATE TRIGGER refresh_whatsapp_web_bot_account AFTER UPDATE ON public.whatsapp_web_accounts FOR EACH ROW EXECUTE FUNCTION public.refresh_whatsapp_web_bot_account_trigger();




-- Preserve private RPC ACLs: schema diff does not emit function grants.
revoke all on function public.refresh_whatsapp_web_bot_state(uuid,text),
  public.configure_whatsapp_web_bot(uuid,text,text,boolean,uuid),public.route_whatsapp_web_bot_input(),
  public.refresh_whatsapp_web_bot_account_trigger(),public.claim_whatsapp_web_bot_job(uuid)
  from public,anon,authenticated;
grant execute on function public.refresh_whatsapp_web_bot_state(uuid,text),
  public.configure_whatsapp_web_bot(uuid,text,text,boolean,uuid),public.claim_whatsapp_web_bot_job(uuid)
  to service_role;
revoke all on function public.refresh_whatsapp_web_bot_lifecycle_trigger(),
  public.complete_whatsapp_web_bot_job(uuid,timestamptz,jsonb),public.is_authorized_whatsapp_web_bot_message(uuid),
  public.enqueue_whatsapp_web_bot_output(uuid,uuid,text,text,text,bigint,uuid,text,text,text,text,text,text) from public,anon,authenticated;
grant execute on function public.complete_whatsapp_web_bot_job(uuid,timestamptz,jsonb),
  public.is_authorized_whatsapp_web_bot_message(uuid),
  public.enqueue_whatsapp_web_bot_output(uuid,uuid,text,text,text,bigint,uuid,text,text,text,text,text,text) to service_role;

CREATE OR REPLACE FUNCTION public.ingest_whatsapp_web_batch(p_pairing_id uuid, p_batch jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end; $function$
;
alter table "public"."whatsapp_web_bot_jobs" alter column "created_at" set default clock_timestamp();


