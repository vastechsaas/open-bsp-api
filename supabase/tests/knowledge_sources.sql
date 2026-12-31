begin;
create extension if not exists pgtap with schema extensions;
set local search_path=extensions,public,auth;
select no_plan();
update public.integration_catalogue set default_enabled=true where id='ai';
insert into public.organizations(id,name,extra) values
 ('10000000-0000-4000-8000-000000000110','Knowledge sources','{}'),
 ('20000000-0000-4000-8000-000000000110','Other knowledge','{}');
insert into auth.users(id,email) values
 ('30000000-0000-4000-8000-000000000110','source-owner@example.test'),
 ('40000000-0000-4000-8000-000000000110','source-member@example.test');
insert into public.agents(id,organization_id,user_id,name,ai,extra) values
 ('50000000-0000-4000-8000-000000000110','10000000-0000-4000-8000-000000000110','30000000-0000-4000-8000-000000000110','Owner',false,'{"role":"owner"}'),
 ('60000000-0000-4000-8000-000000000110','10000000-0000-4000-8000-000000000110','40000000-0000-4000-8000-000000000110','Member',false,'{"role":"member"}'),
 ('70000000-0000-4000-8000-000000000110','10000000-0000-4000-8000-000000000110',null,'FAQ',true,'{"mode":"inactive","model":"preserve","knowledge":{"enabled":false}}'),
 ('80000000-0000-4000-8000-000000000110','20000000-0000-4000-8000-000000000110',null,'Other FAQ',true,'{}');
select set_config('request.jwt.claim.sub','30000000-0000-4000-8000-000000000110',true);
select set_config('request.jwt.claim.role','authenticated',true);
set local role authenticated;
select is(public.get_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110')->>'mode','all','Existing agents retain all mode');
select is(public.get_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110')->>'revision','0','Initial revision');
select set_config('test.hours',public.change_knowledge_entry('10000000-0000-4000-8000-000000000110','save',0,null,
 '{"question":"Shop hours?","answer":"11 to 10","aliases":["Hours","Timing"]}')::text,true);
select public.change_knowledge_entry('10000000-0000-4000-8000-000000000110','publish',1,current_setting('test.hours')::uuid);
select set_config('test.sunday',public.change_knowledge_entry('10000000-0000-4000-8000-000000000110','save',0,null,
 '{"question":"Sunday hours?","answer":"3 to 10"}')::text,true);
select public.change_knowledge_entry('10000000-0000-4000-8000-000000000110','publish',1,current_setting('test.sunday')::uuid);
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000110','hours',false,'70000000-0000-4000-8000-000000000110')),2::bigint,'Default knowledge available');
select public.save_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',0,'selected');
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000110','hours',false,'70000000-0000-4000-8000-000000000110')),0::bigint,'Empty selection does not fall back to all');
select public.save_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',1,'selected',array[current_setting('test.hours')::uuid,current_setting('test.hours')::uuid]);
select is(jsonb_array_length(public.get_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110')->'entry_ids'),1,'Duplicate IDs normalized');
select is((select answer from public.match_knowledge('10000000-0000-4000-8000-000000000110','hours',false,'70000000-0000-4000-8000-000000000110')),'11 to 10','Only selected answer retrieved');
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000110','Sunday',true,'70000000-0000-4000-8000-000000000110')),0::bigint,'Draft flag cannot widen selected sources');
select throws_like($$select public.save_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',1,'all')$$,'%selection changed%','Stale update rejected');
select throws_like($$select public.save_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',2,'selected',array['90000000-0000-4000-8000-000000000110'::uuid])$$,'%source unavailable%','Unknown entry rejected');
select throws_like($$select public.get_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','80000000-0000-4000-8000-000000000110')$$,'%agent unavailable%','Foreign agent denied');
select throws_like($$select public.get_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','50000000-0000-4000-8000-000000000110')$$,'%agent unavailable%','Human agent denied');
select throws_like($$select * from public.knowledge_agent_sources$$,'%permission denied%','Direct selection table is private');
select throws_like($$select public.save_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',2,'invalid')$$,'%Invalid knowledge selection%','Invalid mode denied');
select throws_like($$select public.save_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',2,'selected',array_fill(gen_random_uuid(),array[501]))$$,'%Invalid knowledge selection%','Entry limit enforced');
select throws_like($$select public.save_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',2,'selected',array[null::uuid])$$,'%Invalid knowledge selection%','Null IDs denied');

-- Candidate restriction must happen before the fixed retrieval limit.
do $$begin for i in 1..20 loop
 perform public.change_knowledge_entry('10000000-0000-4000-8000-000000000110','save',0,null,
   jsonb_build_object('question','Shop hours '||i,'answer','Not selected','aliases',jsonb_build_array('Hours')));
end loop; end$$;
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000110','Hours',true,'70000000-0000-4000-8000-000000000110')),1::bigint,'Scope applied before candidate cap');
select is((select count(*) from public.list_knowledge_sources_page('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',1,10)),10::bigint,'Source pagination');
select is((select total_count from public.list_knowledge_sources_page('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',1,10,'Sunday')),1::bigint,'Source search before count');
select is((select count(*) from public.list_knowledge_sources_page('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',3,10)),2::bigint,'Final source page');
select ok((select total_count from public.list_knowledge_review_page('10000000-0000-4000-8000-000000000110',1,1))>0,'Review returns totals');
select ok(exists(select 1 from public.list_knowledge_review_page('10000000-0000-4000-8000-000000000110',1,50) where kind='duplicate'),'Same answers flagged duplicate');
select ok(exists(select 1 from public.list_knowledge_review_page('10000000-0000-4000-8000-000000000110',1,50,'Shop hours?') where kind='possible_conflict'),'Different answers flagged for review');
select is((select count(*) from public.list_knowledge_review_page('10000000-0000-4000-8000-000000000110',1,500)),50::bigint,'Review cap');
select is((select count(*) from public.list_knowledge_review_page('10000000-0000-4000-8000-000000000110',1,10,'absent-question')),0::bigint,'Review search');
select is((select extra->>'model' from public.agents where id='70000000-0000-4000-8000-000000000110'),'preserve','Provider configuration unchanged');
select is((select extra->>'mode' from public.agents where id='70000000-0000-4000-8000-000000000110'),'inactive','Saving selection does not activate agent');

-- Document selection includes approved answers, never extraction drafts.
reset role;
insert into public.knowledge_documents(id,organization_id,title,updated_by) values
 ('90000000-0000-4000-8000-000000000110','10000000-0000-4000-8000-000000000110','Selected document','30000000-0000-4000-8000-000000000110');
insert into public.knowledge_document_versions(id,organization_id,document_id,number,extension,bytes,sha256,path,state,created_by) values
 ('a0000000-0000-4000-8000-000000000110','10000000-0000-4000-8000-000000000110','90000000-0000-4000-8000-000000000110',1,'txt',1,repeat('a',64),'knowledge-sources-test.txt','ready','30000000-0000-4000-8000-000000000110');
insert into public.knowledge_document_answers(organization_id,entry_id,version_id,sections)
 values('10000000-0000-4000-8000-000000000110',current_setting('test.sunday')::uuid,'a0000000-0000-4000-8000-000000000110',array[1]);
set local role authenticated;
select public.save_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',2,'selected','{}',array['90000000-0000-4000-8000-000000000110'::uuid]);
select is((select answer from public.match_knowledge('10000000-0000-4000-8000-000000000110','Sunday',false,'70000000-0000-4000-8000-000000000110')),'3 to 10','Selected document published answer');
reset role;
update public.knowledge_documents set disabled=true where id='90000000-0000-4000-8000-000000000110';
set local role authenticated;
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000110','Sunday',false,'70000000-0000-4000-8000-000000000110')),0::bigint,'Disabled document not recovered through binding');
select public.save_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',3,'selected');
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000110','hours',false,'70000000-0000-4000-8000-000000000110')),0::bigint,'Revocation effective next lookup');
select set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000110',true);
select throws_like($$select public.get_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110')$$,'%admin access required%','Member cannot inspect bindings');
select throws_like($$select * from public.list_knowledge_review_page('10000000-0000-4000-8000-000000000110')$$,'%admin access required%','Member cannot review content');
select throws_like($$select public.save_knowledge_agent_sources('10000000-0000-4000-8000-000000000110','70000000-0000-4000-8000-000000000110',4,'all')$$,'%admin access required%','Member cannot change scope');
reset role;
select set_config('request.jwt.claim.role','service_role',true);
set local role service_role;
select throws_ok($$select * from public.match_knowledge('10000000-0000-4000-8000-000000000110','hours')$$,'42501',null,'Live lookup requires agent identity');
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000110','hours',false,'70000000-0000-4000-8000-000000000110')),0::bigint,'Live service respects empty selection');
select throws_ok($$select * from public.match_knowledge('10000000-0000-4000-8000-000000000110','hours',false,'80000000-0000-4000-8000-000000000110')$$,'42501',null,'Live foreign agent rejected');
select throws_ok($$select * from public.match_knowledge('10000000-0000-4000-8000-000000000110','hours',true,'70000000-0000-4000-8000-000000000110')$$,'42501',null,'Live service cannot preview drafts');
reset role;
select * from finish();
rollback;
