-- Preserve saved content but do not expose the disabled AI workspace via REST.
create policy "AI availability for knowledge history" on public.knowledge_entry_revisions as restrictive
for select to authenticated using(public.is_integration_available(organization_id,'ai'));

create policy "AI availability for document originals" on storage.objects as restrictive
for select to authenticated,anon using(public.ai_document_original_available(bucket_id,name));
create policy "AI availability for document settings" on public.knowledge_document_settings as restrictive
for select to authenticated using(public.is_integration_available(organization_id,'ai'));
create policy "AI availability for documents" on public.knowledge_documents as restrictive
for select to authenticated using(public.is_integration_available(organization_id,'ai'));
create policy "AI availability for document versions" on public.knowledge_document_versions as restrictive
for select to authenticated using(public.is_integration_available(organization_id,'ai'));
create policy "AI availability for document jobs" on public.knowledge_document_jobs as restrictive
for select to authenticated using(public.is_integration_available(organization_id,'ai'));
create policy "AI availability for document provenance" on public.knowledge_document_answers as restrictive
for select to authenticated using(public.is_integration_available(organization_id,'ai'));
