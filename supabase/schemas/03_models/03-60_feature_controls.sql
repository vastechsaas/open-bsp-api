-- Internal provenance for AI output, including organization welcome messages.
-- Keeps already-produced output fenced across disable/re-enable transitions.
create table public.ai_message_authorizations (
  message_id uuid primary key references public.messages(id) on delete cascade,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  control_revision bigint not null
);
create index ai_message_authorizations_org_idx on public.ai_message_authorizations(organization_id);
alter table public.ai_message_authorizations enable row level security;
revoke all on public.ai_message_authorizations from public,anon,authenticated;
grant all on public.ai_message_authorizations to service_role;
