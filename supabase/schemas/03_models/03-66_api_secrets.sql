create table public.api_secret_hashes(
 client uuid primary key references public.api_clients(id) on delete cascade,
 digest text not null check(length(digest)=64)
);
create table public.api_auth_windows(
 bucket text primary key,
 window_start timestamptz not null,
 attempts integer not null,
 successes integer not null default 0
);
create index api_auth_expiry on public.api_auth_windows(window_start);
alter table public.api_secret_hashes enable row level security;
alter table public.api_auth_windows enable row level security;
revoke all on public.api_secret_hashes, public.api_auth_windows from public, anon, authenticated, service_role;
