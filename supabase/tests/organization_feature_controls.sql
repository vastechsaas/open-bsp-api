begin;
create extension if not exists pgtap with schema extensions;
set local search_path=extensions,public,auth;
select no_plan();
select ok(not has_function_privilege('authenticated','public.ai_feature_authorization(uuid)','execute'),'AI runtime authorization is backend-only');
select ok(not has_function_privilege('anon','public.persist_authorized_ai_messages(uuid,bigint,jsonb)','execute'),'API keys cannot forge AI output');
select ok(not has_table_privilege('authenticated','public.ai_message_authorizations','select'),'AI authorization provenance is private');
insert into organizations(id,name) values ('10600000-0000-4000-8000-000000000001','Controls fixture'),('10600000-0000-4000-8000-000000000002','Other controls tenant');
select ok(not organization_feature_enabled('10600000-0000-4000-8000-000000000001','ai'),'AI off for new organizations');
select ok(not organization_feature_enabled('10600000-0000-4000-8000-000000000001','whatsapp_web'),'QR off for new organizations');
select is(ai_feature_authorization('10600000-0000-4000-8000-000000000001'),null::bigint,'Disabled AI cannot authorize custom keys or credits');
insert into auth.users(id,email) values ('10610000-0000-4000-8000-000000000001','owner106@example.test'),('10610000-0000-4000-8000-000000000002','platform106@example.test');
insert into agents(id,organization_id,user_id,name,ai,extra) values('10620000-0000-4000-8000-000000000001','10600000-0000-4000-8000-000000000001','10610000-0000-4000-8000-000000000001','Owner',false,'{"role":"owner"}');
insert into platform_admins(user_id) values('10610000-0000-4000-8000-000000000002');
insert into organization_integration_settings(organization_id) values('10600000-0000-4000-8000-000000000001');
insert into organization_integration_availability(organization_id,integration_id,enabled)
values ('10600000-0000-4000-8000-000000000001','ai',true),('10600000-0000-4000-8000-000000000001','whatsapp_web',true);
insert into agents(id,organization_id,name,ai,extra) values('10620000-0000-4000-8000-000000000002','10600000-0000-4000-8000-000000000001','AI fixture',true,'{"mode":"active","api_key":"fixture-never-return"}');
select is(ai_feature_authorization('10600000-0000-4000-8000-000000000001'),0::bigint,'Enabled AI captures authoritative revision');
insert into organizations_addresses(organization_id,service,address,status,extra) values('10600000-0000-4000-8000-000000000001','whatsapp-web','whatsapp-web:923001060001','connected','{}');
insert into whatsapp_web_pairings(id,organization_id,phone_number,method,phase) values('10630000-0000-4000-8000-000000000001','10600000-0000-4000-8000-000000000001','923001060001','qr','paired');
insert into whatsapp_web_accounts(organization_id,address,phone_number,pairing_id) values('10600000-0000-4000-8000-000000000001','whatsapp-web:923001060001','923001060001','10630000-0000-4000-8000-000000000001');
select configure_whatsapp_web_bot('10600000-0000-4000-8000-000000000001','whatsapp-web:923001060001','106',true,gen_random_uuid());
select ok((select connected from whatsapp_web_bot_accounts where node_company_id='106'),'Existing QR runtime eligible before disabling');
select ingest_whatsapp_web_batch('10630000-0000-4000-8000-000000000001','{"organization_address":"923001060001","messages":[{"external_id":"wmw.923001060001.peer.before","conversation_address":"923001060099","sender_address":"923001060099","content":{"version":"1","type":"text","kind":"text","text":"Before"},"timestamp":"2026-12-18T12:00:00Z"}]}');
insert into messages(organization_id,conversation_id,service,organization_address,contact_address,direction,agent_id,content)
select organization_id,conversation_id,service,organization_address,contact_address,'outgoing','10620000-0000-4000-8000-000000000001','{"version":"1","type":"text","kind":"text","text":"Unsent"}' from messages where external_id='wmw.923001060001.peer.before';
select set_config('test.qr106',(select id::text from messages where content->>'text'='Unsent'),true);
select ok(claim_whatsapp_web_dispatch(current_setting('test.qr106')::uuid) is not null,'QR dispatch can be prepared before toggle');
update organization_integration_availability set enabled=false where organization_id='10600000-0000-4000-8000-000000000001' and integration_id='whatsapp_web';
select ok(not authorize_whatsapp_web_send(current_setting('test.qr106')::uuid),'Final send boundary blocks a prepared QR job');
select ok((select link_connected and not logout_pending from whatsapp_web_accounts),'Linked bridge session is retained');
select is((select status from organizations_addresses where address='whatsapp-web:923001060001'),'connected','Public account is not disconnected');
select ok((select not connected from whatsapp_web_bot_accounts where node_company_id='106'),'Node runtime gets a disabled revision');
select ok((select reset_session from whatsapp_web_bot_jobs where kind='state' order by revision desc limit 1),'Disabled bot invalidates unsent journeys');
select is(ingest_whatsapp_web_batch('10630000-0000-4000-8000-000000000001','{"organization_address":"923001060001","messages":[{"external_id":"wmw.923001060001.peer.disabled","conversation_address":"923001060099","sender_address":"923001060099","content":{"version":"1","type":"text","kind":"text","text":"Still received"},"timestamp":"2026-12-18T12:01:00Z"}]}'),1,'Incoming messages still persist while disabled');
select is((select content->>'text' from messages where external_id='wmw.923001060001.peer.disabled'),'Still received','Incoming content retained');
select throws_ok($$select begin_whatsapp_web_pairing('10600000-0000-4000-8000-000000000001','10610000-0000-4000-8000-000000000001',gen_random_uuid(),'923001060002','qr')$$,'42501',null,'New QR setup blocked');
update organization_integration_availability set enabled=true where organization_id='10600000-0000-4000-8000-000000000001' and integration_id='whatsapp_web';
select ok(claim_whatsapp_web_dispatch(current_setting('test.qr106')::uuid) is null,'Re-enable cannot resend previously cancelled output');
select ok((select enabled from whatsapp_web_bot_accounts where node_company_id='106'),'Per-account bot choice is preserved, not rewritten');
update organization_integration_availability set enabled=false where organization_id='10600000-0000-4000-8000-000000000001' and integration_id='ai';
select set_config('request.jwt.claims','{"sub":"10610000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
select is((select count(*) from agents where id='10620000-0000-4000-8000-000000000002'),0::bigint,'Disabled AI hidden through direct REST/RLS');
select is((select count(*) from agents where id='10620000-0000-4000-8000-000000000001'),1::bigint,'Human membership remains accessible');
select throws_ok($$select require_knowledge_admin('10600000-0000-4000-8000-000000000001')$$,'42501',null,'Owner cannot bypass disabled Knowledge, Behavior or Test');
select ok(not is_integration_available('10600000-0000-4000-8000-000000000002','ai'),'No cross-tenant feature access');
reset role;
select is((select count(*) from agents where id='10620000-0000-4000-8000-000000000002'),1::bigint,'Saved AI configuration is not deleted');
select set_config('request.jwt.claims','{"sub":"10610000-0000-4000-8000-000000000002","role":"authenticated"}',true);
set local role authenticated;
select set_config('test.controlsave106',update_platform_integration_availability('10600000-0000-4000-8000-000000000001',
 (select jsonb_agg(jsonb_build_object('id',x->>'id','enabled',case when x->>'id'='ai' then true else (x->>'enabled')::boolean end)) from jsonb_array_elements(get_platform_integration_availability('10600000-0000-4000-8000-000000000001')->'integrations')x),0,'10640000-0000-4000-8000-000000000001')::text,true);
select is(current_setting('test.controlsave106')::jsonb->>'revision','1','Super Admin uses existing audited revision-checked save');
select throws_ok($$select update_platform_integration_availability('10600000-0000-4000-8000-000000000001',(current_setting('test.controlsave106')::jsonb)->'integrations',0,gen_random_uuid())$$,'40001',null,'Stale saves cannot overwrite newer controls');
reset role;
select is(ai_feature_authorization('10600000-0000-4000-8000-000000000001'),1::bigint,'Re-enable creates a new AI authorization revision');
select is((select count(*) from persist_authorized_ai_messages('10600000-0000-4000-8000-000000000001',0,'[]')),0::bigint,'Old AI result is rejected after disable/re-enable');
select is((select count(*) from persist_authorized_ai_messages(
  '10600000-0000-4000-8000-000000000001',1,
  (select jsonb_build_array(jsonb_build_object(
    'organization_id',organization_id,'conversation_id',conversation_id,
    'service',service,'organization_address',organization_address,'contact_address',contact_address,
    'direction','outgoing','agent_id','10620000-0000-4000-8000-000000000002',
    'content',jsonb_build_object('version','1','type','text','kind','text','text','Authorized AI fixture')))
   from messages where external_id='wmw.923001060001.peer.before'))),1::bigint,
  'Current AI output persists exactly once with its authorization');
select ok((select authorize_feature_message_send(id) from messages where content->>'text'='Authorized AI fixture'),
  'Current AI output passes final feature authorization');
update organization_integration_availability set enabled=false where organization_id='10600000-0000-4000-8000-000000000001' and integration_id='ai';
select ok(not (select authorize_feature_message_send(id) from messages where content->>'text'='Authorized AI fixture'),
  'Disabling AI prevents an already-persisted pending reply from sending');
select is((select count(*) from ai_message_authorizations),1::bigint,'Authorization provenance remains private and durable');
select * from finish();
rollback;
