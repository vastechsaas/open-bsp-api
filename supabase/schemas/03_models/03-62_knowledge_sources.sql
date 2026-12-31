-- Independent of provider, behavior and live activation. No row preserves legacy
-- scope; an explicit empty 'selected' row means no knowledge is available.
create table public.knowledge_agent_sources (
  organization_id uuid not null,
  agent_id uuid primary key,
  revision integer not null check (revision > 0),
  mode text not null check (mode in ('all','selected')),
  entry_ids uuid[] not null default '{}'
    check (cardinality(entry_ids) <= 500 and array_position(entry_ids,null) is null),
  document_ids uuid[] not null default '{}'
    check (cardinality(document_ids) <= 100 and array_position(document_ids,null) is null),
  actor uuid not null,
  updated_at timestamptz not null default now(),
  foreign key (organization_id,agent_id) references public.agents(organization_id,id) on delete cascade
);
alter table public.knowledge_agent_sources enable row level security;
revoke all on public.knowledge_agent_sources from public,anon,authenticated;
grant all on public.knowledge_agent_sources to service_role;
