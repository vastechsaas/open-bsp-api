begin;
create extension if not exists pgtap with schema extensions;
set local search_path=extensions,public,auth;
select no_plan();
select ok(not has_table_privilege('authenticated','public.whatsapp_web_pairings','select'),'QR operation control plane is private');
select ok(not has_table_privilege('anon','public.whatsapp_web_accounts','select'),'API keys cannot read session control state');
select ok(not has_function_privilege('authenticated','public.claim_whatsapp_web_dispatch(uuid)','execute'),'Clients cannot claim jobs');
select ok(not has_function_privilege('anon','public.ingest_whatsapp_web_batch(uuid,jsonb)','execute'),'Clients cannot forge provider events');
insert into public.organizations(id,name) values ('15800000-0000-4000-8000-000000000001','Web A'),('15800000-0000-4000-8000-000000000002','Web B');
insert into auth.users(id,email,raw_user_meta_data) select ('15810000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid,'web-'||i||'@example.test','{}' from generate_series(1,3)i;
insert into public.agents(id,organization_id,user_id,name,ai,extra) values
('15820000-0000-4000-8000-000000000001','15800000-0000-4000-8000-000000000001','15810000-0000-4000-8000-000000000001','Owner A',false,'{"role":"owner"}'),
('15820000-0000-4000-8000-000000000002','15800000-0000-4000-8000-000000000002','15810000-0000-4000-8000-000000000002','Owner B',false,'{"role":"owner"}'),
('15820000-0000-4000-8000-000000000003','15800000-0000-4000-8000-000000000001','15810000-0000-4000-8000-000000000003','Admin A',false,'{"role":"admin"}');
select set_config('request.jwt.claims','{"role":"service_role"}',true);
select ok(not public.is_integration_available('15800000-0000-4000-8000-000000000001','whatsapp_web'),'Disabled by default');
insert into public.organization_integration_settings(organization_id) select id from public.organizations where id::text like '15800000-%';
insert into public.organization_integration_availability(organization_id,integration_id,enabled) select id,'whatsapp_web',true from public.organizations where id::text like '15800000-%';
select throws_ok($$select public.begin_whatsapp_web_pairing('15800000-0000-4000-8000-000000000001','15810000-0000-4000-8000-000000000003','15830000-0000-4000-8000-000000000001','923001234567','qr')$$,'42501',null,'Admin cannot pair');
select is(public.begin_whatsapp_web_pairing('15800000-0000-4000-8000-000000000001','15810000-0000-4000-8000-000000000001','15830000-0000-4000-8000-000000000001','923001234567','qr')->>'start','true','Owner starts a pairing');
select is(public.begin_whatsapp_web_pairing('15800000-0000-4000-8000-000000000001','15810000-0000-4000-8000-000000000001','15830000-0000-4000-8000-000000000001','923001234567','qr')->>'start','false','Duplicate requests do not pair twice');
select throws_ok($$select public.begin_whatsapp_web_pairing('15800000-0000-4000-8000-000000000002','15810000-0000-4000-8000-000000000002','15830000-0000-4000-8000-000000000002','923001234567','qr')$$,'23505',null,'A pending phone cannot be shared across tenants');
select public.cancel_whatsapp_web_pairing('15800000-0000-4000-8000-000000000002','15810000-0000-4000-8000-000000000002','15830000-0000-4000-8000-000000000003','923001234568','code');
select is(public.begin_whatsapp_web_pairing('15800000-0000-4000-8000-000000000002','15810000-0000-4000-8000-000000000002','15830000-0000-4000-8000-000000000003','923001234568','code')->>'phase','cancelled','Cancel fences a delayed initial request');
select throws_ok($$select public.apply_whatsapp_web_session_event('15830000-0000-4000-8000-000000000001','15800000-0000-4000-8000-000000000002','923001234567','connected')$$,'42501',null,'Callback organization is verified');
select public.apply_whatsapp_web_session_event('15830000-0000-4000-8000-000000000001','15800000-0000-4000-8000-000000000001','923001234567','connected');
select is((select address from public.whatsapp_web_accounts where organization_id='15800000-0000-4000-8000-000000000001'),'whatsapp-web:923001234567','Linked account is namespaced');
select public.ingest_whatsapp_web_batch('15830000-0000-4000-8000-000000000001',jsonb_build_object('organization_address','923001234567','messages',jsonb_build_array(jsonb_build_object('external_id','wmw.923001234567.peer.in1','conversation_address','923009876543','sender_address','923009876543','content','{"version":"1","type":"text","kind":"text","text":"hello"}'::jsonb,'timestamp',now()))));
select public.ingest_whatsapp_web_batch('15830000-0000-4000-8000-000000000001',jsonb_build_object('organization_address','923001234567','messages',jsonb_build_array(jsonb_build_object('external_id','wmw.923001234567.peer.in1','conversation_address','923009876543','sender_address','923009876543','content','{"version":"1","type":"text","kind":"text","text":"duplicate"}'::jsonb,'timestamp',now()))));
select is((select count(*) from public.messages where external_id='wmw.923001234567.peer.in1'),1::bigint,'Duplicate webhook creates one message');
select is((select content->>'text' from public.messages where external_id='wmw.923001234567.peer.in1'),'hello','Duplicate cannot replace original content');
select is((select direction::text from public.messages where external_id='wmw.923001234567.peer.in1'),'incoming','Peer-authored messages remain incoming');
select public.ingest_whatsapp_web_batch('15830000-0000-4000-8000-000000000001',jsonb_build_object('organization_address','923001234567','messages',jsonb_build_array(
  jsonb_build_object('external_id','wmw.923001234567.923009876543.923001234567.echo1','conversation_address','923009876543','sender_address','923001234567','content','{"version":"1","type":"text","kind":"text","text":"sent from phone"}'::jsonb,'status',jsonb_build_object('sent',now(),'pending',now()),'timestamp',now()),
  jsonb_build_object('external_id','wmw.923001234567.923009876543.923001234567.echo2','conversation_address','923009876543','sender_address','','content','{"version":"1","type":"text","kind":"text","text":"legacy empty sender"}'::jsonb,'timestamp',now()),
  jsonb_build_object('external_id','wmw.923001234567.923009876543.923001234567.echo3','conversation_address','923009876543','content','{"version":"1","type":"text","kind":"text","text":"legacy missing sender"}'::jsonb,'timestamp',now())
)));
select is((select count(*) from public.messages where external_id like 'wmw.923001234567.923009876543.923001234567.echo%' and direction='outgoing'),3::bigint,'Current and legacy own-phone echoes are outgoing');
select is((select count(*) from public.messages where external_id like 'wmw.923001234567.923009876543.923001234567.echo%' and (status->>'pending' is not null or status->>'sent' is null)),0::bigint,'Recorded phone sends are inert and have sent timestamps');
select ok(public.claim_whatsapp_web_dispatch((select id from public.messages where external_id='wmw.923001234567.923009876543.923001234567.echo1')) is null,'Phone echo cannot be claimed for resending');
select public.ingest_whatsapp_web_batch('15830000-0000-4000-8000-000000000001',jsonb_build_object('organization_address','923001234567','messages',jsonb_build_array(jsonb_build_object('external_id','wmw.923001234567.923009876543.923001234567.echo1','conversation_address','923009876543','sender_address','923001234567','content','{"version":"1","type":"text","kind":"text","text":"duplicate phone echo"}'::jsonb,'timestamp',now()))));
select is((select count(*) from public.messages where external_id='wmw.923001234567.923009876543.923001234567.echo1'),1::bigint,'Duplicate own echo does not create another message');
select is((select content->>'text' from public.messages where external_id='wmw.923001234567.923009876543.923001234567.echo1'),'sent from phone','Duplicate own echo preserves content');
select public.ingest_whatsapp_web_batch('15830000-0000-4000-8000-000000000001',jsonb_build_object('organization_address','923001234567','messages',jsonb_build_array(jsonb_build_object('external_id','wmw.923001234567.123456789@lid.923001234567.echo4','conversation_address','123456789@lid','sender_address','923001234567','content','{"version":"1","type":"text","kind":"text","text":"own message to LID peer"}'::jsonb,'timestamp',now()))));
select is((select direction::text from public.messages where external_id='wmw.923001234567.123456789@lid.923001234567.echo4'),'outgoing','Own sender mapping also works for LID peers');
update public.messages set direction='incoming' where external_id='wmw.923001234567.923009876543.923001234567.echo1';
select is((select direction::text from public.messages where external_id='wmw.923001234567.923009876543.923001234567.echo1'),'outgoing','Normal updates still cannot flip message direction');
select is((select count(*) from public.conversations where organization_id='15800000-0000-4000-8000-000000000002'),0::bigint,'No cross-tenant conversation');
select is(public.ingest_whatsapp_web_batch('15830000-0000-4000-8000-000000000001','{"organization_address":"923001234567","history":true}'),0,'History imports are ignored');
select is(public.ingest_whatsapp_web_batch('15830000-0000-4000-8000-000000000001','{"organization_address":"923001234567","messages":[{"conversation_address":"123@g.us"}]}'),0,'Group traffic is ignored');
insert into public.messages(id,organization_id,service,organization_address,contact_address,agent_id,direction,content) values
('15840000-0000-4000-8000-000000000001','15800000-0000-4000-8000-000000000001','whatsapp-web','whatsapp-web:923001234567','whatsapp-web:923009876543','15820000-0000-4000-8000-000000000001','outgoing','{"version":"1","type":"text","kind":"text","text":"reply"}'),
('15840000-0000-4000-8000-000000000002','15800000-0000-4000-8000-000000000001','whatsapp-web','whatsapp-web:923001234567','whatsapp-web:923009876543','15820000-0000-4000-8000-000000000001','outgoing','{"version":"1","type":"text","kind":"text","text":"held"}');
select ok(public.claim_whatsapp_web_dispatch('15840000-0000-4000-8000-000000000001') is not null,'Human reply claimed');
update public.messages set external_id='wmw.923001234567.923009876543.923001234567.ui1' where id='15840000-0000-4000-8000-000000000001';
select public.ingest_whatsapp_web_batch('15830000-0000-4000-8000-000000000001',jsonb_build_object('organization_address','923001234567','messages',jsonb_build_array(jsonb_build_object('external_id','wmw.923001234567.923009876543.923001234567.ui1','conversation_address','923009876543','sender_address','923001234567','content','{"version":"1","type":"text","kind":"text","text":"echo of UI reply"}'::jsonb,'timestamp',now()))));
select is((select agent_id from public.messages where external_id='wmw.923001234567.923009876543.923001234567.ui1'),'15820000-0000-4000-8000-000000000001'::uuid,'UI reply echo retains the original human author');
select is((select count(*) from public.messages where external_id='wmw.923001234567.923009876543.923001234567.ui1'),1::bigint,'UI reply echo does not insert a second message');
select ok(public.claim_whatsapp_web_dispatch('15840000-0000-4000-8000-000000000001') is null,'Duplicate claim rejected');
select ok(public.authorize_whatsapp_web_send('15840000-0000-4000-8000-000000000001'),'Final send authorized');
select ok(not public.authorize_whatsapp_web_send('15840000-0000-4000-8000-000000000001'),'Send authorization cannot be reused');
update public.whatsapp_web_dispatches set lease_until=now()-interval '1 minute' where message_id='15840000-0000-4000-8000-000000000001';
select count(*) from public.recover_whatsapp_web_dispatches();
select is((select phase from public.whatsapp_web_dispatches where message_id='15840000-0000-4000-8000-000000000001'),'uncertain','Expired started send needs review, never auto-retries');
select public.claim_whatsapp_web_dispatch('15840000-0000-4000-8000-000000000002');
select public.disconnect_whatsapp_web_account('15800000-0000-4000-8000-000000000001','whatsapp-web:923001234567');
select ok(not public.authorize_whatsapp_web_send('15840000-0000-4000-8000-000000000002'),'Disconnect fences a prepared send');
select public.apply_whatsapp_web_session_event('15830000-0000-4000-8000-000000000001','15800000-0000-4000-8000-000000000001','923001234567','connected');
select is((select status from public.organizations_addresses where address='whatsapp-web:923001234567'),'disconnected','Socket event cannot undo explicit disconnect');
update public.messages set external_id='wmw.923001234567.peer.out1',status=jsonb_build_object('sent',now(),'pending',null) where id='15840000-0000-4000-8000-000000000001';
select public.ingest_whatsapp_web_batch('15830000-0000-4000-8000-000000000001',jsonb_build_object('organization_address','923001234567','statuses',jsonb_build_array(jsonb_build_object('external_id','wmw.923001234567.peer.out1','status',jsonb_build_object('read',now())))));
select ok((select status->>'read' is not null from public.messages where id='15840000-0000-4000-8000-000000000001'),'Late read receipt survives disconnect');
update public.whatsapp_web_accounts set logout_pending=false where address='whatsapp-web:923001234567';
select public.begin_whatsapp_web_pairing('15800000-0000-4000-8000-000000000001','15810000-0000-4000-8000-000000000001','15830000-0000-4000-8000-000000000004','923001234567','qr');
select public.apply_whatsapp_web_session_event('15830000-0000-4000-8000-000000000004','15800000-0000-4000-8000-000000000001','923001234567','connected');
select public.apply_whatsapp_web_session_event('15830000-0000-4000-8000-000000000001','15800000-0000-4000-8000-000000000001','923001234567','logged_out');
select is((select status from public.organizations_addresses where address='whatsapp-web:923001234567'),'connected','Old session cannot disconnect a newer generation');
select ok((select pg_get_triggerdef(oid) like '%whatsapp-web%' from pg_trigger where tgname='handle_incoming_message_to_agent' and tgrelid='public.messages'::regclass),'No chatbot execution on incoming messages');
update public.agents set extra='{"role":"owner"}' where id='15820000-0000-4000-8000-000000000003';
update public.messages set status=jsonb_build_object('pending',null,'failed',now()) where id='15840000-0000-4000-8000-000000000002';
update public.conversations set assigned_agent_id=null where organization_id='15800000-0000-4000-8000-000000000001';
select lives_ok($$delete from auth.users where id='15810000-0000-4000-8000-000000000001'$$,'Removing the original pairing user does not block account deletion');
select is((select user_id from public.whatsapp_web_pairings where id='15830000-0000-4000-8000-000000000004'),null::uuid,'Pairing retains a nullable historical actor');
select ok(exists(select 1 from public.whatsapp_web_accounts where address='whatsapp-web:923001234567'),'Shared organization device survives its pairing user');
select * from finish();
rollback;
