create function public.issue_integration_secret(p_org uuid,p_name text default null,p_client uuid default null,p_revision uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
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
end $$;
revoke execute on function public.issue_integration_secret(uuid,text,uuid,uuid) from public,anon,service_role;
grant execute on function public.issue_integration_secret(uuid,text,uuid,uuid) to authenticated;

-- Bounded counters, no raw IPs, submitted secrets or tokens. Only Edge Functions may call.
create function public.template_token_guard(p_client text,p_ip_hash text,p_digest text default null,p_version text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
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
end $$;
revoke execute on function public.template_token_guard(text,text,text,text) from public,anon,authenticated;
grant execute on function public.template_token_guard(text,text,text,text) to service_role;
