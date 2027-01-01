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
declare
 a uuid:='109aa000-0000-4000-8000-000000000003';
 b uuid:='109aa000-0000-4000-8000-000000000004';
 c uuid; rev uuid;
begin
 begin perform public.list_integrations_page(b); raise exception 'cross tenant'; exception when insufficient_privilege then null; end;
 c:=public.manage_integration(a,'create',p_name=>'Fixture',p_modulus=>repeat('g',341)||'Q');
 select (item->>'revision')::uuid into strict rev from public.list_integrations_page(a);
 begin perform public.manage_integration(b,'revoke',c,rev); raise exception 'cross write'; exception when insufficient_privilege then null; end;
 perform public.manage_integration(a,'rotate',c,rev,p_modulus=>repeat('h',341)||'Q');
 select (item->>'revision')::uuid into strict rev from public.list_integrations_page(a);
 perform set_config('request.jwt.claim.sub','109aa000-0000-4000-8000-000000000001',true);
 perform public.manage_integration(a,'suspend',c,rev);
 select (item->>'revision')::uuid into strict rev from public.list_integrations_page(a);
 perform set_config('request.jwt.claim.sub','109aa000-0000-4000-8000-000000000002',true);
 begin perform public.manage_integration(a,'release_hold',c,rev); raise exception 'override'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub','109aa000-0000-4000-8000-000000000001',true);
 perform public.manage_integration(a,'release_hold',c,rev);
 select (item->>'revision')::uuid into strict rev from public.list_integrations_page(a);
 perform set_config('request.jwt.claim.sub','109aa000-0000-4000-8000-000000000002',true);
 perform public.manage_integration(a,'revoke',c,rev);
 if (select count(*) from public.list_integrations_page(a,p_client=>c))<>5 then raise exception 'logs'; end if;
end $$;
reset role;
select is(count(*),2::bigint,'both keys retired') from public.api_registration_keys where organization_id='109aa000-0000-4000-8000-000000000003' and retired_at is not null;
select is(status,'revoked','revoked') from public.api_clients where organization_id='109aa000-0000-4000-8000-000000000003';
select * from finish();
rollback;
