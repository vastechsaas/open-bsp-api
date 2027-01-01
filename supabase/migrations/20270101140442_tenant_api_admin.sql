  create table "public"."api_admin_events" (
    "request_id" uuid not null,
    "organization_id" uuid not null,
    "actor_id" uuid not null,
    "occurred_at" timestamp with time zone not null default now(),
    "action" text not null,
    "reason" text not null,
    "before_state" jsonb not null,
    "after_state" jsonb not null
      );


alter table "public"."api_admin_events" enable row level security;

alter table "public"."api_limits" add column "revision" uuid;

CREATE INDEX api_admin_events_org_time ON public.api_admin_events USING btree (organization_id, occurred_at DESC);

CREATE UNIQUE INDEX api_admin_events_pkey ON public.api_admin_events USING btree (request_id);

alter table "public"."api_admin_events" add constraint "api_admin_events_pkey" PRIMARY KEY using index "api_admin_events_pkey";

alter table "public"."api_admin_events" add constraint "api_admin_events_action_check" CHECK ((action = ANY (ARRAY['settings'::text, 'top_up'::text]))) not valid;

alter table "public"."api_admin_events" validate constraint "api_admin_events_action_check";

set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.list_platform_api_page(p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_search text DEFAULT NULL::text, p_organization_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(organization_id uuid, organization_name text, enabled boolean, daily_cap integer, monthly_cap integer, accounting_timezone text, available_credits bigint, reserved_credits bigint, revision uuid, daily_used bigint, monthly_used bigint, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  n integer := least(50,greatest(1,coalesce(p_page_size,10)));
begin
  perform public.require_platform_admin();
  return query
  with page as (
    select o.id,o.name,count(*) over() as total
    from public.organizations o
    where (p_organization_id is null or o.id=p_organization_id)
      and public.is_organization_active(o.id)
      and (nullif(btrim(p_search),'') is null or o.name ilike '%'||btrim(p_search)||'%')
    order by o.name,o.id limit n offset (greatest(1,p_page)::bigint-1)*n
  )
  select p.id,p.name,coalesce(l.enabled,false),coalesce(l.daily_cap,0),
    coalesce(l.monthly_cap,0),coalesce(l.accounting_timezone,'UTC'),
    coalesce(l.available_credits,0),coalesce(l.reserved_credits,0),l.revision,
    usage.today,usage.monthly,p.total
  from page p left join public.api_limits l on l.organization_id=p.id
  cross join lateral (
    select count(*) filter (where r.created_at>=date_trunc('day',now(),l.accounting_timezone)) today,
           count(*) monthly
    from public.api_requests r where r.organization_id=p.id
      and r.created_at>=date_trunc('month',now(),l.accounting_timezone)
  ) usage order by p.name,p.id;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.platform_api_change(p_organization_id uuid, p_request_id uuid, p_action text, p_reason text, p_revision uuid DEFAULT NULL::uuid, p_enabled boolean DEFAULT NULL::boolean, p_daily integer DEFAULT NULL::integer, p_monthly integer DEFAULT NULL::integer, p_timezone text DEFAULT NULL::text, p_amount integer DEFAULT NULL::integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  actor uuid := public.require_platform_admin();
  prior public.api_admin_events;
  old_limits public.api_limits;
  new_limits public.api_limits;
begin
  if p_request_id is null or nullif(btrim(p_reason),'') is null or length(p_reason)>300
    or p_action is null or p_action not in ('settings','top_up') then
    raise exception 'invalid_change';
  end if;
  if p_action='settings' and (p_enabled is null or p_daily is null or p_monthly is null
    or least(p_daily,p_monthly)<0 or not exists (
      select 1 from pg_catalog.pg_timezone_names where name=p_timezone
    )) then raise exception 'invalid_limits'; end if;
  if p_action='top_up' and (p_amount is null or p_amount<=0) then
    raise exception 'invalid_amount';
  end if;
  perform 1 from public.organization_lifecycle where organization_id=p_organization_id
    and status='active' for share;
  if not found then raise exception 'organization_inactive'; end if;
  insert into public.api_limits(organization_id) values(p_organization_id) on conflict do nothing;
  select * into strict old_limits from public.api_limits where organization_id=p_organization_id for update;
  select * into prior from public.api_admin_events where request_id=p_request_id;
  if found then
    if prior.organization_id=p_organization_id and prior.actor_id=actor
      and prior.action=p_action and prior.reason=btrim(p_reason)
      and ((p_action='top_up' and (prior.after_state->>'available_credits')::bigint-
          (prior.before_state->>'available_credits')::bigint=p_amount)
        or (p_action='settings' and prior.after_state @> jsonb_build_object(
          'enabled',p_enabled,'daily_cap',p_daily,'monthly_cap',p_monthly,'accounting_timezone',p_timezone)))
    then return; end if;
    raise exception 'request_conflict';
  end if;

  if p_action='top_up' then
    insert into public.api_credit_ledger(id,organization_id,entry_type,amount)
      values(p_request_id,p_organization_id,'top_up',p_amount);
  else
    if old_limits.revision is distinct from p_revision then raise exception 'stale_settings'; end if;
    update public.api_limits set enabled=p_enabled,daily_cap=p_daily,monthly_cap=p_monthly,
      accounting_timezone=p_timezone,revision=p_request_id where organization_id=p_organization_id;
    if not p_enabled then
      update public.api_outbox set state='held' where organization_id=p_organization_id and state='pending';
      update public.api_requests r set status='held' where organization_id=p_organization_id
        and status='queued' and exists (select 1 from public.api_outbox b where b.request_id=r.id and b.state='held');
    end if;
  end if;
  select * into strict new_limits from public.api_limits where organization_id=p_organization_id;
  insert into public.api_admin_events(request_id,organization_id,actor_id,action,reason,before_state,after_state)
  values(p_request_id,p_organization_id,actor,p_action,btrim(p_reason),to_jsonb(old_limits),to_jsonb(new_limits));
end;
$function$
;

revoke all on public.api_admin_events from public, anon, authenticated, service_role;
revoke execute on function public.list_platform_api_page(integer,integer,text,uuid) from public,anon,service_role;
revoke execute on function public.platform_api_change(uuid,uuid,text,text,uuid,boolean,integer,integer,text,integer) from public,anon,service_role;
grant execute on function public.list_platform_api_page(integer,integer,text,uuid) to authenticated;
grant execute on function public.platform_api_change(uuid,uuid,text,text,uuid,boolean,integer,integer,text,integer) to authenticated;


