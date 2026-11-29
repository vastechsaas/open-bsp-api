begin;
create extension if not exists pgtap with schema extensions;
set local search_path=extensions,public,auth;
select no_plan();
select ok(not has_table_privilege('authenticated','public.tiktok_credentials','select'),'TikTok tokens are not tenant-readable');
select ok(not has_table_privilege('anon','public.tiktok_credentials','select'),'API keys cannot read tokens');
select ok(not has_table_privilege('authenticated','public.tiktok_oauth_requests','select'),'OAuth states are private');
select ok(not has_function_privilege('authenticated','public.claim_tiktok_dispatch(uuid)','execute'),'Tenant cannot claim arbitrary outgoing work');
select ok(not has_function_privilege('anon','public.ingest_tiktok_message(text,text,text,text,jsonb,timestamptz,boolean)','execute'),'Anonymous requests cannot forge incoming events');
insert into public.organizations(id,name) values ('15700000-0000-4000-8000-000000000001','TikTok A'),('15700000-0000-4000-8000-000000000002','TikTok B');
select is((select default_enabled from public.integration_catalogue where id='tiktok'),false,'TikTok defaults off');
insert into public.organizations_addresses(organization_id,service,address,status,extra) values ('15700000-0000-4000-8000-000000000001','tiktok','tiktok:test-business','connected','{"open_id":"test-business"}');
insert into public.tiktok_credentials(organization_id,address,open_id,access_token,refresh_token,expires_at,refresh_expires_at)
values('15700000-0000-4000-8000-000000000001','tiktok:test-business','test-business','private-token','private-refresh',now()+interval '1 day',now()+interval '1 year');
select public.ingest_tiktok_message('test-business','peer','provider-conversation','in-1','{"version":"1","type":"text","kind":"text","text":"hello"}',now(),false);
select public.ingest_tiktok_message('test-business','peer','provider-conversation','in-1','{"version":"1","type":"text","kind":"text","text":"duplicate"}',now(),false);
select is((select count(*) from public.messages where external_id='tiktok:test-business:in-1'),1::bigint,'Duplicate webhook creates one message');
select is((select content->>'text' from public.messages where external_id='tiktok:test-business:in-1'),'hello','Duplicate does not overwrite content');
select is((select count(*) from public.conversations where organization_id='15700000-0000-4000-8000-000000000002'),0::bigint,'No cross-tenant conversation');
select ok(not exists(select 1 from public.organizations_addresses where extra::text like '%private-token%'),'Public account contains no credentials');
insert into public.messages(id,organization_id,service,organization_address,contact_address,direction,content)
values('15710000-0000-4000-8000-000000000001','15700000-0000-4000-8000-000000000001','tiktok','tiktok:test-business','tiktok:peer','outgoing','{"version":"1","type":"text","kind":"text","text":"reply"}');
select ok(public.claim_tiktok_dispatch('15710000-0000-4000-8000-000000000001') is not null,'Valid message claimed');
select ok(public.claim_tiktok_dispatch('15710000-0000-4000-8000-000000000001') is null,'Duplicate dispatch does not claim again');
select ok(public.authorize_tiktok_send('15710000-0000-4000-8000-000000000001'),'Reply authorized inside window');
select ok(not public.authorize_tiktok_send('15710000-0000-4000-8000-000000000001'),'Send authorization is one-use');
insert into public.messages(id,organization_id,service,organization_address,contact_address,direction,content)
values('15710000-0000-4000-8000-000000000002','15700000-0000-4000-8000-000000000001','tiktok','tiktok:test-business','tiktok:peer','outgoing','{"version":"1","type":"text","kind":"text","text":"held"}');
select public.claim_tiktok_dispatch('15710000-0000-4000-8000-000000000002');
update public.tiktok_threads set last_incoming_at=now()-interval '49 hours' where address='tiktok:test-business';
select throws_ok($$select public.authorize_tiktok_send('15710000-0000-4000-8000-000000000002')$$,'P0001','TikTok reply window closed','Backend enforces 48h window');
update public.tiktok_threads set last_incoming_at=now()-interval '1 minute' where address='tiktok:test-business';
insert into public.messages(id,organization_id,service,organization_address,contact_address,direction,content,status)
select ('15720000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'15700000-0000-4000-8000-000000000001','tiktok','tiktok:test-business','tiktok:peer','outgoing','{"version":"1","type":"text","kind":"text","text":"previous"}','{"sent":"2026-01-01T00:00:00Z"}'
from generate_series(1,9)i;
insert into public.tiktok_dispatch_attempts(message_id,organization_id,conversation_id,phase,started_at)
select id,organization_id,conversation_id,'accepted',now() from public.messages where id::text like '15720000-%';
select throws_ok($$select public.authorize_tiktok_send('15710000-0000-4000-8000-000000000002')$$,'P0001','TikTok reply allowance exhausted','Backend limits replies across concurrent attempts');
update public.organizations_addresses set status='disconnected' where address='tiktok:test-business';
select ok(not public.authorize_tiktok_send('15710000-0000-4000-8000-000000000002'),'Disconnect blocks a previously prepared reply');
select is(public.ingest_tiktok_message('test-business','peer','provider-conversation','in-2','{"version":"1","type":"text","kind":"text","text":"ignored"}',now(),false),null::uuid,'Disconnected account does not execute or create chats');
select is((select count(*) from public.messages where external_id='tiktok:test-business:in-2'),0::bigint,'No message on disconnected route');
select * from finish();
rollback;
