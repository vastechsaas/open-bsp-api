-- Reapply reviewed schema-source ACLs against Oracle's default grants.
revoke all on public.knowledge_entries,public.knowledge_entry_revisions from anon,authenticated;
grant select on public.knowledge_entry_revisions to authenticated;
revoke execute on function public.require_knowledge_admin(uuid) from public,anon;
grant execute on function public.require_knowledge_admin(uuid) to authenticated;
revoke execute on function public.change_knowledge_entry(uuid,text,integer,uuid,jsonb,integer,text) from public,anon;
grant execute on function public.change_knowledge_entry(uuid,text,integer,uuid,jsonb,integer,text) to authenticated;
revoke execute on function public.list_knowledge_page(uuid,integer,integer,text,text,text,text) from public,anon;
grant execute on function public.list_knowledge_page(uuid,integer,integer,text,text,text,text) to authenticated;
revoke execute on function public.match_knowledge(uuid,text,boolean) from public,anon;
grant execute on function public.match_knowledge(uuid,text,boolean) to authenticated,service_role;
revoke all on public.knowledge_document_events from public,anon,authenticated;
grant all on public.knowledge_document_events to service_role;
grant select on public.knowledge_document_events to authenticated;
revoke all on public.knowledge_document_settings,public.knowledge_documents,public.knowledge_document_versions,public.knowledge_document_jobs,public.knowledge_document_answers from public,anon,authenticated;
grant all on public.knowledge_document_settings,public.knowledge_documents,public.knowledge_document_versions,public.knowledge_document_jobs,public.knowledge_document_answers to service_role;
grant select on public.knowledge_document_settings,public.knowledge_documents,public.knowledge_document_versions,public.knowledge_document_jobs,public.knowledge_document_answers to authenticated;
revoke execute on function public.manage_knowledge_document(uuid,text,uuid,uuid,integer,jsonb) from public,anon;
grant execute on function public.manage_knowledge_document(uuid,text,uuid,uuid,integer,jsonb) to authenticated;
revoke execute on function public.list_knowledge_documents_page(uuid,integer,integer,text,text) from public,anon;
grant execute on function public.list_knowledge_documents_page(uuid,integer,integer,text,text) to authenticated;
revoke execute on function public.knowledge_document_worker(text,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.knowledge_document_worker(text,uuid,uuid,jsonb) to service_role;
revoke execute on function public.knowledge_document_orphans() from public,anon,authenticated;
grant execute on function public.knowledge_document_orphans() to service_role;
revoke execute on function public.list_knowledge_document_versions_page(uuid,uuid,integer,integer) from public,anon;
grant execute on function public.list_knowledge_document_versions_page(uuid,uuid,integer,integer) to authenticated;
revoke execute on function public.list_knowledge_document_answers_page(uuid,uuid,integer,integer,text,text,text,text) from public,anon;
grant execute on function public.list_knowledge_document_answers_page(uuid,uuid,integer,integer,text,text,text,text) to authenticated;
revoke all on public.ai_message_authorizations from public,anon,authenticated;
grant all on public.ai_message_authorizations to service_role;
revoke all on function public.ai_document_original_available(text,text) from public;
grant execute on function public.ai_document_original_available(text,text) to authenticated,anon,service_role;
revoke all on function public.organization_feature_enabled(uuid,text),public.ai_feature_authorization(uuid),
  public.persist_authorized_ai_messages(uuid,bigint,jsonb),public.authorize_feature_message_send(uuid),
  public.enforce_outgoing_feature_controls(),public.apply_feature_availability_change() from public,anon,authenticated;
grant execute on function public.organization_feature_enabled(uuid,text),public.ai_feature_authorization(uuid),
  public.persist_authorized_ai_messages(uuid,bigint,jsonb),public.authorize_feature_message_send(uuid) to service_role;
