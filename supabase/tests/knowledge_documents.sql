
begin;
update public.integration_catalogue set default_enabled=true where id='ai';
create extension if not exists pgtap with schema extensions;
set local search_path=extensions,public,auth;
select no_plan();
insert into public.organizations(id,name,extra) values
 ('10000000-0000-4000-8000-000000000105','Documents test','{}'),
 ('20000000-0000-4000-8000-000000000105','Other docs test','{}');
insert into auth.users(id,email) values
 ('30000000-0000-4000-8000-000000000105','owner105@example.test'),
 ('40000000-0000-4000-8000-000000000105','member105@example.test');
insert into public.agents(id,organization_id,user_id,name,ai,extra) values
 ('50000000-0000-4000-8000-000000000105','10000000-0000-4000-8000-000000000105','30000000-0000-4000-8000-000000000105','Owner',false,'{"role":"owner"}'),
 ('60000000-0000-4000-8000-000000000105','10000000-0000-4000-8000-000000000105','40000000-0000-4000-8000-000000000105','Member',false,'{"role":"member"}'),
 ('70000000-0000-4000-8000-000000000105','10000000-0000-4000-8000-000000000105',null,'Sandbox',true,'{"mode":"inactive","api_url":"groq","protocol":"responses","api_key":"fake"}');
select set_config('request.jwt.claim.sub','30000000-0000-4000-8000-000000000105',true);
select set_config('request.jwt.claim.role','authenticated',true);
set local role authenticated;
select throws_like($$select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','upload',p_payload:='{}')$$,'%documents_disabled%','Off by default');
reset role;
insert into public.knowledge_document_settings(organization_id,enabled) values('10000000-0000-4000-8000-000000000105',true);
set local role authenticated;
select set_config('test.doc105',public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','upload',p_payload:=
 '{"title":"FAQ","extension":"txt","bytes":20,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}')::text,true);
select is((public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','upload',p_payload:=
 '{"title":"Duplicate","extension":"txt","bytes":20,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}')->>'version'),
 current_setting('test.doc105')::jsonb->>'version','Same tenant checksum deduplicates upload');
select is((select count(*) from public.list_knowledge_documents_page('10000000-0000-4000-8000-000000000105',1,10)),1::bigint,'One document');
select is((select total_count from public.list_knowledge_documents_page('10000000-0000-4000-8000-000000000105',1,10,'FAQ')),1::bigint,'Search before total');
select is((select count(*) from public.list_knowledge_documents_page('10000000-0000-4000-8000-000000000105',2,10)),0::bigint,'Server pagination');
select throws_ok($$select public.knowledge_document_worker('claim')$$,'42501',null,'Clients cannot invoke worker');
select throws_ok($$update public.knowledge_documents set disabled=true$$,'42501',null,'No direct document writes');
reset role;
select is(public.media_storage_path_organization_id('knowledge-documents',current_setting('test.doc105')::jsonb->>'path'),
 '10000000-0000-4000-8000-000000000105'::uuid,'Documents share authoritative storage accounting');
select is(public.media_storage_path_organization_id('knowledge-documents','organizations/10000000-0000-4000-8000-000000000105/attachments/x'),
 null::uuid,'Wrong bucket prefix not attributed');
reset role;
select set_config('request.jwt.claim.role','service_role',true);
set local role service_role;
select public.knowledge_document_worker('confirm',(current_setting('test.doc105')::jsonb->>'version')::uuid,p_data:='{"bytes":20,"sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}');
select public.knowledge_document_worker('confirm',(current_setting('test.doc105')::jsonb->>'version')::uuid,p_data:='{}');
select is((select count(*) from public.knowledge_document_jobs where organization_id='10000000-0000-4000-8000-000000000105'),1::bigint,'Duplicate confirmation does not enqueue twice');
select set_config('test.claim105',public.knowledge_document_worker('claim')::text,true);
select public.knowledge_document_worker('extracted',(current_setting('test.claim105')::jsonb->'job'->>'id')::uuid,
 (current_setting('test.claim105')::jsonb->'job'->>'lease')::uuid,'{"sections":[{"ordinal":1,"label":"Page 1","text":"Shop hours are 11 to 7."}]}');
select throws_ok($$select public.knowledge_document_worker('extracted',(current_setting('test.claim105')::jsonb->'job'->>'id')::uuid,
 (current_setting('test.claim105')::jsonb->'job'->>'lease')::uuid,'{"sections":[]}')$$,'40001',null,'Stale result rejected');
reset role;
select set_config('request.jwt.claim.role','authenticated',true);
set local role authenticated;
select set_config('test.manual105',public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','manual',
 p_version:=(current_setting('test.doc105')::jsonb->>'version')::uuid,
 p_payload:='{"question":"Shop hours","answer":"11 to 7","sections":[1],"request":"80000000-0000-4000-8000-000000000105"}')::text,true);
select is(public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','manual',
 p_version:=(current_setting('test.doc105')::jsonb->>'version')::uuid,
 p_payload:='{"question":"Changed after timeout","answer":"Not duplicated","sections":[1],"request":"80000000-0000-4000-8000-000000000105"}')->>'entry',
 current_setting('test.manual105')::jsonb->>'entry','Manual request identity is stable on retry');
select throws_like($$select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','manual',
 p_version:=(current_setting('test.doc105')::jsonb->>'version')::uuid,
 p_payload:='{"question":"Bad","answer":"Bad","sections":[99],"request":"90000000-0000-4000-8000-000000000105"}')$$,'%invalid_sections%','Cannot cite nonexistent section');
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000105','Shop hours')),0::bigint,'Import does not publish');
select is((select count(*) from public.list_knowledge_document_answers_page('10000000-0000-4000-8000-000000000105',
 (current_setting('test.doc105')::jsonb->>'version')::uuid)),1::bigint,'Document-scoped answers');
select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','publish',
 p_version:=(current_setting('test.doc105')::jsonb->>'version')::uuid,p_payload:=jsonb_build_object('entries',
 jsonb_build_array(jsonb_build_object('id',current_setting('test.manual105')::jsonb->>'entry','version',1))));
select is((select answer from public.match_knowledge('10000000-0000-4000-8000-000000000105','Shop hours')),'11 to 7','Reviewed publication retrieved');
select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','disable',
 p_document:=(current_setting('test.doc105')::jsonb->>'document')::uuid,p_revision:=1);
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000105','Shop hours',true)),0::bigint,'Source disable blocks direct draft Test');
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000105','Shop hours')),0::bigint,'Source disable blocks published retrieval');
select throws_ok($$select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','enable',
 p_document:=(current_setting('test.doc105')::jsonb->>'document')::uuid,p_revision:=1)$$,'40001',null,'Stale source control rejected');
select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','enable',
 p_document:=(current_setting('test.doc105')::jsonb->>'document')::uuid,p_revision:=2);
select is((select count(*) from public.knowledge_document_events where organization_id='10000000-0000-4000-8000-000000000105'),2::bigint,'Source control history includes actor and time');
select is((select answer from public.match_knowledge('10000000-0000-4000-8000-000000000105','Shop hours')),'11 to 7','Reenable retains published version');
select throws_like($$select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','generate',
 p_version:=(current_setting('test.doc105')::jsonb->>'version')::uuid,p_payload:='{"agent":"70000000-0000-4000-8000-000000000105"}')$$,'%confirm_cost%','Explicit paid preparation consent');
select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','generate',
 p_version:=(current_setting('test.doc105')::jsonb->>'version')::uuid,p_payload:='{"agent":"70000000-0000-4000-8000-000000000105","confirm_cost":true}');
reset role;
select set_config('request.jwt.claim.role','service_role',true);
set local role service_role;
select set_config('test.gen105',public.knowledge_document_worker('claim')::text,true);
select public.knowledge_document_worker('authorize_generation',(current_setting('test.gen105')::jsonb->'job'->>'id')::uuid,
 (current_setting('test.gen105')::jsonb->'job'->>'lease')::uuid);
select throws_like($$select public.knowledge_document_worker('generated',(current_setting('test.gen105')::jsonb->'job'->>'id')::uuid,
 (current_setting('test.gen105')::jsonb->'job'->>'lease')::uuid,
 '{"items":[{"question":"Doctor hours?","answer":"Ask for the schedule","sections":[99]}]}')$$,'%invalid_citation%','Generated citation cannot leave its batch');
select public.knowledge_document_worker('generated',(current_setting('test.gen105')::jsonb->'job'->>'id')::uuid,
 (current_setting('test.gen105')::jsonb->'job'->>'lease')::uuid,
 '{"items":[{"question":"Doctor hours?","answer":"Ask for the confirmed doctor schedule","sections":[1]}],"has_more":true}');
select is((select count(*) from public.knowledge_document_answers where organization_id='10000000-0000-4000-8000-000000000105'),2::bigint,'Model creates a linked draft transactionally');
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000105','Doctor hours?',false,'70000000-0000-4000-8000-000000000105') where question='Doctor hours?'),0::bigint,'Model output not automatically published');
select throws_ok($$select public.knowledge_document_worker('generated',(current_setting('test.gen105')::jsonb->'job'->>'id')::uuid,
 (current_setting('test.gen105')::jsonb->'job'->>'lease')::uuid,'{"items":[]}')$$,'40001',null,'Duplicate completion cannot insert drafts twice');
select is((select cursor from public.knowledge_document_jobs where organization_id='10000000-0000-4000-8000-000000000105' and kind='generate'),0,'Dense batch can continue without skipping its remaining questions');
update public.knowledge_document_jobs set next_at=now() where organization_id='10000000-0000-4000-8000-000000000105' and kind='generate';
select set_config('test.gen2105',public.knowledge_document_worker('claim')::text,true);
select public.knowledge_document_worker('authorize_generation',(current_setting('test.gen2105')::jsonb->'job'->>'id')::uuid,
 (current_setting('test.gen2105')::jsonb->'job'->>'lease')::uuid);
select public.knowledge_document_worker('generated',(current_setting('test.gen2105')::jsonb->'job'->>'id')::uuid,
 (current_setting('test.gen2105')::jsonb->'job'->>'lease')::uuid,
 '{"items":[{"question":"When does the canary shop close?","answer":"7","sections":[1]}],"has_more":false}');
select is((select count(*) from public.knowledge_document_answers where organization_id='10000000-0000-4000-8000-000000000105'),3::bigint,'A later batch at the same section cursor creates distinct drafts');
update public.knowledge_document_jobs set status='processing',phase='provider_started',lease=gen_random_uuid() where kind='generate';
update public.knowledge_document_jobs set lease_until=now()-interval '1 minute' where kind='generate';
select public.knowledge_document_worker('claim');
select is((select status from public.knowledge_document_jobs where kind='generate'),'review','Expired provider call never automatically retries');
select is((select extra->>'mode' from public.agents where id='70000000-0000-4000-8000-000000000105'),'inactive','Preparation never activates an agent');
reset role;
select set_config('request.jwt.claim.role','authenticated',true);
set local role authenticated;
select set_config('test.replacement105',public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','upload',
 p_document:=(current_setting('test.doc105')::jsonb->>'document')::uuid,p_revision:=3,
 p_payload:='{"title":"FAQ v2","extension":"txt","bytes":21,"sha256":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}')::text,true);
select is((select answer from public.match_knowledge('10000000-0000-4000-8000-000000000105','Shop hours')),'11 to 7','Replacement upload preserves approved answers');
reset role;
select set_config('request.jwt.claim.role','service_role',true);
set local role service_role;
select public.knowledge_document_worker('confirm',(current_setting('test.replacement105')::jsonb->>'version')::uuid,p_data:='{"bytes":21,"sha256":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}');
select set_config('test.claim2105',public.knowledge_document_worker('claim')::text,true);
select public.knowledge_document_worker('extracted',(current_setting('test.claim2105')::jsonb->'job'->>'id')::uuid,
 (current_setting('test.claim2105')::jsonb->'job'->>'lease')::uuid,'{"sections":[{"ordinal":1,"label":"Section 1","text":"New shop hours 10 to 6."}]}');
reset role;
select set_config('request.jwt.claim.role','authenticated',true);
set local role authenticated;
select set_config('test.newentry105',public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','manual',
 p_version:=(current_setting('test.replacement105')::jsonb->>'version')::uuid,
 p_payload:='{"question":"Shop hours","answer":"10 to 6","sections":[1],"request":"a0000000-0000-4000-8000-000000000105"}')::text,true);
select is((select answer from public.match_knowledge('10000000-0000-4000-8000-000000000105','Shop hours')),'11 to 7','Unpublished replacement does not change live answer');
select throws_like($$select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','publish',
 p_version:=(current_setting('test.replacement105')::jsonb->>'version')::uuid,p_payload:=jsonb_build_object('entries',jsonb_build_array(
 jsonb_build_object('id',current_setting('test.newentry105')::jsonb->>'entry','version',1))))$$,'%confirm_replacement%','Replacing approved source answer needs explicit confirmation');
select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','publish',
 p_version:=(current_setting('test.replacement105')::jsonb->>'version')::uuid,p_payload:=jsonb_build_object('replace_older',true,'entries',jsonb_build_array(
 jsonb_build_object('id',current_setting('test.newentry105')::jsonb->>'entry','version',1))));
select is((select answer from public.match_knowledge('10000000-0000-4000-8000-000000000105','Shop hours')),'10 to 6','Confirmed publication replaces only older same-source answer');
select is((select total_count from public.list_knowledge_document_versions_page('10000000-0000-4000-8000-000000000105',(current_setting('test.doc105')::jsonb->>'document')::uuid,1,1)),2::bigint,'Version list counts before pagination');
reset role;
select set_config('request.jwt.claim.role','service_role',true);
set local role service_role;
update public.knowledge_document_jobs set status='processing',phase='pending',attempts=3,lease_until=now()-interval '1 minute'
 where version_id=(current_setting('test.replacement105')::jsonb->>'version')::uuid and kind='extract';
update public.knowledge_document_versions set state='extracting' where id=(current_setting('test.replacement105')::jsonb->>'version')::uuid;
select public.knowledge_document_worker('claim');
select is((select state from public.knowledge_document_versions where id=(current_setting('test.replacement105')::jsonb->>'version')::uuid),'failed','Exhausted lease cannot leave UI extracting forever');
update public.knowledge_document_jobs set status='queued',attempts=0,next_at=now(),actor='f0000000-0000-4000-8000-000000000105'
 where version_id=(current_setting('test.replacement105')::jsonb->>'version')::uuid and kind='extract';
update public.knowledge_document_versions set state='queued' where id=(current_setting('test.replacement105')::jsonb->>'version')::uuid;
select public.knowledge_document_worker('claim');
select is((select status from public.knowledge_document_jobs where version_id=(current_setting('test.replacement105')::jsonb->>'version')::uuid and kind='extract'),'cancelled','Revoked actor cannot process or bill');
update public.knowledge_document_jobs set updated_at=now()-interval '31 seconds'
 where version_id=(current_setting('test.replacement105')::jsonb->>'version')::uuid and kind='extract';
reset role;
select set_config('request.jwt.claim.role','authenticated',true);
set local role authenticated;
select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','retry',
 p_version:=(current_setting('test.replacement105')::jsonb->>'version')::uuid,p_payload:='{"kind":"extract"}');
select is((select actor from public.knowledge_document_jobs where version_id=(current_setting('test.replacement105')::jsonb->>'version')::uuid and kind='extract'),
 '30000000-0000-4000-8000-000000000105'::uuid,'Current authorized operator adopts retried work');
reset role;
select set_config('request.jwt.claim.role','service_role',true);
set local role service_role;
select ok(public.knowledge_document_worker('claim') is not null,'Work can recover after the original user loses access');
reset role;
select set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000105',true);
select set_config('request.jwt.claim.role','authenticated',true);
set local role authenticated;
select is((select count(*) from public.knowledge_document_versions),0::bigint,'Member cannot read original text');
select throws_like($$select * from public.list_knowledge_documents_page('10000000-0000-4000-8000-000000000105')$$,'%admin access required%','Member cannot list');
select throws_like($$select public.manage_knowledge_document('10000000-0000-4000-8000-000000000105','disable',
 p_document:=(current_setting('test.doc105')::jsonb->>'document')::uuid,p_revision:=3)$$,'%admin access required%','Member cannot control');
select set_config('request.jwt.claim.sub','30000000-0000-4000-8000-000000000105',true);
select throws_like($$select * from public.list_knowledge_documents_page('20000000-0000-4000-8000-000000000105')$$,'%admin access required%','Owner cannot list other organization');
select throws_like($$select public.manage_knowledge_document('20000000-0000-4000-8000-000000000105','manual',
 p_version:=(current_setting('test.doc105')::jsonb->>'version')::uuid,p_payload:='{}')$$,'%admin access required%','Cannot smuggle a foreign source');
select * from finish();
rollback;
