begin;
create extension if not exists pgtap with schema extensions;
set local search_path=extensions,public;
select no_plan();
insert into public.organizations(id,name)
select ('10900000-0000-4000-8000-00000000000'||i)::uuid,'T109 demo '||i from generate_series(1,2) i;
insert into public.organizations_addresses(organization_id,address,service,status)
select id,'10900000'||right(id::text,1),'whatsapp','connected'
from public.organizations where id::text like '10900000-0000-4000-8000-00000000000%';
insert into public.message_templates(organization_id,id,organization_address,name,language,status,external_id,category)
select organization_id,organization_id,address,'invoice','en','approved',address,'utility'
from public.organizations_addresses where address in ('109000001','109000002') and organization_id::text like '10900000-%';
insert into public.api_limits(organization_id,daily_cap,monthly_cap,accounting_timezone)
select id,2,3,'Asia/Karachi' from public.organizations where id::text like '10900000-0000-4000-8000-00000000000%';
insert into public.api_clients(organization_id,id,issuer,client_id,scopes,status)
select organization_id,organization_id,'https://template-api.internal','client'||right(organization_id::text,1),
  '{templates:send,messages:read}','active' from public.api_limits where organization_id::text like '10900000-%';
insert into public.api_grants(organization_id,api_client_id,sender_address,template_id)
select organization_id,organization_id,organization_address,id from public.message_templates
where id=organization_id and organization_id::text like '10900000-%';
insert into public.api_credit_ledger(organization_id,entry_type,amount)
select organization_id,'top_up',1 from public.api_limits where organization_id::text like '10900000-%';

update public.api_limits set enabled=true where organization_id::text like '10900000-%';
insert into public.api_secret_hashes select id,repeat('a',64) from public.api_clients where id::text like '10900000-%';
update public.message_templates set components='[{"type":"BODY","text":"Invoice {{1}}"}]' where id::text like '10900000-%';
create function pg_temp.submit(ev text,v jsonb default '{"1":"123"}',ver text default null)
returns jsonb language sql as $$
 select public.api_submit(client_id,id,coalesce(ver,revision::text||':0'),ev,'109000001',id,'en','+12025550101',v)
 from public.api_clients where id='10900000-0000-4000-8000-000000000001'
$$;
create function pg_temp.consent(allow_it boolean,ts timestamptz default now()) returns boolean language sql as $$
 select public.api_record_consent('10900000-0000-4000-8000-000000000001','109000001',
 '10900000-0000-4000-8000-000000000001','+12025550101',allow_it,'fixture',ts)
$$;
select ok(not has_function_privilege('authenticated','public.api_lease_dispatch()','execute'),'no browser lease');
select is(pg_temp.submit('test')->>'error','forbidden','no consent');
select ok(pg_temp.consent(true),'opt in');
select is(pg_temp.submit('test','{}')->>'error','invalid_request','missing variable');
select is(pg_temp.submit('test',ver=>'stale')->>'error','invalid_token','stale token');
select is(pg_temp.submit('test')->>'status','queued','queued with consent');
create temp table work as select public.api_lease_dispatch() id;
select ok(public.api_lease_dispatch() is null,'no second lease');
select ok(pg_temp.consent(false),'opt out wins');
select ok(not pg_temp.consent(true,now()-interval '1 minute'),'older consent ignored');
select ok(public.api_claim_dispatch(id) is null,'cancel before sending') from work;
select is(pg_temp.submit('test')->>'status','failed','cancelled and refunded');
select ok(pg_temp.consent(true,clock_timestamp()),'fresh opt in');
select is(pg_temp.submit('test2')->>'status','queued','credit reused');
update work set id=public.api_lease_dispatch();
select is(public.api_claim_dispatch(id)->>'name','invoice','claimer gets approved payload') from work;
select ok(public.api_claim_dispatch(id) is null,'no second send') from work;
select is(public.api_receive_status('10900000-0000-4000-8000-000000000001','109000001',id,'mid','read'),
 'delivered','early receipt binds and settles') from work;
select is(public.api_dispatch_result('10900000-0000-4000-8000-000000000001',id,'109000001','accepted','mid'),
 'delivered','late response cannot regress') from work;
select * from finish();
rollback;
