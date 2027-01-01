create table "public"."api_auth_windows" (
    "bucket" text not null,
    "window_start" timestamp with time zone not null,
    "attempts" integer not null,
    "successes" integer not null default 0
      );


alter table "public"."api_auth_windows" enable row level security;


  create table "public"."api_secret_hashes" (
    "client" uuid not null,
    "digest" text not null
      );


alter table "public"."api_secret_hashes" enable row level security;

CREATE INDEX api_auth_expiry ON public.api_auth_windows USING btree (window_start);

CREATE UNIQUE INDEX api_auth_windows_pkey ON public.api_auth_windows USING btree (bucket);

CREATE UNIQUE INDEX api_secret_hashes_pkey ON public.api_secret_hashes USING btree (client);

alter table "public"."api_auth_windows" add constraint "api_auth_windows_pkey" PRIMARY KEY using index "api_auth_windows_pkey";

alter table "public"."api_secret_hashes" add constraint "api_secret_hashes_pkey" PRIMARY KEY using index "api_secret_hashes_pkey";

alter table "public"."api_secret_hashes" add constraint "api_secret_hashes_client_fkey" FOREIGN KEY (client) REFERENCES public.api_clients(id) ON DELETE CASCADE not valid;

alter table "public"."api_secret_hashes" validate constraint "api_secret_hashes_client_fkey";

alter table "public"."api_secret_hashes" add constraint "api_secret_hashes_digest_check" CHECK ((length(digest) = 64)) not valid;

alter table "public"."api_secret_hashes" validate constraint "api_secret_hashes_digest_check";

set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.issue_integration_secret(p_org uuid, p_name text DEFAULT NULL::text, p_client uuid DEFAULT NULL::uuid, p_revision uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.api_clients; secret text; cid uuid:=gen_random_uuid();
begin
 if public.api_manager(p_org) is not true then raise insufficient_privilege; end if;
 if p_client is null then
   if coalesce(length(trim(p_name)),0) not between 1 and 80 then raise exception 'invalid_name'; end if;
   insert into public.api_clients(id,organization_id,client_id,issuer,display_name,scopes)
    values(cid,p_org,cid::text,'https://template-api.internal',trim(p_name),array['templates:send']) returning * into c;
 else
   select * into c from public.api_clients where id=p_client and organization_id=p_org
    and issuer='https://template-api.internal' and status<>'revoked' and not admin_hold and revision=p_revision for update;
   if not found then raise exception 'unavailable'; end if;
 end if;
 if not exists(select from public.api_limits where organization_id=p_org and enabled for share) then raise exception 'api_disabled'; end if;
 secret:=encode(extensions.gen_random_bytes(32),'hex');
 insert into public.api_secret_hashes(client,digest) values(c.id,encode(sha256(convert_to(secret,'UTF8')),'hex'))
 on conflict(client) do update set digest=excluded.digest;
 update public.api_clients set status='active',revision=gen_random_uuid() where id=c.id;
 insert into public.api_integration_events(organization_id,client,actor,action)
 values(p_org,c.id,auth.uid(),case when p_client is null then 'secret_create' else 'secret_rotate' end);
 return jsonb_build_object('client_id',c.client_id,'client_secret',secret);
end $function$
;

CREATE OR REPLACE FUNCTION public.template_token_guard(p_client text, p_ip_hash text, p_digest text DEFAULT NULL::text, p_version text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare b text; n int; profile jsonb; stamp timestamptz:=date_trunc('minute',clock_timestamp());
begin
 if p_ip_hash is null or p_ip_hash !~ '^[a-f0-9]{64}$' or p_client is null or length(p_client)>64 then return '{}'::jsonb; end if;
 if p_digest is not null then
   foreach b in array array['ip:'||p_ip_hash,'client:'||p_client] loop
    insert into public.api_auth_windows as w(bucket,window_start,attempts) values(b,stamp,1)
    on conflict(bucket) do update set window_start=stamp,
     attempts=case when w.window_start=stamp then w.attempts+1 else 1 end,
     successes=case when w.window_start=stamp then w.successes else 0 end
    returning attempts into n;
    if n>(case when left(b,3)='ip:' then 120 else 20 end) then return '{"limited":true}'; end if;
   end loop;
   delete from public.api_auth_windows where bucket in (select bucket from public.api_auth_windows where window_start<stamp-interval '1 day' order by window_start,bucket limit 25);
 end if;
 select jsonb_build_object('org',c.organization_id,'version',c.revision::text||':'||coalesce(l.revision::text,'0'))
 into profile from public.api_clients c join public.api_limits l using(organization_id)
 join public.api_secret_hashes h on h.client=c.id
 where c.client_id=p_client and c.issuer='https://template-api.internal' and c.status='active' and not c.admin_hold
 and l.enabled and public.is_organization_active(c.organization_id) and 'templates:send'=any(c.scopes)
 and case when p_digest is not null then h.digest=p_digest else p_version=c.revision::text||':'||coalesce(l.revision::text,'0') end;
 if profile is not null and p_digest is not null then
   update public.api_auth_windows set successes=successes+1 where bucket='client:'||p_client;
 end if;
 return coalesce(profile,'{}'::jsonb);
end $function$
;

CREATE OR REPLACE FUNCTION public.list_integrations_page(p_organization_id uuid, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_search text DEFAULT NULL::text, p_client uuid DEFAULT NULL::uuid)
 RETURNS TABLE(item jsonb, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n int:=least(50,greatest(1,coalesce(p_page_size,10)));
begin
 if public.api_manager(p_organization_id) is not true then raise insufficient_privilege; end if;
 if p_client is not null then
   return query select jsonb_build_object('id',e.id,'action',e.action,'time',e.occurred_at,'actor',e.actor,'key',e.key_id),count(*) over()
   from public.api_integration_events e where e.organization_id=p_organization_id and e.client=p_client
   order by e.occurred_at desc,e.id limit n offset (greatest(1,p_page)::bigint-1)*n;
 else
   return query with page as (
    select c.*,count(*) over() as total from public.api_clients c where c.organization_id=p_organization_id
    and (nullif(trim(p_search),'') is null or c.display_name ilike '%'||trim(p_search)||'%' or c.client_id=p_search)
    order by c.display_name,c.id limit n offset (greatest(1,p_page)::bigint-1)*n
   )
   select jsonb_build_object('id',c.id,'name',coalesce(c.display_name,c.client_id),'client',c.client_id,
   'secret',c.issuer='https://template-api.internal','status',c.status,'hold',c.admin_hold,'revision',c.revision,'key',k.id,'requests',u.used,'last',u.last_used,
   'enabled',coalesce(l.enabled,false),'admin',public.is_platform_admin()),c.total from page c
   left join public.api_registration_keys k on k.client=c.id and k.retired_at is null
   left join public.api_limits l on l.organization_id=c.organization_id
   cross join lateral (select count(*) used,max(r.created_at) last_used from public.api_requests r
     where r.organization_id=c.organization_id and r.api_client_id=c.id) u order by c.display_name,c.id;
 end if;
end $function$
;

CREATE OR REPLACE FUNCTION public.manage_integration(p_org uuid, p_action text, p_client uuid DEFAULT NULL::uuid, p_revision uuid DEFAULT NULL::uuid, p_name text DEFAULT NULL::text, p_modulus text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.api_clients; admin boolean:=public.is_platform_admin(); kid uuid; new_id uuid:=gen_random_uuid();
begin
 if public.api_manager(p_org) is not true then raise insufficient_privilege; end if;
 if p_action in ('create','rotate') then
  if p_modulus is null or p_modulus !~ '^[g-z0-9_-][A-Za-z0-9_-]{170}[A-Za-z0-9_-]{170}[Qw]$'
    then raise exception 'expected RSA-2048 modulus'; end if;
 end if;
 if p_action='create' then
  if coalesce(length(trim(p_name)),0) not between 1 and 80 then raise exception 'invalid name'; end if;
  insert into public.api_clients(organization_id,id,issuer,client_id,display_name)
   values(p_org,new_id,'https://pending.invalid',new_id::text,trim(p_name)) returning * into c;
 else
  select * into c from public.api_clients where organization_id=p_org and id=p_client for update;
  if not found or c.revision is distinct from p_revision or c.status='revoked' then raise exception 'unavailable'; end if;
  if not admin and (c.admin_hold or p_action='release_hold') then raise insufficient_privilege; end if;
  if p_action='rotate' and c.issuer='https://template-api.internal' then raise exception 'wrong_method'; end if;
  if p_action is null or p_action not in ('rotate','suspend','revoke','release_hold') then raise exception 'invalid action'; end if;
  if p_action='release_hold' and not c.admin_hold then raise exception 'no hold'; end if;
 end if;
 if p_action in ('create','rotate') and not exists(select from public.api_limits where organization_id=p_org and enabled for share)
 then raise exception 'api_disabled'; end if;
 if p_action in ('rotate','revoke') then
  update public.api_registration_keys set retired_at=now() where client=c.id and retired_at is null returning id into kid;
 end if;
 if p_action in ('create','rotate') then
  insert into public.api_registration_keys(organization_id,client,modulus) values(p_org,c.id,p_modulus) returning id into kid;
 end if;
 update public.api_clients set status=case when p_action='revoke' then 'revoked' else 'suspended' end,
 admin_hold=case when p_action='release_hold' then false when admin and p_action='suspend' then true else admin_hold end,
 revision=gen_random_uuid() where id=c.id;
 update public.api_outbox o set state='held' from public.api_requests r where r.organization_id=p_org and r.api_client_id=c.id
 and o.request_id=r.id and o.state='pending';
 update public.api_requests set status='held' where organization_id=p_org and api_client_id=c.id and status='queued';
 insert into public.api_integration_events(organization_id,client,actor,action,key_id) values(p_org,c.id,auth.uid(),p_action,kid);
 return c.id;
end $function$
;
revoke all on public.api_secret_hashes, public.api_auth_windows from public, anon, authenticated, service_role;
revoke execute on function public.issue_integration_secret(uuid,text,uuid,uuid) from public,anon,service_role;
grant execute on function public.issue_integration_secret(uuid,text,uuid,uuid) to authenticated;
revoke execute on function public.template_token_guard(text,text,text,text) from public,anon,authenticated;
grant execute on function public.template_token_guard(text,text,text,text) to service_role;


