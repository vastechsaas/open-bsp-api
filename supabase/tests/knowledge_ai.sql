begin;
-- This suite tests knowledge behavior with the module enabled. Default/off
-- behavior is covered independently by organization_feature_controls.sql.
update public.integration_catalogue set default_enabled=true where id='ai';
create extension if not exists pgtap with schema extensions;
set local search_path=extensions,public,auth;
select no_plan();
insert into public.organizations (id,name,extra) values
 ('10000000-0000-4000-8000-000000000104','Knowledge test','{}'),
 ('20000000-0000-4000-8000-000000000104','Other test','{}');
insert into auth.users(id,email) values
 ('30000000-0000-4000-8000-000000000104','owner104@example.test'),
 ('40000000-0000-4000-8000-000000000104','member104@example.test');
insert into public.agents (organization_id,user_id,name,ai,extra) values
 ('10000000-0000-4000-8000-000000000104','30000000-0000-4000-8000-000000000104','Owner',false,'{"role":"owner"}'),
 ('10000000-0000-4000-8000-000000000104','40000000-0000-4000-8000-000000000104','Member',false,'{"role":"member"}');
select set_config('request.jwt.claim.sub','30000000-0000-4000-8000-000000000104',true);
select set_config('request.jwt.claim.role','authenticated',true);
set local role authenticated;
select set_config('test.entry',public.change_knowledge_entry('10000000-0000-4000-8000-000000000104','save',0,null,
 '{"question":"Shop hours","answer":"11 to 7","aliases":["shop timing","اوقات"],"category":"Hours","branch":"DHA"}',
 null,'optica.hours')::text,true);
select is(public.change_knowledge_entry('10000000-0000-4000-8000-000000000104','save',0,null,
 '{"question":"Second import","answer":"Ignored"}',null,'optica.hours'),current_setting('test.entry')::uuid,'Source key deduplicates import');
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000104','shop timing')),0::bigint,'Draft not public');
select ok((select exact_match from public.match_knowledge('10000000-0000-4000-8000-000000000104','SHOP timing?',true)),'Normalized alias');
select ok((select exact_match from public.match_knowledge('10000000-0000-4000-8000-000000000104','اوقات؟',true)),'Urdu alias');
select public.change_knowledge_entry('10000000-0000-4000-8000-000000000104','publish',1,current_setting('test.entry')::uuid);
select public.change_knowledge_entry('10000000-0000-4000-8000-000000000104','save',2,current_setting('test.entry')::uuid,'{"question":"Shop hours","answer":"Pending change"}');
select is((select answer from public.match_knowledge('10000000-0000-4000-8000-000000000104','hours')),'11 to 7','Live snapshot retained');
select is((select answer from public.match_knowledge('10000000-0000-4000-8000-000000000104','hours',true)),'Pending change','Preview latest');
select throws_like($$select public.change_knowledge_entry('10000000-0000-4000-8000-000000000104','publish',2,current_setting('test.entry')::uuid)$$,
 '%Entry changed%','Reject stale edits');
select public.change_knowledge_entry('10000000-0000-4000-8000-000000000104','disable',3,current_setting('test.entry')::uuid);
select is((select count(*) from public.match_knowledge('10000000-0000-4000-8000-000000000104','hours',true)),0::bigint,'Disabled not matched');
select public.change_knowledge_entry('10000000-0000-4000-8000-000000000104','restore',4,current_setting('test.entry')::uuid,null,2);
select is((select version from public.match_knowledge('10000000-0000-4000-8000-000000000104','hours')),5,'Restore creates publication');
do $$begin
  for i in 1..53 loop
    perform public.change_knowledge_entry('10000000-0000-4000-8000-000000000104','save',0,null,
      jsonb_build_object('question','Location '||i,'answer','Test'));
  end loop;
end$$;
select is((select count(*) from public.list_knowledge_page('10000000-0000-4000-8000-000000000104',1,500)),50::bigint,'Capped');
select is((select count(*) from public.list_knowledge_page('10000000-0000-4000-8000-000000000104',2,50)),4::bigint,'Last page');
select is((select total_count from public.list_knowledge_page('10000000-0000-4000-8000-000000000104',1,10,'timing','published','hours','dha')),1::bigint,'Filters before counts');
select throws_like($$select * from public.list_knowledge_page('20000000-0000-4000-8000-000000000104')$$,
 '%admin access required%','Tenant isolation');
select throws_like($$update public.knowledge_entry_revisions set answer='tamper'$$,'%permission denied%','Immutable');
select set_config('request.jwt.claim.sub','40000000-0000-4000-8000-000000000104',true);
select throws_like($$select public.change_knowledge_entry('10000000-0000-4000-8000-000000000104','disable',5,current_setting('test.entry')::uuid)$$,'%admin access required%','Member denied');
select is((select count(*) from public.knowledge_entry_revisions),0::bigint,'Private history');
select throws_like($$select * from public.match_knowledge('10000000-0000-4000-8000-000000000104','hours',true)$$,'%admin access required%','Private preview');
reset role;
select set_config('request.jwt.claim.role','service_role',true);
set local role service_role;
select throws_ok($$select * from public.match_knowledge('10000000-0000-4000-8000-000000000104','hours',true)$$,'42501',null,'Live service cannot preview');
select throws_ok($$select * from public.match_knowledge('10000000-0000-4000-8000-000000000104','hours')$$,'42501',null,'Service requires an agent-scoped lookup');
select * from finish();
rollback;
