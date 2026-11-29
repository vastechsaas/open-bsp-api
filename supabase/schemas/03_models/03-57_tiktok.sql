-- TikTok credentials never enter the tenant-readable address extra or webhooks.
create table public.tiktok_credentials (
  organization_id uuid not null,
  address text not null,
  open_id text not null unique,
  access_token text not null,
  refresh_token text not null,
  expires_at timestamptz not null,
  refresh_expires_at timestamptz not null,
  revision bigint not null default 1,
  refresh_lease_until timestamptz not null default '-infinity',
  primary key (organization_id,address),
  foreign key (organization_id,address) references public.organizations_addresses(organization_id,address) on delete cascade
);
create table public.tiktok_oauth_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  redirect_uri text not null,
  expires_at timestamptz not null default now()+interval '10 minutes',
  consumed_at timestamptz,
  result_address text
);
create table public.tiktok_threads (
  organization_id uuid not null,
  address text not null,
  contact_address text not null,
  provider_conversation_id text not null,
  last_incoming_at timestamptz,
  primary key (organization_id,address,contact_address),
  foreign key (organization_id,address) references public.organizations_addresses(organization_id,address) on delete cascade
);
create table public.tiktok_dispatch_attempts (
  message_id uuid primary key references public.messages(id) on delete cascade,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  phase text not null check (phase in ('prepared','sending','accepted','failed','uncertain')),
  started_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.tiktok_credentials enable row level security;
alter table public.tiktok_oauth_requests enable row level security;
alter table public.tiktok_threads enable row level security;
alter table public.tiktok_dispatch_attempts enable row level security;
revoke all on public.tiktok_credentials, public.tiktok_oauth_requests, public.tiktok_threads, public.tiktok_dispatch_attempts from public,anon,authenticated;
grant all on public.tiktok_credentials, public.tiktok_oauth_requests, public.tiktok_threads, public.tiktok_dispatch_attempts to service_role;
