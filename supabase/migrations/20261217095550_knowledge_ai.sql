create table "public"."knowledge_entries" (
    "id" uuid not null default gen_random_uuid(),
    "organization_id" uuid not null,
    "source_key" text,
    "version" integer not null default 1,
    "published_version" integer,
    "disabled" boolean not null default false,
    "updated_at" timestamp with time zone not null default now()
      );


alter table "public"."knowledge_entries" enable row level security;


  create table "public"."knowledge_entry_revisions" (
    "organization_id" uuid not null,
    "entry_id" uuid not null,
    "version" integer not null,
    "action" text not null,
    "restored_from" integer,
    "actor" uuid not null,
    "created_at" timestamp with time zone not null default now(),
    "question" text not null,
    "answer" text not null,
    "aliases" text[] not null,
    "tags" text[] not null,
    "category" text not null,
    "branch" text not null,
    "source" text not null
      );


alter table "public"."knowledge_entry_revisions" enable row level security;

CREATE UNIQUE INDEX knowledge_entries_organization_id_id_key ON public.knowledge_entries USING btree (organization_id, id);

CREATE UNIQUE INDEX knowledge_entries_organization_id_source_key_key ON public.knowledge_entries USING btree (organization_id, source_key);

CREATE UNIQUE INDEX knowledge_entries_pkey ON public.knowledge_entries USING btree (id);

CREATE UNIQUE INDEX knowledge_entry_revisions_pkey ON public.knowledge_entry_revisions USING btree (entry_id, version);

CREATE INDEX knowledge_page_idx ON public.knowledge_entries USING btree (organization_id, updated_at DESC, id DESC);

alter table "public"."knowledge_entries" add constraint "knowledge_entries_pkey" PRIMARY KEY using index "knowledge_entries_pkey";

alter table "public"."knowledge_entry_revisions" add constraint "knowledge_entry_revisions_pkey" PRIMARY KEY using index "knowledge_entry_revisions_pkey";

alter table "public"."knowledge_entries" add constraint "knowledge_entries_organization_id_fkey" FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE not valid;

alter table "public"."knowledge_entries" validate constraint "knowledge_entries_organization_id_fkey";

alter table "public"."knowledge_entries" add constraint "knowledge_entries_organization_id_id_key" UNIQUE using index "knowledge_entries_organization_id_id_key";

alter table "public"."knowledge_entries" add constraint "knowledge_entries_organization_id_source_key_key" UNIQUE using index "knowledge_entries_organization_id_source_key_key";

alter table "public"."knowledge_entries" add constraint "knowledge_entries_source_key_check" CHECK (((length(source_key) >= 1) AND (length(source_key) <= 120))) not valid;

alter table "public"."knowledge_entries" validate constraint "knowledge_entries_source_key_check";

alter table "public"."knowledge_entries" add constraint "knowledge_entries_version_check" CHECK ((version > 0)) not valid;

alter table "public"."knowledge_entries" validate constraint "knowledge_entries_version_check";

alter table "public"."knowledge_entry_revisions" add constraint "knowledge_entry_revisions_action_check" CHECK ((action = ANY (ARRAY['save'::text, 'publish'::text, 'disable'::text, 'restore'::text]))) not valid;

alter table "public"."knowledge_entry_revisions" validate constraint "knowledge_entry_revisions_action_check";

alter table "public"."knowledge_entry_revisions" add constraint "knowledge_entry_revisions_aliases_check" CHECK ((cardinality(aliases) <= 30)) not valid;

alter table "public"."knowledge_entry_revisions" validate constraint "knowledge_entry_revisions_aliases_check";

alter table "public"."knowledge_entry_revisions" add constraint "knowledge_entry_revisions_answer_check" CHECK (((length(btrim(answer)) >= 1) AND (length(btrim(answer)) <= 4000))) not valid;

alter table "public"."knowledge_entry_revisions" validate constraint "knowledge_entry_revisions_answer_check";

alter table "public"."knowledge_entry_revisions" add constraint "knowledge_entry_revisions_branch_check" CHECK ((length(branch) <= 120)) not valid;

alter table "public"."knowledge_entry_revisions" validate constraint "knowledge_entry_revisions_branch_check";

alter table "public"."knowledge_entry_revisions" add constraint "knowledge_entry_revisions_category_check" CHECK ((length(category) <= 80)) not valid;

alter table "public"."knowledge_entry_revisions" validate constraint "knowledge_entry_revisions_category_check";

alter table "public"."knowledge_entry_revisions" add constraint "knowledge_entry_revisions_organization_id_entry_id_fkey" FOREIGN KEY (organization_id, entry_id) REFERENCES public.knowledge_entries(organization_id, id) ON DELETE CASCADE not valid;

alter table "public"."knowledge_entry_revisions" validate constraint "knowledge_entry_revisions_organization_id_entry_id_fkey";

alter table "public"."knowledge_entry_revisions" add constraint "knowledge_entry_revisions_question_check" CHECK (((length(btrim(question)) >= 1) AND (length(btrim(question)) <= 300))) not valid;

alter table "public"."knowledge_entry_revisions" validate constraint "knowledge_entry_revisions_question_check";

alter table "public"."knowledge_entry_revisions" add constraint "knowledge_entry_revisions_source_check" CHECK ((length(source) <= 1000)) not valid;

alter table "public"."knowledge_entry_revisions" validate constraint "knowledge_entry_revisions_source_check";

alter table "public"."knowledge_entry_revisions" add constraint "knowledge_entry_revisions_tags_check" CHECK ((cardinality(tags) <= 16)) not valid;

alter table "public"."knowledge_entry_revisions" validate constraint "knowledge_entry_revisions_tags_check";

set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.change_knowledge_entry(p_organization_id uuid, p_action text, p_version integer, p_id uuid DEFAULT NULL::uuid, p_content jsonb DEFAULT NULL::jsonb, p_restore integer DEFAULT NULL::integer, p_source_key text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  e public.knowledge_entries;
  r public.knowledge_entry_revisions;
begin
  perform public.require_knowledge_admin(p_organization_id);
  if p_action is null or p_action not in ('save','publish','restore','disable') then
    raise exception 'Unknown action';
  end if;
  if p_id is null then
    if p_action <> 'save' or p_version is distinct from 0 then
      raise exception 'Create a draft first';
    end if;
    insert into public.knowledge_entries(organization_id,source_key)
    values(p_organization_id,p_source_key) on conflict (organization_id,source_key) do nothing
    returning * into e;
    if not found then
      return (select id from public.knowledge_entries where organization_id=p_organization_id and source_key=p_source_key);
    end if;
  else
    select * into e from public.knowledge_entries
    where id=p_id and organization_id=p_organization_id for update;
    if not found or e.version is distinct from p_version then
      raise serialization_failure using message='Entry changed. Refresh before editing.';
    end if;
    select * into strict r from public.knowledge_entry_revisions
    where entry_id=e.id and version=case when p_action='restore' then p_restore else e.version end;
    if p_action='restore' and r.action not in ('publish','restore') then
      raise exception 'Only published snapshots can be restored';
    end if;
    if p_action='disable' and e.disabled then raise exception 'Already disabled'; end if;
    e.version := e.version+1;
    update public.knowledge_entries
    set version=e.version, updated_at=clock_timestamp(),
        disabled=case when p_action='save' then e.disabled else p_action='disable' end,
        published_version=case when p_action in ('publish','restore') then e.version else e.published_version end
    where id=e.id;
  end if;

  if p_action='save' then
    if jsonb_typeof(p_content->'question') is distinct from 'string'
       or jsonb_typeof(p_content->'answer') is distinct from 'string'
       or octet_length(p_content::text) > 32000 then raise exception 'Invalid content'; end if;
    r.question := btrim(p_content->>'question');
    r.answer := btrim(p_content->>'answer');
    r.category := btrim(coalesce(p_content->>'category',''));
    r.branch := btrim(coalesce(p_content->>'branch',''));
    r.source := btrim(coalesce(p_content->>'source',''));
    r.aliases := array(select btrim(value) from jsonb_array_elements_text(p_content->'aliases'));
    r.tags := array(select btrim(value) from jsonb_array_elements_text(p_content->'tags'));
    if exists(select 1 from unnest(r.aliases||r.tags) x where x is null or length(x) not between 1 and 300)
    then raise exception 'Invalid variations or tags'; end if;
  end if;
  insert into public.knowledge_entry_revisions
    (organization_id,entry_id,version,action,restored_from,actor,question,answer,aliases,tags,category,branch,source)
  values (p_organization_id,e.id,e.version,p_action,case when p_action='restore' then p_restore end,
    auth.uid(),r.question,r.answer,r.aliases,r.tags,r.category,r.branch,r.source);
  return e.id;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.list_knowledge_page(p_organization_id uuid, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_search text DEFAULT ''::text, p_state text DEFAULT ''::text, p_category text DEFAULT ''::text, p_branch text DEFAULT ''::text)
 RETURNS TABLE(id uuid, version integer, published_version integer, state text, updated_at timestamp with time zone, question text, answer text, aliases text[], tags text[], category text, branch text, source text, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform public.require_knowledge_admin(p_organization_id);
  return query
  with latest as (
    select e.id,e.version,e.published_version,
      case when e.disabled then 'disabled' when e.version=e.published_version then 'published' else 'draft' end as state,
      e.updated_at,r.question,r.answer,r.aliases,r.tags,r.category,r.branch,r.source
    from public.knowledge_entries e join public.knowledge_entry_revisions r
      on r.entry_id=e.id and r.version=e.version
    where e.organization_id=p_organization_id
      and (p_category='' or lower(r.category)=lower(p_category))
      and (p_branch='' or lower(r.branch)=lower(p_branch))
      and (p_search='' or strpos(lower(concat_ws(' ',r.question,r.answer,array_to_string(r.aliases||r.tags,' '))),
           lower(btrim(p_search)))>0)
  )
  select l.*, count(*) over() from latest l
  where p_state='' or l.state=p_state
  order by l.updated_at desc,l.id desc
  limit least(50,greatest(1,p_page_size)) offset (greatest(1,p_page)::bigint-1)*least(50,greatest(1,p_page_size));
end;
$function$
;

CREATE OR REPLACE FUNCTION public.match_knowledge(p_organization_id uuid, p_question text, p_drafts boolean DEFAULT false)
 RETURNS TABLE(entry_id uuid, version integer, question text, answer text, branch text, source text, exact_match boolean, score integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  normalized text := btrim(regexp_replace(lower(left(p_question,1000)), '[[:space:][:punct:]،؟]+', ' ', 'g'));
  terms text[];
begin
  if auth.role()='service_role' then
    if p_drafts or not public.is_organization_active(p_organization_id) then
      raise insufficient_privilege;
    end if;
  else
    perform public.require_knowledge_admin(p_organization_id);
  end if;
  terms := tsvector_to_array(to_tsvector('pg_catalog.simple',normalized));
  return query
  with eligible as (
    select r.* from public.knowledge_entries e join public.knowledge_entry_revisions r
      on r.entry_id=e.id and r.version=case when p_drafts then e.version else e.published_version end
    where e.organization_id=p_organization_id and not e.disabled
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

CREATE OR REPLACE FUNCTION public.require_knowledge_admin(p_organization_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.get_authorized_orgs('admin') as scope(id) where scope.id=p_organization_id
  ) then
    raise insufficient_privilege using message='Knowledge admin access required';
  end if;
end;
$function$
;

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

create policy "admins review knowledge history"
  on "public"."knowledge_entry_revisions"
  as permissive
  for select
  to authenticated
using ((organization_id IN ( SELECT public.get_authorized_orgs('admin'::public.role) AS get_authorized_orgs)));



