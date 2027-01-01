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
create function pg_temp.add_units(n integer) returns void language sql as $$
 select public.platform_api_change('109aa000-0000-4000-8000-000000000003','109aa000-0000-4000-8000-000000000005','top_up','test',p_amount=>n)
$$;
set local role authenticated;
set local request.jwt.claim.sub='109aa000-0000-4000-8000-000000000002';
select throws_ok('select pg_temp.add_units(10)','42501',null,'owner denied');
select throws_ok('select * from public.list_platform_api_page()','42501',null,'owner cannot list');
set local request.jwt.claim.sub='109aa000-0000-4000-8000-000000000001';
select is((select total_count from public.list_platform_api_page(1,1,'T109-admin-')),2::bigint,'filtered totals');
select throws_ok('select pg_temp.add_units(-1)','P0001','invalid_amount','negative rejected');
select pg_temp.add_units(10);
select pg_temp.add_units(10);
select throws_ok('select pg_temp.add_units(20)','P0001','request_conflict','replay conflict');
select is(available_credits,10::bigint,'single credit') from public.list_platform_api_page(1,10,'T109-admin-A');
select is(enabled,false,'top-up never enables') from public.list_platform_api_page(1,10,'T109-admin-A');
select public.platform_api_change('109aa000-0000-4000-8000-000000000003',gen_random_uuid(),'settings','test',null,true,3,50,'Asia/Karachi');
select throws_ok($$select public.platform_api_change('109aa000-0000-4000-8000-000000000003',gen_random_uuid(),'settings','test',null,false,0,0,'UTC')$$,'P0001','stale_settings','stale update denied');
select is(daily_cap,3,'cap saved') from public.list_platform_api_page(1,10,'T109-admin-A');
select is(available_credits,0::bigint,'tenant B untouched') from public.list_platform_api_page(1,10,'T109-admin-B');
reset role;
select is(count(*),2::bigint,'one audit event per change') from public.api_admin_events where organization_id='109aa000-0000-4000-8000-000000000003';
select ok(not has_function_privilege('service_role',oid,'execute') and not has_function_privilege('anon',oid,'execute'),'no anonymous or machine access') from pg_proc where proname in ('list_platform_api_page','platform_api_change');
insert into public.api_clients(organization_id,id,issuer,client_id,status)
 values('109aa000-0000-4000-8000-000000000003','109aa000-0000-4000-8000-000000000006','https://mock.invalid','pos','suspended');
insert into public.api_requests(organization_id,id,api_client_id,event_id,sender_address,template_id,language,recipient,variables)
 values('109aa000-0000-4000-8000-000000000003','109aa000-0000-4000-8000-000000000007','109aa000-0000-4000-8000-000000000006','test','test',gen_random_uuid(),'en','+12025550101','{}');
insert into public.api_outbox(organization_id,request_id)
 values('109aa000-0000-4000-8000-000000000003','109aa000-0000-4000-8000-000000000007');
set local role authenticated;
select public.platform_api_change(organization_id,gen_random_uuid(),'settings','pause',revision,false,daily_cap,monthly_cap,accounting_timezone)
 from public.list_platform_api_page(1,10,'T109-admin-A');
select public.platform_api_change(organization_id,gen_random_uuid(),'settings','enable',revision,true,daily_cap,monthly_cap,accounting_timezone)
 from public.list_platform_api_page(1,10,'T109-admin-A');
reset role;
select is(state,'held','pending job stays held') from public.api_outbox where request_id='109aa000-0000-4000-8000-000000000007';
select is(status,'held','request status reflects hold') from public.api_requests where id='109aa000-0000-4000-8000-000000000007';
select is(status,'suspended','suspension preserved') from public.api_clients where id='109aa000-0000-4000-8000-000000000006';
select * from finish();
rollback;
