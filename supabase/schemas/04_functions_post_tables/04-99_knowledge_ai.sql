-- RPC-only writes. Every change is appended, including restores; a draft never
-- changes the version visible to an agent.
create table public.knowledge_entries (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  source_key text check (length(source_key) between 1 and 120),
  version integer not null default 1 check (version > 0),
  published_version integer,
  disabled boolean not null default false,
  updated_at timestamptz not null default now(),
  unique (organization_id,source_key),
  unique (organization_id,id)
);
create index knowledge_page_idx on public.knowledge_entries(organization_id,updated_at desc,id desc);

create table public.knowledge_entry_revisions (
  organization_id uuid not null,
  entry_id uuid not null,
  version integer not null,
  action text not null check (action in ('save','publish','disable','restore')),
  restored_from integer,
  actor uuid not null,
  created_at timestamptz not null default now(),
  question text not null check (length(btrim(question)) between 1 and 300),
  answer text not null check (length(btrim(answer)) between 1 and 4000),
  aliases text[] not null check (cardinality(aliases) <= 30),
  tags text[] not null check (cardinality(tags) <= 16),
  category text not null check (length(category) <= 80),
  branch text not null check (length(branch) <= 120),
  source text not null check (length(source) <= 1000),
  primary key (entry_id,version),
  foreign key (organization_id,entry_id) references public.knowledge_entries(organization_id,id) on delete cascade
);
alter table public.knowledge_entries enable row level security;
alter table public.knowledge_entry_revisions enable row level security;
revoke all on public.knowledge_entries,public.knowledge_entry_revisions from anon,authenticated;
grant select on public.knowledge_entry_revisions to authenticated;
create policy "admins review knowledge history" on public.knowledge_entry_revisions
for select to authenticated using (organization_id in (select public.get_authorized_orgs('admin')));

create function public.require_knowledge_admin(p_organization_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_integration_available(p_organization_id,'ai') or auth.uid() is null or not exists (
    select 1 from public.get_authorized_orgs('admin') as scope(id) where scope.id=p_organization_id
  ) then
    raise insufficient_privilege using message='Knowledge admin access required';
  end if;
end;
$$;

create function public.change_knowledge_entry(
  p_organization_id uuid, p_action text, p_version integer,
  p_id uuid default null, p_content jsonb default null,
  p_restore integer default null, p_source_key text default null
) returns uuid language plpgsql security definer set search_path = '' as $$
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
$$;

create function public.list_knowledge_page(
  p_organization_id uuid, p_page integer default 1, p_page_size integer default 10,
  p_search text default '', p_state text default '', p_category text default '', p_branch text default ''
) returns table(id uuid,version integer,published_version integer,state text,updated_at timestamptz,
  question text,answer text,aliases text[],tags text[],category text,branch text,source text,total_count bigint)
language plpgsql stable security definer set search_path = '' as $$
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
$$;

-- Return a bounded candidate set, never expose draft selection to the live runtime.
create function public.match_knowledge(
  p_organization_id uuid, p_question text, p_drafts boolean default false,p_agent_id uuid default null
) returns table(entry_id uuid,version integer,question text,answer text,branch text,
  source text,exact_match boolean,score integer)
language plpgsql stable security definer set search_path = '' as $$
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
$$;

revoke execute on function public.require_knowledge_admin(uuid) from public,anon;
grant execute on function public.require_knowledge_admin(uuid) to authenticated;

revoke execute on function public.change_knowledge_entry(uuid,text,integer,uuid,jsonb,integer,text) from public,anon;
grant execute on function public.change_knowledge_entry(uuid,text,integer,uuid,jsonb,integer,text) to authenticated;

revoke execute on function public.list_knowledge_page(uuid,integer,integer,text,text,text,text) from public,anon;
grant execute on function public.list_knowledge_page(uuid,integer,integer,text,text,text,text) to authenticated;

revoke execute on function public.match_knowledge(uuid,text,boolean,uuid) from public,anon;
grant execute on function public.match_knowledge(uuid,text,boolean,uuid) to authenticated,service_role;
