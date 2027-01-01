create function public.api_manager(p_org uuid) returns boolean
language sql stable security definer set search_path='' as $$
 select public.is_organization_active(p_org) and (public.is_platform_admin() or exists (
 select from public.agents a where a.organization_id=p_org and a.user_id=auth.uid()
 and not a.ai and a.extra->>'role'='owner'
 and (a.extra->'invitation' is null or a.extra->'invitation'->>'status'='accepted')))
$$;
revoke execute on function public.api_manager(uuid) from public,anon,authenticated,service_role;

create function public.list_integrations_page(p_organization_id uuid,p_page integer default 1,p_page_size integer default 10,p_search text default null,p_client uuid default null)
returns table(item jsonb,total_count bigint)
language plpgsql stable security definer set search_path='' as $$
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
end $$;
revoke execute on function public.list_integrations_page(uuid,integer,integer,text,uuid) from public,anon,service_role;
grant execute on function public.list_integrations_page(uuid,integer,integer,text,uuid) to authenticated;

create function public.manage_integration(p_org uuid,p_action text,p_client uuid default null,p_revision uuid default null,p_name text default null,p_modulus text default null)
returns uuid language plpgsql security definer set search_path='' as $$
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
end $$;
revoke execute on function public.manage_integration(uuid,text,uuid,uuid,text,text) from public,anon,service_role;
grant execute on function public.manage_integration(uuid,text,uuid,uuid,text,text) to authenticated;
