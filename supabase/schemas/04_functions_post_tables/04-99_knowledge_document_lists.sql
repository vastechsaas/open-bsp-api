
create function public.list_knowledge_document_versions_page(p_organization_id uuid,p_document uuid,p_page integer default 1,p_page_size integer default 10)
returns table(id uuid,number integer,state text,error_code text,created_at timestamptz,total_count bigint)
language plpgsql stable security definer set search_path='' as $$
begin
 perform public.require_knowledge_admin(p_organization_id);
 return query select v.id,v.number,v.state,v.error_code,v.created_at,count(*) over() from public.knowledge_document_versions v
 where v.organization_id=p_organization_id and v.document_id=p_document order by v.number desc,v.id desc
 limit least(50,greatest(1,p_page_size)) offset (greatest(1,p_page)::bigint-1)*least(50,greatest(1,p_page_size));
end; $$;
revoke execute on function public.list_knowledge_document_versions_page(uuid,uuid,integer,integer) from public,anon;
grant execute on function public.list_knowledge_document_versions_page(uuid,uuid,integer,integer) to authenticated;

create function public.list_knowledge_document_answers_page(p_organization_id uuid,p_version uuid,p_page integer default 1,p_page_size integer default 10,
 p_search text default '',p_state text default '',p_category text default '',p_branch text default '')
returns table(id uuid,version integer,published_version integer,state text,updated_at timestamptz,
 question text,answer text,aliases text[],tags text[],category text,branch text,source text,conflicts bigint,total_count bigint)
language plpgsql stable security definer set search_path='' as $$
begin
 perform public.require_knowledge_admin(p_organization_id);
 return query with latest as(
 select e.id,e.version,e.published_version,case when e.disabled then 'disabled' when e.version=e.published_version then 'published' else 'draft' end state,
 e.updated_at,r.question,r.answer,r.aliases,r.tags,r.category,r.branch,r.source,
 (select count(*) from public.knowledge_entries other join public.knowledge_entry_revisions snap on snap.entry_id=other.id and snap.version=other.published_version
 where other.organization_id=p_organization_id and other.id<>e.id and not other.disabled and lower(btrim(snap.question))=lower(btrim(r.question))) conflicts
 from public.knowledge_entries e join public.knowledge_entry_revisions r on r.entry_id=e.id and r.version=e.version
 join public.knowledge_document_answers link on link.entry_id=e.id
 where e.organization_id=p_organization_id and link.version_id=p_version
 and (p_category='' or lower(r.category)=lower(p_category)) and (p_branch='' or lower(r.branch)=lower(p_branch))
 and (p_search='' or strpos(lower(concat_ws(' ',r.question,r.answer,array_to_string(r.aliases||r.tags,' '))),lower(btrim(p_search)))>0)
 ) select l.*,count(*) over() from latest l where p_state='' or l.state=p_state order by l.updated_at desc,l.id desc
 limit least(50,greatest(1,p_page_size)) offset (greatest(1,p_page)::bigint-1)*least(50,greatest(1,p_page_size));
end; $$;
revoke execute on function public.list_knowledge_document_answers_page(uuid,uuid,integer,integer,text,text,text,text) from public,anon;
grant execute on function public.list_knowledge_document_answers_page(uuid,uuid,integer,integer,text,text,text,text) to authenticated;
