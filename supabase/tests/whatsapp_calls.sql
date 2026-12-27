begin;
create extension if not exists pgtap with schema extensions;
set local search_path=extensions,public,auth;
select no_plan();

insert into public.organizations(id,name,extra) values
('12800000-0000-4000-8000-000000000001','Calling A','{}'),
('12800000-0000-4000-8000-000000000002','Calling B','{}');
insert into auth.users(id,email,raw_user_meta_data)
select ('12810000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'calling-'||i||'@example.test','{}'
from generate_series(1,5) i;
insert into public.agents(id,organization_id,user_id,name,ai,extra)
select ('12820000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,
case when i=3 then '12800000-0000-4000-8000-000000000002'::uuid else '12800000-0000-4000-8000-000000000001'::uuid end,
('12810000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'Caller agent '||i,false,
jsonb_build_object('role',case when i=4 then 'agent' else 'owner' end)
||case when i=5 then '{"invitation":{"status":"pending"}}'::jsonb else '{}' end
from generate_series(1,5) i;
insert into public.organizations_addresses(organization_id,service,address,status,extra) values
('12800000-0000-4000-8000-000000000001','whatsapp','1234567890','connected','{"waba_id":"12345"}'),
('12800000-0000-4000-8000-000000000002','whatsapp','2234567890','connected','{"waba_id":"22345"}');

create function pg_temp.event(p_id text,p_kind text default 'connect',p_status text default null)
returns jsonb language sql as $$
select jsonb_strip_nulls(jsonb_build_object('id',p_id,'event',p_kind,'contact','15555550101',
  'timestamp',clock_timestamp(),'status',p_status,'sdp',case when p_kind='connect' then E'v=0\r\n' end));
$$;
create function pg_temp.call_id(p_provider text) returns uuid language sql as $$
select id from public.whatsapp_calls where provider_call_id=p_provider and organization_address='1234567890';
$$;

select is(public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('disabled')),null::uuid,'Absent configuration disables existing numbers');
select throws_ok($$select public.configure_whatsapp_calling('12800000-0000-4000-8000-000000000001','1234567890',true,false)$$,'22023',null,'Cannot enable unverified capability');
select public.configure_whatsapp_calling('12800000-0000-4000-8000-000000000001','1234567890',true,true);
select is(public.ingest_whatsapp_call('1234567890','wrong-waba',pg_temp.event('foreign-waba')),null::uuid,'Signed wrong-WABA payload does not cross tenant mapping');
select is(public.ingest_whatsapp_call('2234567890','22345',pg_temp.event('other-org')),null::uuid,'Other organization stays disabled');
create temp table fixture_event as select pg_temp.event('one') payload;
select public.ingest_whatsapp_call('1234567890','12345',payload) from fixture_event;
select public.ingest_whatsapp_call('1234567890','12345',payload) from fixture_event;
select is((select count(*) from public.whatsapp_call_events where call_id=pg_temp.call_id('one')),1::bigint,'Duplicate connect has one event');
select is((select count(*) from public.whatsapp_call_sessions where call_id=pg_temp.call_id('one')),1::bigint,'Duplicate connect has one private session');
select is((select state from public.whatsapp_calls where id=pg_temp.call_id('one')),'ringing','New inbound call rings');
select ok(not has_table_privilege('authenticated','public.whatsapp_call_sessions','select'),'SDP cannot be read directly');
select ok(not has_table_privilege('authenticated','public.whatsapp_calls','update'),'REST writes cannot forge call status');
select ok(not has_function_privilege('authenticated','public.ingest_whatsapp_call(text,text,jsonb)','execute'),'Clients cannot forge provider events');
select ok(not has_function_privilege('authenticated','public.finish_whatsapp_call_action(uuid,text,text)','execute'),'Clients cannot confirm provider success');
select ok(not has_function_privilege('authenticated','public.configure_whatsapp_calling(uuid,text,boolean,boolean)','execute'),'Owners cannot enable unapproved numbers directly');
select ok(not has_function_privilege('anon','public.claim_whatsapp_call(uuid,uuid,bigint)','execute'),'API keys/anonymous callers cannot claim');
select public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('reordered','terminate','COMPLETED'));
select public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('reordered'));
select is((select state from public.whatsapp_calls where id=pg_temp.call_id('reordered')),'ended','Late connect does not resurrect terminal call');
select is((select count(*) from public.whatsapp_call_sessions where call_id=pg_temp.call_id('reordered')),0::bigint,'Terminal placeholder exposes no SDP');

grant select on fixture_event to authenticated;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"12810000-0000-4000-8000-000000000003","role":"authenticated"}',true);
select is((select count(*) from public.whatsapp_calls),0::bigint,'Foreign owner cannot read call metadata through RLS');
select throws_ok($$select public.list_whatsapp_calls_page('12800000-0000-4000-8000-000000000001')$$,'42501',null,'Foreign organization list rejected');
select set_config('request.jwt.claims','{"sub":"12810000-0000-4000-8000-000000000005","role":"authenticated"}',true);
select throws_ok($$select public.list_whatsapp_calls_page('12800000-0000-4000-8000-000000000001')$$,'42501',null,'Pending invitation grants no calling access');
select set_config('request.jwt.claims','{"sub":"12810000-0000-4000-8000-000000000004","role":"authenticated"}',true);
select is((select count(*) from public.whatsapp_calls),0::bigint,'Restricted agent cannot read calls without a visible conversation');
select set_config('request.jwt.claims','{"sub":"12810000-0000-4000-8000-000000000001","role":"authenticated"}',true);
select is(public.claim_whatsapp_call(pg_temp.call_id('one'),'12830000-0000-4000-8000-000000000001',0)->>'offer',E'v=0\r\n','Winning human claim returns private offer');
select is(public.claim_whatsapp_call(pg_temp.call_id('one'),'12830000-0000-4000-8000-000000000001',0)->'call'->>'revision','1','Same-tab claim retry is idempotent');
select throws_ok($$select public.claim_whatsapp_call(pg_temp.call_id('one'),'12830000-0000-4000-8000-000000000002',1)$$,'40001',null,'Second browser tab cannot steal live claim');
select set_config('request.jwt.claims','{"sub":"12810000-0000-4000-8000-000000000002","role":"authenticated"}',true);
select throws_ok($$select public.claim_whatsapp_call(pg_temp.call_id('one'),'12830000-0000-4000-8000-000000000003',1)$$,'40001',null,'Second human cannot answer already claimed call');
select throws_ok($$select public.reserve_whatsapp_call_action(pg_temp.call_id('one'),'12830000-0000-4000-8000-000000000001',gen_random_uuid(),'reject')$$,'42501',null,'Session secret alone without winning human grants no control');
select set_config('request.jwt.claims','{"sub":"12810000-0000-4000-8000-000000000001","role":"authenticated"}',true);
select ok(public.heartbeat_whatsapp_call(pg_temp.call_id('one'),'12830000-0000-4000-8000-000000000001'),'Owned lease renews');
select throws_ok($$select public.reserve_whatsapp_call_action(pg_temp.call_id('one'),'12830000-0000-4000-8000-000000000001',gen_random_uuid(),'connect')$$,'22023',null,'Outbound initiation unavailable');
select ok((public.reserve_whatsapp_call_action(pg_temp.call_id('one'),'12830000-0000-4000-8000-000000000001','12840000-0000-4000-8000-000000000001','pre_accept',E'v=0\r\n')->>'execute')::boolean,'Negotiation reserves exactly one action');
select ok(not (public.reserve_whatsapp_call_action(pg_temp.call_id('one'),'12830000-0000-4000-8000-000000000001','12840000-0000-4000-8000-000000000001','pre_accept',E'v=0\r\n')->>'execute')::boolean,'Retry does not repeat external action');
select throws_ok($$select public.reserve_whatsapp_call_action(pg_temp.call_id('one'),'12830000-0000-4000-8000-000000000001','12840000-0000-4000-8000-000000000001','reject')$$,'22023',null,'Request ID cannot be reused for different operation');
reset role;
select public.finish_whatsapp_call_action('12840000-0000-4000-8000-000000000001','succeeded');
select is((select state from public.whatsapp_calls where id=pg_temp.call_id('one')),'negotiating','Pre-accept is not an answered call');
set local role authenticated;
select public.reserve_whatsapp_call_action(pg_temp.call_id('one'),'12830000-0000-4000-8000-000000000001','12840000-0000-4000-8000-000000000002','accept');
reset role;
select public.finish_whatsapp_call_action('12840000-0000-4000-8000-000000000002','succeeded');
select is((select state from public.whatsapp_calls where id=pg_temp.call_id('one')),'active','Provider acceptance records active state');
select ok((select offer is null and answer is null from public.whatsapp_call_sessions where call_id=pg_temp.call_id('one')),'SDP cleared after acceptance');
select public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('one','terminate','COMPLETED'));
select public.finish_whatsapp_call_action('12840000-0000-4000-8000-000000000002','succeeded');
select is((select outcome from public.whatsapp_calls where id=pg_temp.call_id('one')),'completed','Late action completion preserves terminal provider outcome');
select is((select count(*) from public.whatsapp_call_sessions where call_id=pg_temp.call_id('one')),0::bigint,'Remote termination removes private session');

-- Pagination and original message isolation.
select public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('history-'||i,'terminate','FAILED')) from generate_series(1,65) i;
set local role authenticated;
select is((select count(*) from public.list_whatsapp_calls_page('12800000-0000-4000-8000-000000000001',1,100)),50::bigint,'Backend caps page size');
select is((select max(total_count) from public.list_whatsapp_calls_page('12800000-0000-4000-8000-000000000001',1,10)),67::bigint,'Count is before pagination');
select is((select count(*) from public.list_whatsapp_calls_page('12800000-0000-4000-8000-000000000001',7,10)),7::bigint,'Last page reachable');
select is((select count(*) from public.list_whatsapp_calls_page('12800000-0000-4000-8000-000000000001',1,10,'not-present')),0::bigint,'Search precedes pagination');
reset role;
select is((select count(*) from public.messages where organization_id='12800000-0000-4000-8000-000000000001'),0::bigint,'Call flow never inserts messages or triggers chatbots');

select public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('abandoned'));
update public.whatsapp_calls set ring_expires_at=clock_timestamp()-interval '1 minute' where id=pg_temp.call_id('abandoned');
create temp table cleanup_claim as select public.claim_whatsapp_call_cleanup() body;
select ok((select (body->>'execute')::boolean from cleanup_claim),'Expired caller is claimed for bounded cleanup');
select is((select body->'call'->>'provider_call_id' from cleanup_claim),'abandoned','Cleanup targets abandoned call, not another history row');
select public.finish_whatsapp_call_action((body->>'request_id')::uuid,'succeeded') from cleanup_claim;
select is((select outcome from public.whatsapp_calls where id=pg_temp.call_id('abandoned')),'unknown','Local termination does not invent completed outcome');
select public.configure_whatsapp_calling('12800000-0000-4000-8000-000000000001','1234567890',false,true);
select is(public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('disabled-again')),null::uuid,'Disable blocks new setup without deleting history');
select is((select count(*) from public.whatsapp_calls where organization_id='12800000-0000-4000-8000-000000000001'),68::bigint,'Disable preserves all existing call records');
select is((select count(*) from pg_publication_tables where pubname='supabase_realtime' and tablename='whatsapp_calls'),1::bigint,'Only safe metadata is published through RLS-gated Realtime');
select is((select count(*) from pg_publication_tables where pubname='supabase_realtime' and tablename in ('whatsapp_call_sessions','whatsapp_call_actions','whatsapp_call_events')),0::bigint,'SDP, actions and raw events are not published');

-- Revocation and crashes do not leave an agent indefinitely connected.
select public.configure_whatsapp_calling('12800000-0000-4000-8000-000000000001','1234567890',true,true);
select public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('revoked'));
set local role authenticated;
select public.claim_whatsapp_call(pg_temp.call_id('revoked'),'12830000-0000-4000-8000-000000000001',0);
reset role;
delete from public.agents where user_id='12810000-0000-4000-8000-000000000001';
set local role authenticated;
select ok(not public.heartbeat_whatsapp_call(pg_temp.call_id('revoked'),'12830000-0000-4000-8000-000000000001'),'Revoked membership cannot renew lease');
select throws_ok($$select public.claim_whatsapp_call(pg_temp.call_id('revoked'),'12830000-0000-4000-8000-000000000001',1)$$,'42501',null,'Revoked membership cannot reclaim');
reset role;
update cleanup_claim set body=public.claim_whatsapp_call_cleanup();
select is((select body->'call'->>'provider_call_id' from cleanup_claim),'revoked','Cleanup detects removed human access');
select public.finish_whatsapp_call_action((body->>'request_id')::uuid,'succeeded') from cleanup_claim;

select public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('uncertain'));
select public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('another'));
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"12810000-0000-4000-8000-000000000002","role":"authenticated"}',true);
select public.claim_whatsapp_call(pg_temp.call_id('uncertain'),'12830000-0000-4000-8000-000000000002',0);
select public.reserve_whatsapp_call_action(pg_temp.call_id('uncertain'),'12830000-0000-4000-8000-000000000002','12840000-0000-4000-8000-000000000004','pre_accept',E'v=0\r\n');
reset role;
select public.finish_whatsapp_call_action('12840000-0000-4000-8000-000000000004','uncertain','network');
set local role authenticated;
select throws_ok($$select public.claim_whatsapp_call(pg_temp.call_id('another'),'12830000-0000-4000-8000-000000000002',0)$$,'40001',null,'Uncertain old call blocks a second call for the same human');
reset role;
update public.whatsapp_calls set state='ended',outcome='unknown',ended_at=clock_timestamp() where id=pg_temp.call_id('another');
delete from public.whatsapp_call_sessions where call_id=pg_temp.call_id('another');
update cleanup_claim set body=public.claim_whatsapp_call_cleanup();
select public.finish_whatsapp_call_action((body->>'request_id')::uuid,'uncertain','network') from cleanup_claim;
update public.whatsapp_call_sessions set next_cleanup_at=clock_timestamp()-interval '1 second' where call_id=pg_temp.call_id('uncertain');
update cleanup_claim set body=public.claim_whatsapp_call_cleanup();
select public.finish_whatsapp_call_action((body->>'request_id')::uuid,'uncertain','network') from cleanup_claim;
update public.whatsapp_call_sessions set next_cleanup_at=clock_timestamp()-interval '1 second' where call_id=pg_temp.call_id('uncertain');
update cleanup_claim set body=public.claim_whatsapp_call_cleanup();
select public.finish_whatsapp_call_action((body->>'request_id')::uuid,'uncertain','network') from cleanup_claim;
update public.whatsapp_call_sessions set next_cleanup_at=clock_timestamp()-interval '1 second' where call_id=pg_temp.call_id('uncertain');
select public.claim_whatsapp_call_cleanup();
select is((select state from public.whatsapp_calls where id=pg_temp.call_id('uncertain')),'ended','Exhausted cleanup stops local orchestration');
select is((select outcome from public.whatsapp_calls where id=pg_temp.call_id('uncertain')),'unknown','Exhausted cleanup does not invent provider failure');
select is((select count(*) from public.whatsapp_call_actions where call_id=pg_temp.call_id('uncertain') and action='terminate'),3::bigint,'Cleanup stops after three termination attempts');
select is((select count(*) from public.whatsapp_call_sessions where call_id=pg_temp.call_id('uncertain')),0::bigint,'Exhausted cleanup erases private SDP/session');
select public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('uncertain','terminate','COMPLETED'));
select is((select outcome from public.whatsapp_calls where id=pg_temp.call_id('uncertain')),'completed','Late final receipt can replace unknown outcome');
select public.ingest_whatsapp_call('1234567890','12345',pg_temp.event('private-expiry'));
update public.whatsapp_call_sessions set expires_at=clock_timestamp()-interval '1 minute' where call_id=pg_temp.call_id('private-expiry');
select public.wake_whatsapp_call_cleanup();
select ok((select offer is null and answer is null from public.whatsapp_call_sessions where call_id=pg_temp.call_id('private-expiry')),'Private SDP expires even without an available Edge worker or configured secrets');
select * from finish();
rollback;
