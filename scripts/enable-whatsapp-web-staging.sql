begin;
do $enable$
declare organization record; previous_enabled boolean; previous_revision bigint; receipt jsonb := '[]'::jsonb;
begin
  -- One-time operator-approved staging data backfill. Record the actual database
  -- operator, not a forged user session. Normal UI saves keep their existing RPC audit.
  for organization in select id from public.organizations order by id loop
    insert into public.organization_integration_settings(organization_id) values(organization.id) on conflict do nothing;
    select revision into previous_revision from public.organization_integration_settings where organization_id=organization.id for update;
    select coalesce(a.enabled,c.default_enabled) into previous_enabled from public.integration_catalogue c left join public.organization_integration_availability a on a.integration_id=c.id and a.organization_id=organization.id where c.id='whatsapp_web';
    if previous_enabled is null then raise exception 'WhatsApp Web catalogue entry missing'; end if;
    if previous_enabled then continue; end if;
    insert into public.organization_integration_availability(organization_id,integration_id,enabled) values(organization.id,'whatsapp_web',true) on conflict(organization_id,integration_id) do update set enabled=true;
    update public.organization_integration_settings set revision=revision+1,updated_at=now() where organization_id=organization.id;
    receipt:=receipt||jsonb_build_array(jsonb_build_object('organization_id',organization.id,'before_enabled',previous_enabled,'after_enabled',true,'before_revision',previous_revision,'after_revision',previous_revision+1));
    perform realtime.send('{}'::jsonb,'integration-availability','integration-availability:'||organization.id::text,true);
  end loop;
  perform set_config('openbsp.whatsapp_web_rollout',jsonb_build_object('source','User-approved Codex staging rollout','operator',session_user,'recorded_at',now(),'changes',receipt)::text,true);
end;
$enable$;
select json_build_object('organizations',(select count(*) from public.organizations),'enabled',(select count(*) from public.organization_integration_availability where integration_id='whatsapp_web' and enabled),'default_enabled',(select default_enabled from public.integration_catalogue where id='whatsapp_web'),'receipt',current_setting('openbsp.whatsapp_web_rollout')::jsonb);
commit;
