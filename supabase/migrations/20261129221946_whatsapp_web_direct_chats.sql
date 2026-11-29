-- Generated schema diff; use append-only enum addition and omit known unrelated ACL revoke noise.
alter type public.service add value if not exists 'whatsapp-web' before 'local';

drop trigger if exists "handle_incoming_message_to_agent" on "public"."messages";

drop trigger if exists "handle_mark_as_read_to_dispatcher" on "public"."messages";

drop trigger if exists "handle_message_to_media_preprocessor" on "public"."messages";

create table "public"."whatsapp_web_accounts" (
    "organization_id" uuid not null,
    "address" text not null,
    "phone_number" text not null,
    "pairing_id" uuid not null,
    "control_revision" bigint not null default 1,
    "link_connected" boolean not null default true,
    "logout_pending" boolean not null default false
      );

alter table "public"."whatsapp_web_accounts" enable row level security;

create table "public"."whatsapp_web_dispatches" (
    "message_id" uuid not null,
    "organization_id" uuid not null,
    "address" text not null,
    "account_revision" bigint not null,
    "external_id" text,
    "phase" text not null default 'prepared'::text,
    "preparations" integer not null default 1,
    "lease_until" timestamp with time zone not null default (now() + '00:02:00'::interval),
    "next_attempt_at" timestamp with time zone not null default now(),
    "created_at" timestamp with time zone not null default now()
      );

alter table "public"."whatsapp_web_dispatches" enable row level security;

create table "public"."whatsapp_web_pairings" (
    "id" uuid not null,
    "organization_id" uuid not null,
    "user_id" uuid not null,
    "phone_number" text not null,
    "method" text not null,
    "phase" text not null default 'new'::text,
    "bridge_session_id" text,
    "created_at" timestamp with time zone not null default now(),
    "expires_at" timestamp with time zone not null default (now() + '00:10:00'::interval)
      );

alter table "public"."whatsapp_web_pairings" enable row level security;

CREATE UNIQUE INDEX whatsapp_web_accounts_phone_number_key ON public.whatsapp_web_accounts USING btree (phone_number);

CREATE UNIQUE INDEX whatsapp_web_accounts_pkey ON public.whatsapp_web_accounts USING btree (organization_id, address);

CREATE INDEX whatsapp_web_dispatch_due_idx ON public.whatsapp_web_dispatches USING btree (next_attempt_at) WHERE (phase = ANY (ARRAY['prepared'::text, 'deferred'::text, 'submitting'::text]));

CREATE UNIQUE INDEX whatsapp_web_dispatches_pkey ON public.whatsapp_web_dispatches USING btree (message_id);

CREATE UNIQUE INDEX whatsapp_web_pairings_active_phone_idx ON public.whatsapp_web_pairings USING btree (phone_number) WHERE (phase = ANY (ARRAY['new'::text, 'starting'::text, 'pairing'::text, 'unknown'::text]));

CREATE INDEX whatsapp_web_pairings_org_idx ON public.whatsapp_web_pairings USING btree (organization_id, created_at DESC);

CREATE UNIQUE INDEX whatsapp_web_pairings_pkey ON public.whatsapp_web_pairings USING btree (id);

alter table "public"."whatsapp_web_accounts" add constraint "whatsapp_web_accounts_pkey" PRIMARY KEY using index "whatsapp_web_accounts_pkey";

alter table "public"."whatsapp_web_dispatches" add constraint "whatsapp_web_dispatches_pkey" PRIMARY KEY using index "whatsapp_web_dispatches_pkey";

alter table "public"."whatsapp_web_pairings" add constraint "whatsapp_web_pairings_pkey" PRIMARY KEY using index "whatsapp_web_pairings_pkey";

alter table "public"."whatsapp_web_accounts" add constraint "whatsapp_web_accounts_organization_id_address_fkey" FOREIGN KEY (organization_id, address) REFERENCES public.organizations_addresses(organization_id, address) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_web_accounts" validate constraint "whatsapp_web_accounts_organization_id_address_fkey";

alter table "public"."whatsapp_web_accounts" add constraint "whatsapp_web_accounts_pairing_id_fkey" FOREIGN KEY (pairing_id) REFERENCES public.whatsapp_web_pairings(id) not valid;

alter table "public"."whatsapp_web_accounts" validate constraint "whatsapp_web_accounts_pairing_id_fkey";

alter table "public"."whatsapp_web_accounts" add constraint "whatsapp_web_accounts_phone_number_check" CHECK ((phone_number ~ '^[1-9][0-9]{7,14}$'::text)) not valid;

alter table "public"."whatsapp_web_accounts" validate constraint "whatsapp_web_accounts_phone_number_check";

alter table "public"."whatsapp_web_accounts" add constraint "whatsapp_web_accounts_phone_number_key" UNIQUE using index "whatsapp_web_accounts_phone_number_key";

alter table "public"."whatsapp_web_dispatches" add constraint "whatsapp_web_dispatches_message_id_fkey" FOREIGN KEY (message_id) REFERENCES public.messages(id) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_web_dispatches" validate constraint "whatsapp_web_dispatches_message_id_fkey";

alter table "public"."whatsapp_web_dispatches" add constraint "whatsapp_web_dispatches_organization_id_fkey" FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_web_dispatches" validate constraint "whatsapp_web_dispatches_organization_id_fkey";

alter table "public"."whatsapp_web_dispatches" add constraint "whatsapp_web_dispatches_phase_check" CHECK ((phase = ANY (ARRAY['prepared'::text, 'deferred'::text, 'submitting'::text, 'sent'::text, 'failed'::text, 'uncertain'::text]))) not valid;

alter table "public"."whatsapp_web_dispatches" validate constraint "whatsapp_web_dispatches_phase_check";

alter table "public"."whatsapp_web_pairings" add constraint "whatsapp_web_pairings_method_check" CHECK ((method = ANY (ARRAY['qr'::text, 'code'::text]))) not valid;

alter table "public"."whatsapp_web_pairings" validate constraint "whatsapp_web_pairings_method_check";

alter table "public"."whatsapp_web_pairings" add constraint "whatsapp_web_pairings_organization_id_fkey" FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_web_pairings" validate constraint "whatsapp_web_pairings_organization_id_fkey";

alter table "public"."whatsapp_web_pairings" add constraint "whatsapp_web_pairings_phase_check" CHECK ((phase = ANY (ARRAY['new'::text, 'starting'::text, 'pairing'::text, 'paired'::text, 'unknown'::text, 'cancelled'::text, 'failed'::text, 'expired'::text]))) not valid;

alter table "public"."whatsapp_web_pairings" validate constraint "whatsapp_web_pairings_phase_check";

alter table "public"."whatsapp_web_pairings" add constraint "whatsapp_web_pairings_phone_number_check" CHECK ((phone_number ~ '^[1-9][0-9]{7,14}$'::text)) not valid;

alter table "public"."whatsapp_web_pairings" validate constraint "whatsapp_web_pairings_phone_number_check";

alter table "public"."whatsapp_web_pairings" add constraint "whatsapp_web_pairings_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE not valid;

alter table "public"."whatsapp_web_pairings" validate constraint "whatsapp_web_pairings_user_id_fkey";

set check_function_bodies = off;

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
      if r.phase not in ('starting','pairing','unknown') or r.expires_at<clock_timestamp() or not public.is_organization_active(r.organization_id) or not exists(select 1 from public.agents where organization_id=r.organization_id and user_id=r.user_id and not ai and extra->>'role'='owner' and coalesce(extra#>>'{invitation,status}','accepted')='accepted') then raise exception 'Pairing no longer authorized' using errcode='42501'; end if;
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
  if a.control_revision<>d.account_revision or a.logout_pending or not public.is_organization_active(a.organization_id) or not exists(select 1 from public.organizations_addresses where organization_id=a.organization_id and address=a.address and status='connected') then return false; end if;
  if not exists(select 1 from public.messages m join public.agents g on g.id=m.agent_id and g.organization_id=m.organization_id where m.id=p_message_id and m.status->>'pending' is not null and not g.ai and coalesce(g.extra#>>'{invitation,status}','accepted')='accepted' and g.extra->>'role' in ('owner','admin','supervisor','member','agent') and not exists(select 1 from public.contacts_addresses c where c.organization_id=m.organization_id and c.address=m.contact_address and c.status='blocked')) then return false; end if;
  update public.whatsapp_web_dispatches set phase='submitting',lease_until=clock_timestamp()+interval '2 minutes'
    where message_id=p_message_id and phase='prepared' and lease_until>clock_timestamp();
  return found;
end; $function$
;

CREATE OR REPLACE FUNCTION public.begin_whatsapp_web_pairing(p_organization_id uuid, p_user_id uuid, p_request_id uuid, p_phone_number text, p_method text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end; $function$
;

CREATE OR REPLACE FUNCTION public.cancel_whatsapp_web_pairing(p_organization_id uuid, p_user_id uuid, p_request_id uuid, p_phone_number text, p_method text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  if not public.is_organization_active(m.organization_id) or a.logout_pending or not exists(select 1 from public.organizations_addresses where organization_id=a.organization_id and address=a.address and status='connected') then raise exception 'Account disconnected or organization inactive'; end if;
  if not exists(select 1 from public.agents where id=m.agent_id and organization_id=m.organization_id and not ai and coalesce(extra#>>'{invitation,status}','accepted')='accepted' and extra->>'role' in ('owner','admin','supervisor','member','agent')) then raise exception 'Manual human sender required'; end if;
  if exists(select 1 from public.contacts_addresses where organization_id=m.organization_id and address=m.contact_address and status='blocked') then raise exception 'Contact blocked'; end if;
  insert into public.whatsapp_web_dispatches(message_id,organization_id,address,account_revision)
    values(m.id,m.organization_id,m.organization_address,a.control_revision)
    on conflict(message_id) do update set phase='prepared',lease_until=clock_timestamp()+interval '2 minutes',preparations=public.whatsapp_web_dispatches.preparations+1,account_revision=a.control_revision;
  return jsonb_build_object('message',to_jsonb(m),'phone_number',a.phone_number,'peer',substring(m.contact_address from length('whatsapp-web:')+1),'revision',a.control_revision);
end; $function$
;

CREATE OR REPLACE FUNCTION public.defer_whatsapp_web_dispatch(p_message_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end; $function$
;

CREATE OR REPLACE FUNCTION public.disconnect_whatsapp_web_account(p_organization_id uuid, p_address text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end; $function$
;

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
    incoming:=coalesce(item->>'sender_address','')<>'';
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

CREATE OR REPLACE FUNCTION public.recover_whatsapp_web_dispatches()
 RETURNS SETOF uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.whatsapp_web_dispatches;
begin
  for d in select * from public.whatsapp_web_dispatches where phase='submitting' and lease_until<clock_timestamp() for update skip locked limit 20 loop
    update public.whatsapp_web_dispatches set phase='uncertain' where message_id=d.message_id;
    update public.messages set status=jsonb_build_object('pending',null,'failed',now(),'errors',jsonb_build_array(jsonb_build_object('code',0,'title','Needs review','error_data',jsonb_build_object('details','Delivery outcome unknown. Check the phone before sending again.')))) where id=d.message_id and status->>'sent' is null;
  end loop;
  return query select message_id from public.whatsapp_web_dispatches where (phase='prepared' and lease_until<clock_timestamp()) or (phase='deferred' and next_attempt_at<=clock_timestamp()) order by created_at,message_id limit 20;
end; $function$
;

CREATE OR REPLACE FUNCTION public.get_platform_integration_availability(p_organization_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform public.require_platform_admin();
  if not exists (select 1 from public.organizations where id = p_organization_id) then
    raise exception using errcode = 'P0002', message = 'Organization not found'; end if;
  return jsonb_build_object('revision', coalesce((select revision from public.organization_integration_settings where organization_id = p_organization_id), 0),
    'integrations', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name,
      'enabled', coalesce(a.enabled,c.default_enabled), 'connected_count', coalesce(n.total,0)) order by c.id), '[]'::jsonb)
      from public.integration_catalogue c left join public.organization_integration_availability a
      on a.integration_id = c.id and a.organization_id = p_organization_id
      left join (select case when service::text='whatsapp-web' then 'whatsapp_web' else service::text end as integration_id, count(*) as total from public.organizations_addresses
        where organization_id = p_organization_id and status = 'connected' group by service) n on n.integration_id = c.id));
end;
$function$
;

grant delete on table "public"."whatsapp_web_accounts" to "service_role";

grant insert on table "public"."whatsapp_web_accounts" to "service_role";

grant references on table "public"."whatsapp_web_accounts" to "service_role";

grant select on table "public"."whatsapp_web_accounts" to "service_role";

grant trigger on table "public"."whatsapp_web_accounts" to "service_role";

grant truncate on table "public"."whatsapp_web_accounts" to "service_role";

grant update on table "public"."whatsapp_web_accounts" to "service_role";

grant delete on table "public"."whatsapp_web_dispatches" to "service_role";

grant insert on table "public"."whatsapp_web_dispatches" to "service_role";

grant references on table "public"."whatsapp_web_dispatches" to "service_role";

grant select on table "public"."whatsapp_web_dispatches" to "service_role";

grant trigger on table "public"."whatsapp_web_dispatches" to "service_role";

grant truncate on table "public"."whatsapp_web_dispatches" to "service_role";

grant update on table "public"."whatsapp_web_dispatches" to "service_role";

grant delete on table "public"."whatsapp_web_pairings" to "service_role";

grant insert on table "public"."whatsapp_web_pairings" to "service_role";

grant references on table "public"."whatsapp_web_pairings" to "service_role";

grant select on table "public"."whatsapp_web_pairings" to "service_role";

grant trigger on table "public"."whatsapp_web_pairings" to "service_role";

grant truncate on table "public"."whatsapp_web_pairings" to "service_role";

grant update on table "public"."whatsapp_web_pairings" to "service_role";

CREATE TRIGGER handle_incoming_message_to_agent AFTER INSERT ON public.messages FOR EACH ROW WHEN (((new.direction = 'incoming'::public.direction) AND ((new.service)::text <> 'whatsapp-web'::text) AND ((new.status ->> 'pending'::text) IS NOT NULL))) EXECUTE FUNCTION public.edge_function('/agent-client', 'post');

CREATE TRIGGER handle_mark_as_read_to_dispatcher AFTER UPDATE ON public.messages FOR EACH ROW WHEN (((new.direction = 'incoming'::public.direction) AND (new.service <> 'local'::public.service) AND (((old.status ->> 'read'::text) <> (new.status ->> 'read'::text)) OR ((old.status ->> 'typing'::text) <> (new.status ->> 'typing'::text)) OR (((new.service)::text = 'whatsapp-web'::text) AND (((old.status ->> 'read'::text) IS DISTINCT FROM (new.status ->> 'read'::text)) OR ((old.status ->> 'typing'::text) IS DISTINCT FROM (new.status ->> 'typing'::text))))) AND ((new.status ->> 'pending'::text) IS NOT NULL))) EXECUTE FUNCTION public.dispatcher_edge_function();

CREATE TRIGGER handle_message_to_media_preprocessor AFTER INSERT ON public.messages FOR EACH ROW WHEN ((((new.direction = 'outgoing'::public.direction) OR (new.direction = 'incoming'::public.direction)) AND ((new.status ->> 'pending'::text) IS NOT NULL) AND ((new.service)::text <> 'whatsapp-web'::text) AND ((new.content ->> 'type'::text) = 'file'::text))) EXECUTE FUNCTION public.edge_function('/media-preprocessor', 'post');

revoke all on public.whatsapp_web_pairings,public.whatsapp_web_accounts,public.whatsapp_web_dispatches from public,anon,authenticated;

grant all on public.whatsapp_web_pairings,public.whatsapp_web_accounts,public.whatsapp_web_dispatches to service_role;

revoke all on function public.begin_whatsapp_web_pairing(uuid,uuid,uuid,text,text),public.apply_whatsapp_web_session_event(uuid,uuid,text,text),public.disconnect_whatsapp_web_account(uuid,text),public.ingest_whatsapp_web_batch(uuid,jsonb),public.claim_whatsapp_web_dispatch(uuid),public.authorize_whatsapp_web_send(uuid),public.defer_whatsapp_web_dispatch(uuid),public.recover_whatsapp_web_dispatches() from public,anon,authenticated;

grant execute on function public.begin_whatsapp_web_pairing(uuid,uuid,uuid,text,text),public.apply_whatsapp_web_session_event(uuid,uuid,text,text),public.disconnect_whatsapp_web_account(uuid,text),public.ingest_whatsapp_web_batch(uuid,jsonb),public.claim_whatsapp_web_dispatch(uuid),public.authorize_whatsapp_web_send(uuid),public.defer_whatsapp_web_dispatch(uuid),public.recover_whatsapp_web_dispatches() to service_role;

revoke all on function public.cancel_whatsapp_web_pairing(uuid,uuid,uuid,text,text) from public,anon,authenticated;

grant execute on function public.cancel_whatsapp_web_pairing(uuid,uuid,uuid,text,text) to service_role;

insert into public.integration_catalogue(id,name,default_enabled) values ('whatsapp_web','WhatsApp Web',false) on conflict(id) do nothing;

-- Append this scheduling statement to the generated additive migration.
select cron.schedule('whatsapp-web-maintenance','30 seconds',
  $job$ select net.http_post(
    url:=(select decrypted_secret from vault.decrypted_secrets where name='edge_functions_url')||'/whatsapp-web-management/maintenance',
    headers:=jsonb_build_object('content-type','application/json','authorization','Bearer '||
      (select decrypted_secret from vault.decrypted_secrets where name='edge_functions_token')),
    body:='{}'::jsonb,timeout_milliseconds:=10000); $job$);

