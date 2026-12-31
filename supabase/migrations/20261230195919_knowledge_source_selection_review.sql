drop function if exists "public"."match_knowledge"(p_organization_id uuid, p_question text, p_drafts boolean);


  create table "public"."knowledge_agent_sources" (
    "organization_id" uuid not null,
    "agent_id" uuid not null,
    "revision" integer not null,
    "mode" text not null,
    "entry_ids" uuid[] not null default '{}'::uuid[],
    "document_ids" uuid[] not null default '{}'::uuid[],
    "actor" uuid not null,
    "updated_at" timestamp with time zone not null default now()
      );


alter table "public"."knowledge_agent_sources" enable row level security;

CREATE UNIQUE INDEX knowledge_agent_sources_pkey ON public.knowledge_agent_sources USING btree (agent_id);

alter table "public"."knowledge_agent_sources" add constraint "knowledge_agent_sources_pkey" PRIMARY KEY using index "knowledge_agent_sources_pkey";

alter table "public"."knowledge_agent_sources" add constraint "knowledge_agent_sources_document_ids_check" CHECK (((cardinality(document_ids) <= 100) AND (array_position(document_ids, NULL::uuid) IS NULL))) not valid;

alter table "public"."knowledge_agent_sources" validate constraint "knowledge_agent_sources_document_ids_check";

alter table "public"."knowledge_agent_sources" add constraint "knowledge_agent_sources_entry_ids_check" CHECK (((cardinality(entry_ids) <= 500) AND (array_position(entry_ids, NULL::uuid) IS NULL))) not valid;

alter table "public"."knowledge_agent_sources" validate constraint "knowledge_agent_sources_entry_ids_check";

alter table "public"."knowledge_agent_sources" add constraint "knowledge_agent_sources_mode_check" CHECK ((mode = ANY (ARRAY['all'::text, 'selected'::text]))) not valid;

alter table "public"."knowledge_agent_sources" validate constraint "knowledge_agent_sources_mode_check";

alter table "public"."knowledge_agent_sources" add constraint "knowledge_agent_sources_organization_id_agent_id_fkey" FOREIGN KEY (organization_id, agent_id) REFERENCES public.agents(organization_id, id) ON DELETE CASCADE not valid;

alter table "public"."knowledge_agent_sources" validate constraint "knowledge_agent_sources_organization_id_agent_id_fkey";

alter table "public"."knowledge_agent_sources" add constraint "knowledge_agent_sources_revision_check" CHECK ((revision > 0)) not valid;

alter table "public"."knowledge_agent_sources" validate constraint "knowledge_agent_sources_revision_check";

set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.get_knowledge_agent_sources(p_organization_id uuid, p_agent_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare result jsonb;
begin
  perform public.require_knowledge_admin(p_organization_id);
  perform public.require_knowledge_agent(p_organization_id,p_agent_id);
  select jsonb_build_object('revision',s.revision,'mode',s.mode,'entry_ids',s.entry_ids,
    'document_ids',s.document_ids,'updated_at',s.updated_at)
    into result from public.knowledge_agent_sources s
    where s.organization_id=p_organization_id and s.agent_id=p_agent_id;
  return coalesce(result,jsonb_build_object('revision',0,'mode','all','entry_ids','[]'::jsonb,
    'document_ids','[]'::jsonb,'updated_at',null));
end;
$function$
;

CREATE OR REPLACE FUNCTION public.list_knowledge_review_page(p_organization_id uuid, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_search text DEFAULT ''::text)
 RETURNS TABLE(id uuid, other_id uuid, question text, other_question text, answer text, other_answer text, branch text, other_branch text, source text, other_source text, kind text, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform public.require_knowledge_admin(p_organization_id);
  return query
  with current_answers as materialized (
    select e.id,r.question,r.answer,r.aliases,r.branch,r.source from public.knowledge_entries e
      join public.knowledge_entry_revisions r on r.entry_id=e.id and r.version=e.version
    where e.organization_id=p_organization_id and not e.disabled
  ), labels as materialized (
    select distinct a.id,btrim(regexp_replace(lower(x),'[[:space:][:punct:]،؟]+',' ','g')) as label
    from current_answers a cross join lateral unnest(array_append(a.aliases,a.question)) x
  ), pairs as (
    select distinct a.id as first_id,b.id as second_id from labels a join labels b
      on a.label=b.label and a.id<b.id and a.label<>''
  ), results as (
    select a.id,b.id as other_id,a.question,b.question as other_question,a.answer,b.answer as other_answer,
      a.branch,b.branch as other_branch,a.source,b.source as other_source,
      case when btrim(regexp_replace(lower(a.answer),'[[:space:]]+',' ','g'))=
        btrim(regexp_replace(lower(b.answer),'[[:space:]]+',' ','g')) then 'duplicate' else 'possible_conflict' end as kind
    from pairs p join current_answers a on a.id=p.first_id join current_answers b on b.id=p.second_id
    where (a.branch='' or b.branch='' or lower(a.branch)=lower(b.branch))
      and (coalesce(p_search,'')='' or strpos(lower(a.question||' '||b.question),lower(btrim(p_search)))>0)
  )
  select r.*,count(*) over() from results r order by r.kind,r.id,r.other_id
  limit least(50,greatest(1,p_page_size)) offset (greatest(1,p_page)::bigint-1)*least(50,greatest(1,p_page_size));
end;
$function$
;

CREATE OR REPLACE FUNCTION public.list_knowledge_sources_page(p_organization_id uuid, p_agent_id uuid, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_search text DEFAULT ''::text, p_kind text DEFAULT 'qa'::text)
 RETURNS TABLE(id uuid, title text, state text, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform public.require_knowledge_admin(p_organization_id);
  perform public.require_knowledge_agent(p_organization_id,p_agent_id);
  if p_kind not in ('qa','document') or p_kind is null then raise exception 'Invalid source kind'; end if;
  return query
  with sources as (
    select e.id,r.question as title,
      case when e.disabled then 'disabled' when e.version=e.published_version then 'published' else 'draft' end as state
    from public.knowledge_entries e join public.knowledge_entry_revisions r
      on r.entry_id=e.id and r.version=e.version
    where p_kind='qa' and e.organization_id=p_organization_id
    union all
    select d.id,d.title,case when d.disabled then 'disabled' else 'document' end
    from public.knowledge_documents d where p_kind='document' and d.organization_id=p_organization_id
  )
  select s.id,s.title,s.state,count(*) over() from sources s
  where coalesce(p_search,'')='' or strpos(lower(s.title),lower(btrim(p_search)))>0
  order by lower(s.title),s.id
  limit least(50,greatest(1,p_page_size)) offset (greatest(1,p_page)::bigint-1)*least(50,greatest(1,p_page_size));
end;
$function$
;

CREATE OR REPLACE FUNCTION public.match_knowledge(p_organization_id uuid, p_question text, p_drafts boolean DEFAULT false, p_agent_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(entry_id uuid, version integer, question text, answer text, branch text, source text, exact_match boolean, score integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  normalized text := btrim(regexp_replace(lower(left(p_question,1000)), '[[:space:][:punct:]،؟]+', ' ', 'g'));
  terms text[];
  selection public.knowledge_agent_sources;
begin
  if auth.role()='service_role' then
    if not public.organization_feature_enabled(p_organization_id,'ai') or p_drafts or p_agent_id is null or not public.is_organization_active(p_organization_id) then
      raise insufficient_privilege;
    end if;
  else
    perform public.require_knowledge_admin(p_organization_id);
  end if;
  if p_agent_id is not null then
    perform public.require_knowledge_agent(p_organization_id,p_agent_id);
    select * into selection from public.knowledge_agent_sources s
      where s.organization_id=p_organization_id and s.agent_id=p_agent_id;
  end if;
  terms := tsvector_to_array(to_tsvector('pg_catalog.simple',normalized));
  return query
  with eligible as (
    select r.* from public.knowledge_entries e join public.knowledge_entry_revisions r
      on r.entry_id=e.id and r.version=case when p_drafts then e.version else e.published_version end
    where e.organization_id=p_organization_id and not e.disabled
      and (coalesce(selection.mode,'all')='all' or e.id=any(selection.entry_ids)
        or exists(select 1 from public.knowledge_document_answers a
          join public.knowledge_document_versions v on v.id=a.version_id
          where a.entry_id=e.id and v.document_id=any(selection.document_ids)))
      and not exists(select 1 from public.knowledge_document_answers l
        join public.knowledge_document_versions v on v.id=l.version_id
        join public.knowledge_documents d on d.id=v.document_id
        where l.entry_id=e.id and d.disabled)
  ), ranked as (
    select r.*,
      exists(select 1 from unnest(array_append(r.aliases,r.question)) a
        where btrim(regexp_replace(lower(a),'[[:space:][:punct:]،؟]+',' ','g'))=normalized) as hit,
      (select count(*)::integer from unnest(terms) t where t not in
        ('i','what','the','is','in','where','to','of','do','you','a','your','are','please','an','at','my','can','for','me','about','how','ka','ki','hai','kya','کیا','ہے')
        and t=any(tsvector_to_array(to_tsvector('pg_catalog.simple',
          concat_ws(' ',r.question,r.branch,array_to_string(r.aliases||r.tags,' ')))))) as matches
    from eligible r
  )
  select t.entry_id,t.version,t.question,t.answer,t.branch,t.source,t.hit,t.matches
  from ranked t where t.hit or t.matches>0
  order by t.hit desc,t.matches desc,t.entry_id limit 12;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.require_knowledge_agent(p_organization_id uuid, p_agent_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not exists(select 1 from public.agents a
    where a.organization_id=p_organization_id and a.id=p_agent_id and a.ai and a.user_id is null
      and coalesce(a.extra->>'kind','') not in ('external_chatbot','chatbot_runtime')
      and coalesce(a.extra->>'protocol','chat_completions') in ('responses','chat_completions')) then
    raise insufficient_privilege using message='Knowledge agent unavailable';
  end if;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.save_knowledge_agent_sources(p_organization_id uuid, p_agent_id uuid, p_revision integer, p_mode text, p_entry_ids uuid[] DEFAULT '{}'::uuid[], p_document_ids uuid[] DEFAULT '{}'::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare current_revision integer;
begin
  perform public.require_knowledge_admin(p_organization_id);
  perform public.require_knowledge_agent(p_organization_id,p_agent_id);
  if p_mode is null or p_mode not in ('all','selected') or p_revision is null or p_revision<0
    or p_entry_ids is null or p_document_ids is null or cardinality(p_entry_ids)>500
    or cardinality(p_document_ids)>100 or array_position(p_entry_ids,null) is not null
    or array_position(p_document_ids,null) is not null then raise exception 'Invalid knowledge selection'; end if;
  -- The agent lock serializes first saves as well as updates. No agent row is changed.
  perform 1 from public.agents a where a.organization_id=p_organization_id and a.id=p_agent_id for update;
  select s.revision into current_revision from public.knowledge_agent_sources s
    where s.organization_id=p_organization_id and s.agent_id=p_agent_id for update;
  if coalesce(current_revision,0)<>p_revision then
    raise serialization_failure using message='Knowledge selection changed. Refresh before editing.';
  end if;
  if exists(select 1 from unnest(p_entry_ids) x where not exists(
       select 1 from public.knowledge_entries e where e.organization_id=p_organization_id and e.id=x))
    or exists(select 1 from unnest(p_document_ids) x where not exists(
       select 1 from public.knowledge_documents d where d.organization_id=p_organization_id and d.id=x)) then
    raise insufficient_privilege using message='Knowledge source unavailable';
  end if;
  insert into public.knowledge_agent_sources(organization_id,agent_id,revision,mode,entry_ids,document_ids,actor)
    values(p_organization_id,p_agent_id,p_revision+1,p_mode,
      case when p_mode='all' then '{}'::uuid[] else array(select distinct x from unnest(p_entry_ids) x order by x) end,
      case when p_mode='all' then '{}'::uuid[] else array(select distinct x from unnest(p_document_ids) x order by x) end,
      auth.uid())
    on conflict (agent_id) do update set revision=excluded.revision,mode=excluded.mode,
      entry_ids=excluded.entry_ids,document_ids=excluded.document_ids,actor=excluded.actor,updated_at=clock_timestamp();
  return public.get_knowledge_agent_sources(p_organization_id,p_agent_id);
end;
$function$
;

grant references on table "public"."knowledge_agent_sources" to "service_role";

grant trigger on table "public"."knowledge_agent_sources" to "service_role";

grant truncate on table "public"."knowledge_agent_sources" to "service_role";

-- Explicit RPC ACLs: migra omits function privilege changes.

revoke all on public.knowledge_agent_sources from public,anon,authenticated;
grant all on public.knowledge_agent_sources to service_role;
revoke execute on function public.require_knowledge_agent(uuid,uuid) from public,anon,authenticated,service_role;
revoke execute on function public.get_knowledge_agent_sources(uuid,uuid) from public,anon,service_role;
revoke execute on function public.save_knowledge_agent_sources(uuid,uuid,integer,text,uuid[],uuid[]) from public,anon,service_role;
revoke execute on function public.list_knowledge_sources_page(uuid,uuid,integer,integer,text,text) from public,anon,service_role;
revoke execute on function public.list_knowledge_review_page(uuid,integer,integer,text) from public,anon,service_role;
grant execute on function public.get_knowledge_agent_sources(uuid,uuid),
 public.save_knowledge_agent_sources(uuid,uuid,integer,text,uuid[],uuid[]),
 public.list_knowledge_sources_page(uuid,uuid,integer,integer,text,text),
 public.list_knowledge_review_page(uuid,integer,integer,text) to authenticated;
revoke execute on function public.match_knowledge(uuid,text,boolean,uuid) from public,anon;
grant execute on function public.match_knowledge(uuid,text,boolean,uuid) to authenticated,service_role;



