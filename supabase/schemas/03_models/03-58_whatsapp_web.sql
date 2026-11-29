-- Private control plane. Neither QR artifacts nor WhatsApp session keys live here.
create table public.whatsapp_web_pairings (
  id uuid primary key,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,
  phone_number text not null check (phone_number ~ '^[1-9][0-9]{7,14}$'),
  method text not null check (method in ('qr','code')),
  phase text not null default 'new' check (phase in ('new','starting','pairing','paired','unknown','cancelled','failed','expired')),
  bridge_session_id text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now()+interval '10 minutes'
);
create index whatsapp_web_pairings_org_idx on public.whatsapp_web_pairings(organization_id,created_at desc);
create unique index whatsapp_web_pairings_active_phone_idx on public.whatsapp_web_pairings(phone_number) where phase in ('new','starting','pairing','unknown');
create table public.whatsapp_web_accounts (
  organization_id uuid not null,
  address text not null,
  phone_number text not null unique check (phone_number ~ '^[1-9][0-9]{7,14}$'),
  pairing_id uuid not null references public.whatsapp_web_pairings(id),
  control_revision bigint not null default 1,
  link_connected boolean not null default true,
  logout_pending boolean not null default false,
  primary key(organization_id,address),
  foreign key(organization_id,address) references public.organizations_addresses(organization_id,address) on delete cascade
);
create table public.whatsapp_web_dispatches (
  message_id uuid primary key references public.messages(id) on delete cascade,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  address text not null,
  account_revision bigint not null,
  external_id text,
  phase text not null default 'prepared' check (phase in ('prepared','deferred','submitting','sent','failed','uncertain')),
  preparations integer not null default 1,
  lease_until timestamptz not null default now()+interval '2 minutes',
  next_attempt_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index whatsapp_web_dispatch_due_idx on public.whatsapp_web_dispatches(next_attempt_at) where phase in ('prepared','deferred','submitting');
alter table public.whatsapp_web_pairings enable row level security;
alter table public.whatsapp_web_accounts enable row level security;
alter table public.whatsapp_web_dispatches enable row level security;
revoke all on public.whatsapp_web_pairings,public.whatsapp_web_accounts,public.whatsapp_web_dispatches from public,anon,authenticated;
grant all on public.whatsapp_web_pairings,public.whatsapp_web_accounts,public.whatsapp_web_dispatches to service_role;
