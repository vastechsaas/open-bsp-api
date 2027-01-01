set check_function_bodies = off;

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


