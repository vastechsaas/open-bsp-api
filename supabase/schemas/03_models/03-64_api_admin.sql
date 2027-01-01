alter table public.api_limits add column revision uuid;

create table public.api_admin_events (
  request_id uuid primary key,
  organization_id uuid not null,
  actor_id uuid not null,
  occurred_at timestamptz not null default now(),
  action text not null check (action in ('settings','top_up')),
  reason text not null,
  before_state jsonb not null,
  after_state jsonb not null
);
create index api_admin_events_org_time on public.api_admin_events(organization_id,occurred_at desc);
alter table public.api_admin_events enable row level security;
revoke all on public.api_admin_events from public, anon, authenticated, service_role;
