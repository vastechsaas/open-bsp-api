alter table public.api_clients add column display_name text;
alter table public.api_clients add column admin_hold boolean not null default false;
alter table public.api_clients add column revision uuid not null default gen_random_uuid();
create index api_requests_client_time on public.api_requests(organization_id,api_client_id,created_at);
create table public.api_registration_keys (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  client uuid not null,
  modulus text not null unique,
  retired_at timestamptz,
  foreign key(organization_id,client) references public.api_clients(organization_id,id) on delete cascade
);
create unique index api_current_key on public.api_registration_keys(client) where retired_at is null;
create table public.api_integration_events (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  client uuid not null,
  actor uuid not null,
  action text not null,
  key_id uuid,
  occurred_at timestamptz not null default now()
);
create index api_events_client on public.api_integration_events(organization_id,client,occurred_at desc);
alter table public.api_registration_keys enable row level security;
alter table public.api_integration_events enable row level security;
revoke all on public.api_registration_keys,public.api_integration_events from public,anon,authenticated,service_role;
