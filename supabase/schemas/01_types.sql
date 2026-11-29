create type public.direction as enum ('incoming', 'outgoing', 'internal');

create type public.service as enum (
  'whatsapp',
  'instagram',  'whatsapp-web',
  'local',
  'slack',
  'discord',
  'teams'
);

create type public.webhook_operation as enum ('insert', 'update');

create type public.webhook_table as enum (
  'messages',
  'conversations',
  'organizations_addresses',
  'contacts',
  'contacts_addresses',
  'logs'
);

create type public.role as enum ('owner', 'admin', 'supervisor', 'member', 'agent');

create type public.campaign_audience_type as enum (
  'all_contacts',
  'active_24h',
  'csv_upload'
);
