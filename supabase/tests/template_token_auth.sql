begin;
create extension if not exists pgtap with schema extensions;
set local search_path=extensions,public,auth;
select no_plan();
insert into auth.users(id,email) values('109aa000-0000-4000-8000-000000000001','admin109@example.invalid'),
('109aa000-0000-4000-8000-000000000002','owner109@example.invalid');
insert into public.platform_admins(user_id) values('109aa000-0000-4000-8000-000000000001');
insert into public.organizations(id,name) values
('109aa000-0000-4000-8000-000000000003','T109-admin-A'),('109aa000-0000-4000-8000-000000000004','T109-admin-B');
insert into public.agents(organization_id,user_id,name,ai,extra) values
('109aa000-0000-4000-8000-000000000003','109aa000-0000-4000-8000-000000000002','Owner',false,'{"role":"owner"}');
insert into public.api_limits(organization_id,enabled) values('109aa000-0000-4000-8000-000000000003',true);
set local role authenticated;
set local request.jwt.claim.sub='109aa000-0000-4000-8000-000000000002';
do $$
declare a uuid:='109aa000-0000-4000-8000-000000000003'; b uuid:='109aa000-0000-4000-8000-000000000004'; cred jsonb; rev uuid;
begin
 begin perform public.issue_integration_secret(b,'x'); raise exception 'cross tenant'; exception when insufficient_privilege then null; end;
 cred:=public.issue_integration_secret(a,'staging');
 perform set_config('test.cred',cred::text,true);
 begin perform public.template_token_guard('x','x'); raise exception 'browser guard'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$
declare a uuid:='109aa000-0000-4000-8000-000000000003'; cred jsonb:=current_setting('test.cred')::jsonb;
 cid text:=cred->>'client_id'; d text:=encode(sha256(convert_to(cred->>'client_secret','UTF8')),'hex'); ip text:=repeat('a',64);
 info jsonb; rev uuid; result jsonb;
begin
 info:=public.template_token_guard(cid,ip,d);
 if (info->>'org')::uuid is distinct from a then raise exception 'issue'; end if;
 if public.template_token_guard(cid,ip,p_version=>info->>'version')<>info then raise exception 'verify'; end if;
 select revision into rev from public.api_clients where id=cid::uuid;
 cred:=public.issue_integration_secret(a,null,cid::uuid,rev);
 if public.template_token_guard(cid,ip,d)<>'{}' or public.template_token_guard(cid,ip,p_version=>info->>'version')<>'{}' then raise exception 'old credential'; end if;
 d:=encode(sha256(convert_to(cred->>'client_secret','UTF8')),'hex');
 info:=public.template_token_guard(cid,ip,d);
 if not (info?'version') then raise exception 'rotation'; end if;
 select revision into rev from public.api_clients where id=cid::uuid;
 perform public.manage_integration(a,'suspend',cid::uuid,rev);
 if public.template_token_guard(cid,ip,p_version=>info->>'version')<>'{}' then raise exception 'suspend'; end if;
 for i in 1..18 loop result:=public.template_token_guard(cid,ip,d); end loop;
 if result<>'{"limited":true}' then raise exception 'throttle'; end if;
end $$;
select ok(not has_table_privilege('authenticated','public.api_secret_hashes','select'),'private hashes');
select ok(not has_function_privilege('anon','public.issue_integration_secret(uuid,text,uuid,uuid)','execute'),'anon denied');
select * from finish();
rollback;
