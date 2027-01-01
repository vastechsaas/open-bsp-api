  create table "public"."api_clients" (
    "organization_id" uuid not null,
    "id" uuid not null default gen_random_uuid(),
    "issuer" text not null,
    "client_id" text not null,
    "scopes" text[] not null default '{}'::text[],
    "status" text not null default 'suspended'::text
      );


alter table "public"."api_clients" enable row level security;


  create table "public"."api_credit_ledger" (
    "id" uuid not null default gen_random_uuid(),
    "organization_id" uuid not null,
    "request_id" uuid,
    "entry_type" text not null,
    "amount" bigint not null,
    "created_at" timestamp with time zone not null default now()
      );


alter table "public"."api_credit_ledger" enable row level security;


  create table "public"."api_grants" (
    "organization_id" uuid not null,
    "api_client_id" uuid not null,
    "sender_address" text not null,
    "template_id" uuid not null
      );


alter table "public"."api_grants" enable row level security;


  create table "public"."api_limits" (
    "organization_id" uuid not null,
    "enabled" boolean not null default false,
    "accounting_timezone" text not null default 'UTC'::text,
    "daily_cap" integer not null default 0,
    "monthly_cap" integer not null default 0,
    "available_credits" bigint not null default 0,
    "reserved_credits" bigint not null default 0
      );


alter table "public"."api_limits" enable row level security;


  create table "public"."api_outbox" (
    "organization_id" uuid not null,
    "request_id" uuid not null,
    "state" text not null default 'pending'::text,
    "created_at" timestamp with time zone not null default now()
      );


alter table "public"."api_outbox" enable row level security;


  create table "public"."api_requests" (
    "organization_id" uuid not null,
    "id" uuid not null default gen_random_uuid(),
    "api_client_id" uuid not null,
    "event_id" text not null,
    "sender_address" text not null,
    "template_id" uuid not null,
    "language" text not null,
    "recipient" text not null,
    "variables" jsonb not null,
    "status" text not null default 'queued'::text,
    "created_at" timestamp with time zone not null default now()
      );


alter table "public"."api_requests" enable row level security;

CREATE UNIQUE INDEX api_clients_issuer_client_id_key ON public.api_clients USING btree (issuer, client_id);

CREATE UNIQUE INDEX api_clients_organization_id_id_key ON public.api_clients USING btree (organization_id, id);

CREATE UNIQUE INDEX api_clients_pkey ON public.api_clients USING btree (id);

CREATE INDEX api_credit_history ON public.api_credit_ledger USING btree (organization_id, created_at, id);

CREATE UNIQUE INDEX api_credit_ledger_pkey ON public.api_credit_ledger USING btree (id);

CREATE UNIQUE INDEX api_credit_ledger_request_id_entry_type_key ON public.api_credit_ledger USING btree (request_id, entry_type);

CREATE UNIQUE INDEX api_credit_terminal ON public.api_credit_ledger USING btree (request_id) WHERE (entry_type = ANY (ARRAY['release'::text, 'settle'::text]));

CREATE UNIQUE INDEX api_grants_pkey ON public.api_grants USING btree (organization_id, api_client_id, sender_address, template_id);

CREATE UNIQUE INDEX api_limits_pkey ON public.api_limits USING btree (organization_id);

CREATE INDEX api_outbox_pending ON public.api_outbox USING btree (created_at, request_id) WHERE (state = 'pending'::text);

CREATE UNIQUE INDEX api_outbox_pkey ON public.api_outbox USING btree (request_id);

CREATE UNIQUE INDEX api_requests_organization_id_event_id_key ON public.api_requests USING btree (organization_id, event_id);

CREATE UNIQUE INDEX api_requests_organization_id_id_key ON public.api_requests USING btree (organization_id, id);

CREATE INDEX api_requests_period ON public.api_requests USING btree (organization_id, created_at);

CREATE UNIQUE INDEX api_requests_pkey ON public.api_requests USING btree (id);

CREATE UNIQUE INDEX message_templates_api_binding ON public.message_templates USING btree (organization_id, id, organization_address);

alter table "public"."api_clients" add constraint "api_clients_pkey" PRIMARY KEY using index "api_clients_pkey";

alter table "public"."api_credit_ledger" add constraint "api_credit_ledger_pkey" PRIMARY KEY using index "api_credit_ledger_pkey";

alter table "public"."api_grants" add constraint "api_grants_pkey" PRIMARY KEY using index "api_grants_pkey";

alter table "public"."api_limits" add constraint "api_limits_pkey" PRIMARY KEY using index "api_limits_pkey";

alter table "public"."api_outbox" add constraint "api_outbox_pkey" PRIMARY KEY using index "api_outbox_pkey";

alter table "public"."api_requests" add constraint "api_requests_pkey" PRIMARY KEY using index "api_requests_pkey";

alter table "public"."api_clients" add constraint "api_clients_client_id_check" CHECK (((length(btrim(client_id)) >= 1) AND (length(btrim(client_id)) <= 255))) not valid;

alter table "public"."api_clients" validate constraint "api_clients_client_id_check";

alter table "public"."api_clients" add constraint "api_clients_issuer_check" CHECK ((issuer ~ '^https://[^[:space:]]+$'::text)) not valid;

alter table "public"."api_clients" validate constraint "api_clients_issuer_check";

alter table "public"."api_clients" add constraint "api_clients_issuer_client_id_key" UNIQUE using index "api_clients_issuer_client_id_key";

alter table "public"."api_clients" add constraint "api_clients_organization_id_fkey" FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE not valid;

alter table "public"."api_clients" validate constraint "api_clients_organization_id_fkey";

alter table "public"."api_clients" add constraint "api_clients_organization_id_id_key" UNIQUE using index "api_clients_organization_id_id_key";

alter table "public"."api_clients" add constraint "api_clients_scopes_check" CHECK (((scopes <@ ARRAY['templates:send'::text, 'messages:read'::text]) AND (array_position(scopes, NULL::text) IS NULL))) not valid;

alter table "public"."api_clients" validate constraint "api_clients_scopes_check";

alter table "public"."api_clients" add constraint "api_clients_status_check" CHECK ((status = ANY (ARRAY['active'::text, 'suspended'::text, 'revoked'::text]))) not valid;

alter table "public"."api_clients" validate constraint "api_clients_status_check";

alter table "public"."api_credit_ledger" add constraint "api_credit_ledger_amount_check" CHECK ((amount > 0)) not valid;

alter table "public"."api_credit_ledger" validate constraint "api_credit_ledger_amount_check";

alter table "public"."api_credit_ledger" add constraint "api_credit_ledger_check" CHECK (((entry_type = 'top_up'::text) = (request_id IS NULL))) not valid;

alter table "public"."api_credit_ledger" validate constraint "api_credit_ledger_check";

alter table "public"."api_credit_ledger" add constraint "api_credit_ledger_check1" CHECK (((entry_type = 'top_up'::text) OR (amount = 1))) not valid;

alter table "public"."api_credit_ledger" validate constraint "api_credit_ledger_check1";

alter table "public"."api_credit_ledger" add constraint "api_credit_ledger_entry_type_check" CHECK ((entry_type = ANY (ARRAY['top_up'::text, 'reserve'::text, 'release'::text, 'settle'::text]))) not valid;

alter table "public"."api_credit_ledger" validate constraint "api_credit_ledger_entry_type_check";

alter table "public"."api_credit_ledger" add constraint "api_credit_ledger_organization_id_fkey" FOREIGN KEY (organization_id) REFERENCES public.api_limits(organization_id) ON DELETE CASCADE not valid;

alter table "public"."api_credit_ledger" validate constraint "api_credit_ledger_organization_id_fkey";

alter table "public"."api_credit_ledger" add constraint "api_credit_ledger_organization_id_request_id_fkey" FOREIGN KEY (organization_id, request_id) REFERENCES public.api_requests(organization_id, id) ON DELETE CASCADE not valid;

alter table "public"."api_credit_ledger" validate constraint "api_credit_ledger_organization_id_request_id_fkey";

alter table "public"."api_credit_ledger" add constraint "api_credit_ledger_request_id_entry_type_key" UNIQUE using index "api_credit_ledger_request_id_entry_type_key";

alter table "public"."api_grants" add constraint "api_grants_organization_id_api_client_id_fkey" FOREIGN KEY (organization_id, api_client_id) REFERENCES public.api_clients(organization_id, id) ON DELETE CASCADE not valid;

alter table "public"."api_grants" validate constraint "api_grants_organization_id_api_client_id_fkey";

alter table "public"."api_grants" add constraint "api_grants_organization_id_template_id_sender_address_fkey" FOREIGN KEY (organization_id, template_id, sender_address) REFERENCES public.message_templates(organization_id, id, organization_address) ON DELETE CASCADE not valid;

alter table "public"."api_grants" validate constraint "api_grants_organization_id_template_id_sender_address_fkey";

alter table "public"."api_limits" add constraint "api_limits_available_credits_check" CHECK ((available_credits >= 0)) not valid;

alter table "public"."api_limits" validate constraint "api_limits_available_credits_check";

alter table "public"."api_limits" add constraint "api_limits_daily_cap_check" CHECK ((daily_cap >= 0)) not valid;

alter table "public"."api_limits" validate constraint "api_limits_daily_cap_check";

alter table "public"."api_limits" add constraint "api_limits_monthly_cap_check" CHECK ((monthly_cap >= 0)) not valid;

alter table "public"."api_limits" validate constraint "api_limits_monthly_cap_check";

alter table "public"."api_limits" add constraint "api_limits_organization_id_fkey" FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE not valid;

alter table "public"."api_limits" validate constraint "api_limits_organization_id_fkey";

alter table "public"."api_limits" add constraint "api_limits_reserved_credits_check" CHECK ((reserved_credits >= 0)) not valid;

alter table "public"."api_limits" validate constraint "api_limits_reserved_credits_check";

alter table "public"."api_outbox" add constraint "api_outbox_organization_id_request_id_fkey" FOREIGN KEY (organization_id, request_id) REFERENCES public.api_requests(organization_id, id) ON DELETE CASCADE not valid;

alter table "public"."api_outbox" validate constraint "api_outbox_organization_id_request_id_fkey";

alter table "public"."api_outbox" add constraint "api_outbox_state_check" CHECK ((state = ANY (ARRAY['pending'::text, 'held'::text, 'published'::text, 'dead'::text]))) not valid;

alter table "public"."api_outbox" validate constraint "api_outbox_state_check";

alter table "public"."api_requests" add constraint "api_requests_event_id_check" CHECK ((event_id ~ '^[A-Za-z0-9_.:-]{1,128}$'::text)) not valid;

alter table "public"."api_requests" validate constraint "api_requests_event_id_check";

alter table "public"."api_requests" add constraint "api_requests_organization_id_api_client_id_fkey" FOREIGN KEY (organization_id, api_client_id) REFERENCES public.api_clients(organization_id, id) not valid;

alter table "public"."api_requests" validate constraint "api_requests_organization_id_api_client_id_fkey";

alter table "public"."api_requests" add constraint "api_requests_organization_id_event_id_key" UNIQUE using index "api_requests_organization_id_event_id_key";

alter table "public"."api_requests" add constraint "api_requests_organization_id_fkey" FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE not valid;

alter table "public"."api_requests" validate constraint "api_requests_organization_id_fkey";

alter table "public"."api_requests" add constraint "api_requests_organization_id_id_key" UNIQUE using index "api_requests_organization_id_id_key";

alter table "public"."api_requests" add constraint "api_requests_recipient_check" CHECK ((recipient ~ '^[+][1-9][0-9]{6,14}$'::text)) not valid;

alter table "public"."api_requests" validate constraint "api_requests_recipient_check";

alter table "public"."api_requests" add constraint "api_requests_status_check" CHECK ((status = ANY (ARRAY['queued'::text, 'held'::text, 'accepted'::text, 'delivered'::text, 'failed'::text, 'uncertain'::text]))) not valid;

alter table "public"."api_requests" validate constraint "api_requests_status_check";

alter table "public"."api_requests" add constraint "api_requests_variables_check" CHECK ((jsonb_typeof(variables) = 'object'::text)) not valid;

alter table "public"."api_requests" validate constraint "api_requests_variables_check";

set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.api_credit_posted()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
$function$
;

CREATE OR REPLACE FUNCTION public.api_request_status(p_issuer text, p_client_id text, p_scopes text[], p_tracking_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
$function$
;

CREATE OR REPLACE FUNCTION public.api_reserve_template(p_issuer text, p_client_id text, p_scopes text[], p_event_id text, p_sender text, p_template_id uuid, p_language text, p_recipient text, p_variables jsonb, p_consent_verified boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
$function$
;

CREATE TRIGGER api_credit_posted AFTER INSERT ON public.api_credit_ledger FOR EACH ROW EXECUTE FUNCTION public.api_credit_posted();

-- Preserve the schema's deny-by-default ACLs, not Supabase default grants.
revoke all on public.api_limits from public,anon,authenticated,service_role;
revoke all on public.api_clients from public,anon,authenticated,service_role;
revoke all on public.api_grants from public,anon,authenticated,service_role;
revoke all on public.api_requests from public,anon,authenticated,service_role;
revoke all on public.api_outbox from public,anon,authenticated,service_role;
revoke all on public.api_credit_ledger from public,anon,authenticated,service_role;
revoke execute on function public.api_credit_posted() from public,anon,authenticated,service_role;
revoke execute on function public.api_request_status(text,text,text[],uuid) from public,anon,authenticated;
revoke execute on function public.api_reserve_template(text,text,text[],text,text,uuid,text,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.api_request_status(text,text,text[],uuid) to service_role;
grant execute on function public.api_reserve_template(text,text,text[],text,text,uuid,text,text,jsonb,boolean) to service_role;


