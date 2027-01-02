-- #109. Private by default: no organization is provisioned by this migration.
create table public.api_limits (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  enabled boolean not null default false,
  accounting_timezone text not null default 'UTC',
  daily_cap integer not null default 0 check (daily_cap >= 0),
  monthly_cap integer not null default 0 check (monthly_cap >= 0),
  available_credits bigint not null default 0 check (available_credits >= 0),
  reserved_credits bigint not null default 0 check (reserved_credits >= 0)
);

create table public.api_clients (
  organization_id uuid not null references public.organizations(id) on delete cascade,
  id uuid primary key default gen_random_uuid(),
  issuer text not null check (issuer ~ '^https://[^[:space:]]+$'),
  client_id text not null check (length(btrim(client_id)) between 1 and 255),
  scopes text[] not null default '{}' check (
    scopes <@ array['templates:send','messages:read']::text[] and array_position(scopes,null) is null
  ),
  status text not null default 'suspended' check (status in ('active','suspended','revoked')),
  unique (issuer,client_id),
  unique (organization_id,id)
);

-- The sender must match the approved template's actual account, even inside a tenant.
create unique index message_templates_api_binding
  on public.message_templates(organization_id,id,organization_address);

create table public.api_grants (
  organization_id uuid not null,
  api_client_id uuid not null,
  sender_address text not null,
  template_id uuid not null,
  primary key (organization_id,api_client_id,sender_address,template_id),
  foreign key (organization_id,api_client_id)
    references public.api_clients(organization_id,id) on delete cascade,
  foreign key (organization_id,template_id,sender_address)
    references public.message_templates(organization_id,id,organization_address) on delete cascade
);

create table public.api_requests (
  organization_id uuid not null,
  id uuid primary key default gen_random_uuid(),
  api_client_id uuid not null,
  event_id text not null check (event_id ~ '^[A-Za-z0-9_.:-]{1,128}$'),
  provider_message_id text unique,
  template_snapshot jsonb,
  sender_address text not null,
  template_id uuid not null,
  language text not null,
  recipient text not null check (recipient ~ '^[+][1-9][0-9]{6,14}$'),
  variables jsonb not null check (jsonb_typeof(variables) = 'object'),
  status text not null default 'queued'
    check (status in ('queued','held','accepted','delivered','failed','uncertain')),
  created_at timestamptz not null default now(),
  unique (organization_id,id),
  unique (organization_id,event_id),
  foreign key (organization_id,api_client_id) references public.api_clients(organization_id,id),
  foreign key (organization_id) references public.organizations(id) on delete cascade
);
create index api_requests_period on public.api_requests(organization_id,created_at);

create table public.api_recipient_consent (
  organization_id uuid not null,
  sender_address text not null,
  template_id uuid not null,
  recipient text not null check (recipient ~ '^[+][1-9][0-9]{6,14}$'),
  allowed boolean not null,
  evidence_ref text not null check(length(btrim(evidence_ref)) between 1 and 200),
  observed_at timestamptz not null,
  primary key (organization_id,sender_address,template_id,recipient),
  foreign key (organization_id,template_id) references public.message_templates(organization_id,id) on delete cascade,
  foreign key (organization_id,sender_address) references public.organizations_addresses(organization_id,address) on delete cascade
);
alter table public.api_recipient_consent enable row level security;
revoke all on public.api_recipient_consent from public,anon,authenticated,service_role;

create table public.api_outbox (
  lease_until timestamptz,
  organization_id uuid not null,
  request_id uuid primary key,
  state text not null default 'pending' check (state in ('pending','held','published','dead')),
  created_at timestamptz not null default now(),
  foreign key (organization_id,request_id) references public.api_requests(organization_id,id) on delete cascade
);
create index api_outbox_pending on public.api_outbox(created_at,request_id) where state='pending';

create table public.api_credit_ledger (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.api_limits(organization_id) on delete cascade,
  request_id uuid,
  entry_type text not null check (entry_type in ('top_up','reserve','release','settle')),
  amount bigint not null check (amount > 0),
  created_at timestamptz not null default now(),
  check ((entry_type='top_up') = (request_id is null)),
  check (entry_type='top_up' or amount=1),
  foreign key (organization_id,request_id) references public.api_requests(organization_id,id) on delete cascade,
  unique (request_id,entry_type)
);
create unique index api_credit_terminal on public.api_credit_ledger(request_id)
  where entry_type in ('release','settle');
create index api_credit_history on public.api_credit_ledger(organization_id,created_at,id);

-- No browser policies. Only narrowly scoped server RPCs can access these rows.
alter table public.api_limits enable row level security;
revoke all on public.api_limits from public,anon,authenticated,service_role;
alter table public.api_clients enable row level security;
revoke all on public.api_clients from public,anon,authenticated,service_role;
alter table public.api_grants enable row level security;
revoke all on public.api_grants from public,anon,authenticated,service_role;
alter table public.api_requests enable row level security;
revoke all on public.api_requests from public,anon,authenticated,service_role;
alter table public.api_outbox enable row level security;
revoke all on public.api_outbox from public,anon,authenticated,service_role;
alter table public.api_credit_ledger enable row level security;
revoke all on public.api_credit_ledger from public,anon,authenticated,service_role;
