-- Read-only affected state and safety fingerprints; no keys or message content.
select json_build_object(
 'catalogue',(select json_agg(t) from public.integration_catalogue t),
 'settings',(select json_agg(t) from public.organization_integration_settings t),
 'availability',(select json_agg(t) from public.organization_integration_availability t),
 'organizations',(select json_agg(id) from public.organizations),
 'agent_fingerprints',(select json_agg(json_build_object('id',id,'organization',organization_id,'hash',md5(extra::text))) from public.agents where ai),
 'bot_bindings',(select json_agg(json_build_object('organization',organization_id,'address',organization_address,'hash',md5(to_jsonb(t)::text))) from public.chatbot_node_bridges t),
 'qr_accounts',(select json_agg(json_build_object('organization',organization_id,'address',address,'hash',md5(to_jsonb(t)::text))) from public.whatsapp_web_accounts t),
 'documents',(select json_agg(t) from public.knowledge_document_settings t)
) as state;
