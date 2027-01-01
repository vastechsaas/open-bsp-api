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
insert into public.api_clients(organization_id,id,issuer,client_id,display_name) values
('109aa000-0000-4000-8000-000000000003','109aa000-0000-4000-8000-000000000005','https://fixture.invalid','a','Demo POS');
insert into public.api_requests(organization_id,api_client_id,event_id,sender_address,template_id,language,recipient,variables)
select '109aa000-0000-4000-8000-000000000003','109aa000-0000-4000-8000-000000000005',n::text,'test',gen_random_uuid(),'en','+12025550101','{}' from generate_series(1,52)n;
set local role authenticated;
set local request.jwt.claim.sub='109aa000-0000-4000-8000-000000000002';
select ok(public.developer_api_enabled('109aa000-0000-4000-8000-000000000003'),'owner');
select is((select daily_used from public.developer_api_usage('109aa000-0000-4000-8000-000000000003')),52::bigint,'current usage');
select is(count(*),50::bigint,'page cap') from public.list_developer_messages_page('109aa000-0000-4000-8000-000000000003',1,100);
select is(count(*),2::bigint,'filtered second page') from public.list_developer_messages_page('109aa000-0000-4000-8000-000000000003',2,50,'pos') where total_count=52;
select is(count(*),0::bigint,'unmatched') from public.list_developer_messages_page('109aa000-0000-4000-8000-000000000003',1,10,'none');
select throws_ok($$select * from public.developer_api_usage('109aa000-0000-4000-8000-000000000004')$$,'42501',null,'cross tenant denied');
reset role;
update public.api_limits set enabled=false where organization_id='109aa000-0000-4000-8000-000000000003';
set local role authenticated;
select throws_ok($$select * from public.list_developer_messages_page('109aa000-0000-4000-8000-000000000003')$$,'42501',null,'disabled denied');
select * from finish();
rollback;
