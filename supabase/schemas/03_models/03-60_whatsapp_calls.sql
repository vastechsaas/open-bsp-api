-- Incoming Cloud API calls only. Absent settings are disabled, including for
-- existing organizations. SDP and browser ownership live in a private table.
create table public.whatsapp_call_settings (
  organization_id uuid not null,
  organization_address text not null,
  enabled boolean not null default false,
  capability_confirmed boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (organization_id, organization_address),
  foreign key (organization_id, organization_address)
    references public.organizations_addresses(organization_id, address) on delete cascade
);

create table public.whatsapp_calls (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  organization_address text not null,
  provider_call_id text not null check (length(provider_call_id) between 1 and 256),
  contact_address text not null check (length(contact_address) between 1 and 256),
  conversation_id uuid,
  answering_agent_id uuid,
  state text not null check (state in ('ringing','claimed','negotiating','active','ending','uncertain','ended')),
  outcome text check (outcome in ('completed','failed','rejected','unknown')),
  revision bigint not null default 0,
  created_at timestamptz not null default now(),
  ring_expires_at timestamptz not null,
  accepted_at timestamptz,
  ended_at timestamptz,
  unique (organization_id, organization_address, provider_call_id),
  foreign key (organization_id, organization_address)
    references public.organizations_addresses(organization_id, address) on delete cascade,
  foreign key (organization_id, conversation_id)
    references public.conversations(organization_id, id) on delete set null (conversation_id),
  foreign key (organization_id, answering_agent_id)
    references public.agents(organization_id, id) on delete set null (answering_agent_id)
);
create index whatsapp_calls_history_idx on public.whatsapp_calls(organization_id, created_at desc, id desc);
create index whatsapp_calls_conversation_idx on public.whatsapp_calls(organization_id, conversation_id, created_at desc, id desc);
create index whatsapp_calls_pending_idx on public.whatsapp_calls(ring_expires_at) where state <> 'ended';
create unique index whatsapp_calls_one_agent_session_idx on public.whatsapp_calls(organization_id,answering_agent_id)
  where answering_agent_id is not null and state in ('claimed','negotiating','active','ending');

create table public.whatsapp_call_sessions (
  call_id uuid primary key references public.whatsapp_calls(id) on delete cascade,
  offer text check (octet_length(offer) <= 131072),
  answer text check (octet_length(answer) <= 131072),
  user_id uuid references auth.users(id) on delete set null,
  session_hash text,
  lease_until timestamptz,
  pending_action_id uuid,
  expires_at timestamptz not null,
  cleanup_attempts integer not null default 0,
  next_cleanup_at timestamptz not null default now()
);

create table public.whatsapp_call_events (
  call_id uuid not null references public.whatsapp_calls(id) on delete cascade,
  identity text not null,
  event_type text not null check (event_type in ('connect','terminate')),
  provider_at timestamptz not null,
  received_at timestamptz not null default now(),
  primary key (call_id, identity)
);

create table public.whatsapp_call_actions (
  id uuid primary key,
  call_id uuid not null references public.whatsapp_calls(id) on delete cascade,
  user_id uuid,
  session_hash text,
  action text not null check (action in ('pre_accept','accept','reject','terminate')),
  payload_hash text not null,
  state text not null default 'reserved' check (state in ('reserved','succeeded','failed','uncertain')),
  reserved_at timestamptz not null default now(),
  finished_at timestamptz,
  error_category text check (error_category in ('credentials','provider','timeout','network'))
);
create index whatsapp_call_actions_call_idx on public.whatsapp_call_actions(call_id, reserved_at);

alter table public.whatsapp_call_settings enable row level security;
alter table public.whatsapp_calls enable row level security;
alter table public.whatsapp_call_sessions enable row level security;
alter table public.whatsapp_call_events enable row level security;
alter table public.whatsapp_call_actions enable row level security;
revoke all on public.whatsapp_call_settings, public.whatsapp_calls,
  public.whatsapp_call_sessions, public.whatsapp_call_events, public.whatsapp_call_actions from anon, authenticated;
grant select on public.whatsapp_calls to authenticated;
grant all on public.whatsapp_call_settings, public.whatsapp_calls,
  public.whatsapp_call_sessions, public.whatsapp_call_events, public.whatsapp_call_actions to service_role;
