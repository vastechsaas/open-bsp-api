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
update public.message_templates set components='[
 {"type":"HEADER","format":"IMAGE"},{"type":"BODY","text":"Order {{1}}"},
 {"type":"BUTTONS","buttons":[{"type":"URL","url":"https://example.org/order/{{1}}"},{"type":"QUICK_REPLY"}]}]'
 where id='10900000-0000-4000-8000-000000000001';
create temp table payload as select jsonb_build_object('1','123','_header','{"type":"image","id":"111"}'::text,
 '_buttons','{"0":{"type":"url","suffix":"order1"},"1":{"type":"quick_reply","payload":"reply"}}'::text) v;
select ok(not has_function_privilege('authenticated','public.api_media_preflight(uuid,text,text,text,text,uuid,text,text,jsonb)','execute'),'no browser preflight');
select is(pg_temp.submit('rich',v-'_header')->>'error','invalid_request','missing header') from payload;
select is(pg_temp.submit('rich',v||jsonb_build_object('_header','{"type":"video","id":"123"}'::text))->>'error','invalid_request','wrong header') from payload;
select is(pg_temp.submit('rich',v||jsonb_build_object('_buttons','{"0":{"type":"quick_reply"}}'::text))->>'error','invalid_request','wrong button') from payload;
select is(pg_temp.submit('rich',v-'_buttons')->>'error','invalid_request','missing buttons') from payload;
select is(public.api_media_preflight(id,client_id,revision::text||':0','rich','109000001',id,'en','+12025550101',v) ? 'token',
 true,'verified account preflight') from public.api_clients cross join payload where client_id='client1';
select is(public.api_media_preflight(id,client_id,revision::text||':0','rich','109000001',id,'en','+12025550101',v)->>'error',
 'forbidden','wrong merchant denied') from public.api_clients cross join payload where client_id='client2';
select is(pg_temp.submit('rich',v)->>'status','queued','media and buttons admitted') from payload;
select is(pg_temp.submit('rich',v)->>'status','queued','same event reused') from payload;
select is(pg_temp.submit('rich',v||jsonb_build_object('_header','{"type":"image","id":"222"}'::text))->>'error','event_conflict','changed attachment cannot replay') from payload;
select ok(not public.api_valid_parts('[{"type":"CAROUSEL"}]','{}'),'carousel deferred');
select is(public.api_claim_dispatch(public.api_lease_dispatch())->'variables',v,'worker receives validated parameters') from payload;
select * from finish();
rollback;
