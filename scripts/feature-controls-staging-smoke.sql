-- Isolated rollback-only acceptance. Never creates messages, provider requests,
-- linked sessions, emails or persistent organization/settings changes.
begin;
insert into public.organizations(id,name) values
 ('10690000-0000-4000-8000-000000000001','Trello 106 rollback-only staging fixture');
do $$
begin
 if public.organization_feature_enabled('10690000-0000-4000-8000-000000000001','ai')
    or public.organization_feature_enabled('10690000-0000-4000-8000-000000000001','whatsapp_web') then
   raise exception 'New organization defaults must be disabled';
 end if;
 if public.ai_feature_authorization('10690000-0000-4000-8000-000000000001') is not null then
   raise exception 'Disabled AI authorized';
 end if;
 if public.authorize_feature_message_send('10690000-0000-4000-8000-000000000099') then
   raise exception 'Missing message authorized';
 end if;
 if has_function_privilege('authenticated','public.ai_feature_authorization(uuid)','execute')
    or has_function_privilege('anon','public.persist_authorized_ai_messages(uuid,bigint,jsonb)','execute') then
   raise exception 'Runtime authorization exposed';
 end if;
 if not public.ai_document_original_available('media','106-fixture') then
   raise exception 'Ordinary media access affected';
 end if;
end; $$;
insert into public.organization_integration_settings(organization_id)
 values('10690000-0000-4000-8000-000000000001');
insert into public.organization_integration_availability(organization_id,integration_id,enabled)
 values('10690000-0000-4000-8000-000000000001','ai',true);
do $$
begin
 if public.ai_feature_authorization('10690000-0000-4000-8000-000000000001') is distinct from 0::bigint then
   raise exception 'Enabled AI revision unavailable';
 end if;
end; $$;
update public.organization_integration_availability set enabled=false
 where organization_id='10690000-0000-4000-8000-000000000001' and integration_id='ai';
do $$
begin
 if public.ai_feature_authorization('10690000-0000-4000-8000-000000000001') is not null then
   raise exception 'AI disable ineffective';
 end if;
 if (select count(*) from public.persist_authorized_ai_messages('10690000-0000-4000-8000-000000000001',0,'[]'))<>0 then
   raise exception 'Disabled AI accepted output';
 end if;
end; $$;
select 'PASS: defaults, disable, stale output, private RPCs, ordinary media; no sends' as smoke_result;
rollback;
