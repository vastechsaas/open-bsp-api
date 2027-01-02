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
select organization_id,organization_id,'https://test.invalid','client'||right(organization_id::text,1),
  '{templates:send,messages:read}','active' from public.api_limits where organization_id::text like '10900000-%';
insert into public.api_grants(organization_id,api_client_id,sender_address,template_id)
select organization_id,organization_id,organization_address,id from public.message_templates
where id=organization_id and organization_id::text like '10900000-%';
insert into public.api_credit_ledger(organization_id,entry_type,amount)
select organization_id,'top_up',1 from public.api_limits where organization_id::text like '10900000-%';
create function pg_temp.reserve(i int,ev text default 'INV-1',recipient text default '+12025550101',
  client text default null, consent boolean default true, scopes text[] default '{templates:send}')
returns jsonb language sql as $$
  select public.api_reserve_template('https://test.invalid',coalesce(client,'client'||i),scopes,ev,
    '10900000'||i,('10900000-0000-4000-8000-00000000000'||i)::uuid,'en',recipient,'{"invoice":"1"}',consent)
$$;

select ok(not exists (
  select 1 from pg_class t cross join (values ('anon'),('authenticated'),('service_role')) r(role_name)
  where t.relnamespace='public'::regnamespace and t.relname in
    ('api_clients','api_grants','api_requests','api_limits','api_outbox','api_credit_ledger')
  and (not t.relrowsecurity or has_table_privilege(r.role_name,t.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE'))
),'RLS on all API tables; no direct access');
select ok(not exists (
  select 1 from pg_proc p where p.pronamespace='public'::regnamespace and proname in
  ('api_reserve_template','api_request_status') and
   (has_function_privilege('authenticated',p.oid,'execute') or has_function_privilege('anon',p.oid,'execute'))
),'machine operations unavailable to browser roles');
select is(pg_temp.reserve(1)->>'error','forbidden','disabled by default');
update public.api_limits set enabled=true where organization_id::text like '10900000-%';
select throws_ok($$insert into public.api_grants values
 ('10900000-0000-4000-8000-000000000001','10900000-0000-4000-8000-000000000001',
 '109000002','10900000-0000-4000-8000-000000000002')$$,'23503',null,'cross-tenant template FK');
set local role service_role;
select is(pg_temp.reserve(1,client=>'client2')->>'error','forbidden','another merchant cannot send');
select is(pg_temp.reserve(1,consent=>false)->>'error','forbidden','consent must be verified');
select is(pg_temp.reserve(1,scopes=>'{messages:read}')->>'error','forbidden','status scope cannot send');
select is(pg_temp.reserve(1,recipient=>'bad')->>'error','invalid_request','malformed number');
create temp table accepted as select pg_temp.reserve(1) as result;
select is((select result->>'status' from accepted),'queued','valid request queued');
select is(pg_temp.reserve(1),(select result from accepted),'retry returns same ID even at zero credits');
select is(pg_temp.reserve(1,recipient=>'+12025550102')->>'error','event_conflict','conflicting reuse');
select is(pg_temp.reserve(1,'INV-2')->>'error','insufficient_credits','balance cannot go negative');
select is(pg_temp.reserve(2)->>'status','queued','same event in another organization');
select is(public.api_request_status('https://test.invalid','client2','{messages:read}',
 (result->>'tracking_id')::uuid)->>'error','not_found','cross-tenant reads invisible') from accepted;
select is(public.api_request_status('https://test.invalid','client1','{templates:send}',
 (result->>'tracking_id')::uuid)->>'error','not_found','send scope cannot read') from accepted;
select is(public.api_request_status('https://test.invalid','client1','{messages:read}',
 (result->>'tracking_id')::uuid),result,'own status returned') from accepted;
reset role;
select is(count(*),2::bigint,'exactly two jobs') from public.api_outbox where organization_id::text like '10900000-%';
select is(count(*),2::bigint,'exactly two reservations') from public.api_credit_ledger
where organization_id::text like '10900000-%' and entry_type='reserve';
select is(count(*),2::bigint,'both balances reconcile') from public.api_limits
where organization_id::text like '10900000-%' and available_credits=0 and reserved_credits=1;
insert into public.api_credit_ledger(organization_id,entry_type,amount)
values ('10900000-0000-4000-8000-000000000001','top_up',5);
select is(pg_temp.reserve(1,'INV-2')->>'status','queued','another request after funding');
select is(pg_temp.reserve(1,'INV-3')->>'error','limit_exceeded','daily cap');
update public.api_limits set daily_cap=4,monthly_cap=2 where organization_id='10900000-0000-4000-8000-000000000001';
select is(pg_temp.reserve(1,'INV-3')->>'error','limit_exceeded','monthly cap');
update public.api_clients set status='suspended' where id='10900000-0000-4000-8000-000000000001';
select is(pg_temp.reserve(1)->>'error','forbidden','suspension blocks existing clients');
select is(pg_temp.reserve(2)->>'status','queued','other tenant can still retry');
update public.api_clients set status='active' where id='10900000-0000-4000-8000-000000000001';
update public.message_templates set status='paused' where id='10900000-0000-4000-8000-000000000001';
select is(pg_temp.reserve(1,'INV-3')->>'error','forbidden','paused template cannot send');
select is(count(*),3::bigint,'denials added no requests') from public.api_requests where organization_id::text like '10900000-%';
insert into public.api_credit_ledger(organization_id,request_id,entry_type,amount)
select organization_id,id,'release',1 from public.api_requests where organization_id='10900000-0000-4000-8000-000000000001' and event_id='INV-2';
select throws_ok($$insert into public.api_credit_ledger(organization_id,request_id,entry_type,amount)
select organization_id,id,'settle',1 from public.api_requests where organization_id='10900000-0000-4000-8000-000000000001' and event_id='INV-2'$$,
'23505',null,'a released credit cannot be settled twice');
select is(available_credits,5::bigint,'release restores exactly one credit') from public.api_limits
where organization_id='10900000-0000-4000-8000-000000000001';
-- Force the final outbox insert to fail and prove both preceding writes roll back.
update public.api_limits set monthly_cap=5 where organization_id='10900000-0000-4000-8000-000000000001';
update public.message_templates set status='approved' where id='10900000-0000-4000-8000-000000000001';
alter table public.api_outbox add constraint test_outage check(false) not valid;
select throws_ok($$select pg_temp.reserve(1,'INV-3')$$,'23514',null,'outbox failure aborts admission');
select is(available_credits,5::bigint,'failed outbox insert does not spend credit') from public.api_limits
where organization_id='10900000-0000-4000-8000-000000000001';
select is(count(*),0::bigint,'failed request not persisted') from public.api_requests
where organization_id='10900000-0000-4000-8000-000000000001' and event_id='INV-3';
alter table public.api_outbox drop constraint test_outage;
create function pg_temp.dispatch(outcome text, mid text) returns text language sql as $$
  select public.api_dispatch_result(organization_id,id,sender_address,outcome,mid)
  from public.api_requests where sender_address='109000001' and event_id='INV-1'
$$;
create function pg_temp.receipt(outcome text) returns text language sql as $$
  select public.api_delivery_receipt('10900000-0000-4000-8000-000000000001','109000001','wamid.mock',outcome)
$$;
select ok(not exists(select from pg_proc p cross join (values ('anon'),('authenticated')) v(role_name)
  where p.pronamespace='public'::regnamespace and proname in ('api_delivery_receipt','api_dispatch_result')
    and has_function_privilege(v.role_name,p.oid,'execute')),'merchants cannot settle or release');
select is(pg_temp.dispatch('uncertain',null),'uncertain','timeout holds credit');
select is(pg_temp.dispatch('accepted','wamid.mock'),'accepted','late provider response');
select is(pg_temp.dispatch('accepted','wamid.other'),'conflict','no rebinding');
select is(pg_temp.receipt('sent'),'accepted','sent is not delivery');
select is(public.api_delivery_receipt('10900000-0000-4000-8000-000000000002','109000001','wamid.mock','failed'),
  'not_found','other organization cannot release');
select is(public.api_delivery_receipt('10900000-0000-4000-8000-000000000001','109000002','wamid.mock','failed'),
  'not_found','other sender cannot release');
select is(reserved_credits,1::bigint,'still reserved') from public.api_limits
where organization_id='10900000-0000-4000-8000-000000000001';
select is(pg_temp.receipt('read'),'delivered','read alone settles');
select is(pg_temp.receipt('delivered'),'delivered','duplicate delivery harmless');
select is(pg_temp.receipt('failed'),'conflict','cannot reverse settlement');
select ok(reserved_credits=0 and available_credits=5,'charged once') from public.api_limits
where organization_id='10900000-0000-4000-8000-000000000001';
select is(public.api_dispatch_result(organization_id,id,sender_address,'accepted','wamid.two'),'accepted','second merchant accepted')
from public.api_requests where sender_address='109000002' and event_id='INV-1';
select is(public.api_delivery_receipt('10900000-0000-4000-8000-000000000002','109000002','wamid.two','failed'),
  'failed','confirmed provider failure');
select is(public.api_delivery_receipt('10900000-0000-4000-8000-000000000002','109000002','wamid.two','failed'),
  'failed','repeated failure');
select ok(reserved_credits=0 and available_credits=1,'refunded once') from public.api_limits
where organization_id='10900000-0000-4000-8000-000000000002';
select * from finish();
rollback;
