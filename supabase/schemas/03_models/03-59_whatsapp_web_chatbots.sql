-- Private routing/control state. Credentials and customer content remain in
-- existing protected configuration/message stores, never in routing jobs.
create table public.whatsapp_web_bot_accounts (
  organization_id uuid not null,
  address text not null,
  node_company_id text not null check (node_company_id ~ '^[0-9]+$'),
  enabled boolean not null default false,
  revision bigint not null default 1 check (revision > 0 and revision<=9007199254740991),
  acknowledged_revision bigint not null default 0,
  generation uuid not null,
  connected boolean not null default false,
  configuration_request_id uuid not null,
  updated_at timestamptz not null default now(),
  checked_at timestamptz not null default now(),
  primary key (organization_id,address),
  foreign key (organization_id,address)
    references public.whatsapp_web_accounts(organization_id,address) on delete cascade
);

create table public.whatsapp_web_bot_jobs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  address text not null,
  kind text not null check (kind in ('state','inbound')),
  revision bigint not null check (revision > 0),
  generation uuid not null,
  connected boolean not null,
  reset_session boolean not null default false,
  source_message_id uuid references public.messages(id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending','processing','reconciling','succeeded','failed','cancelled')),
  attempts integer not null default 0 check (attempts between 0 and 5),
  lease_until timestamptz,
  next_attempt_at timestamptz not null default now(),
  result jsonb,
  last_error text,
  created_at timestamptz not null default clock_timestamp(),
  foreign key (organization_id,address)
    references public.whatsapp_web_bot_accounts(organization_id,address) on delete cascade,
  check ((kind='inbound') = (source_message_id is not null))
);
create unique index whatsapp_web_bot_state_revision_idx
  on public.whatsapp_web_bot_jobs(organization_id,address,revision) where kind='state';
create unique index whatsapp_web_bot_inbound_message_idx
  on public.whatsapp_web_bot_jobs(source_message_id) where kind='inbound';
create index whatsapp_web_bot_jobs_due_idx
  on public.whatsapp_web_bot_jobs(kind,next_attempt_at,id)
  where status in ('pending','processing','reconciling');

create table public.whatsapp_web_bot_outputs (
  request_id uuid primary key,
  organization_id uuid not null,
  address text not null,
  node_dispatch_id text not null check (node_dispatch_id ~ '^[0-9]+$'),
  node_conversation_id text not null check (node_conversation_id ~ '^[0-9]+$'),
  message_id uuid not null unique references public.messages(id) on delete cascade,
  revision bigint not null,
  generation uuid not null,
  ownership_revision text not null check (ownership_revision ~ '^[0-9]+$'),
  kind text not null default 'reply' check (kind in ('reply','takeover_notice')),
  payload_hash text not null check (payload_hash ~ '^[a-f0-9]{64}$'),
  created_at timestamptz not null default now(),
  foreign key (organization_id,address)
    references public.whatsapp_web_bot_accounts(organization_id,address) on delete cascade,
  unique (organization_id,address,node_dispatch_id)
);

alter table public.whatsapp_web_bot_accounts enable row level security;
alter table public.whatsapp_web_bot_jobs enable row level security;
alter table public.whatsapp_web_bot_outputs enable row level security;
revoke all on public.whatsapp_web_bot_accounts,public.whatsapp_web_bot_jobs,
  public.whatsapp_web_bot_outputs from public,anon,authenticated;
grant all on public.whatsapp_web_bot_accounts,public.whatsapp_web_bot_jobs,
  public.whatsapp_web_bot_outputs to service_role;
