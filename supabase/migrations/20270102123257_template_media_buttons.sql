set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.api_media_preflight(p_org uuid, p_client text, p_version text, p_event text, p_sender text, p_template uuid, p_language text, p_recipient text, p_variables jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare token text;
begin
  if p_version is null or public.template_token_guard(p_client,repeat('0',64),null,p_version)->>'org' is distinct from p_org::text
    then return '{"error":"invalid_token"}'; end if;
  if exists(select from public.api_requests where organization_id=p_org and event_id=p_event) then
    return '{"replay":true}';
  end if;
  select a.extra->>'access_token' into token from public.api_grants g
    join public.api_clients c on c.id=g.api_client_id and c.organization_id=g.organization_id
    join public.organizations_addresses a on a.organization_id=g.organization_id and a.address=g.sender_address
    join public.api_recipient_consent s on s.organization_id=g.organization_id and s.sender_address=g.sender_address
      and s.template_id=g.template_id and s.recipient=p_recipient and s.allowed
    where g.organization_id=p_org and c.client_id=p_client and c.issuer='https://template-api.internal'
      and g.sender_address=p_sender and g.template_id=p_template and a.service='whatsapp' and a.status='connected';
  if not found then return '{"error":"forbidden"}'; end if;
  if public.api_template_snapshot(p_org,p_sender,p_template,p_language,p_variables) is null then
    return '{"error":"invalid_request"}'; end if;
  return jsonb_build_object('token',token);
end $function$
;

CREATE OR REPLACE FUNCTION public.api_valid_parts(p_components jsonb, p_vars jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  h jsonb := (p_vars->>'_header')::jsonb;
  buttons jsonb := coalesce((p_vars->>'_buttons')::jsonb,'{}');
  c jsonb; b jsonb; k text; expected text; i int:=0;
  seen_header boolean:=false; seen_buttons boolean:=false;
begin
  if jsonb_typeof(buttons)<>'object' then return false; end if;
  for c in select value from jsonb_array_elements(p_components) loop
    case lower(c->>'type')
    when 'header' then
      if seen_header then return false; end if;
      seen_header:=true;
      expected:=lower(c->>'format');
      if expected='text' then
        if h is not null or coalesce(c->>'text','') like '%{{%' then return false; end if;
      elsif expected in ('image','video','document') then
        if h is null or h->>'type' is distinct from expected or (h ? 'id')=(h ? 'link') then return false; end if;
      else return false; end if;
    when 'buttons' then
      if seen_buttons or jsonb_typeof(c->'buttons') is distinct from 'array' then return false; end if;
      seen_buttons:=true;
      for b in select value from jsonb_array_elements(c->'buttons') loop
        k:=i::text;
        i:=i+1;
        expected:=lower(b->>'type');
        if expected='url' and right(b->>'url',5)='{{1}}' then
          if b->>'url' !~ '^https://[^/{}]+/[^{}]*\{\{1\}\}$' then return false; end if;
        elsif expected='quick_reply' then null;
        elsif expected='phone_number' or (expected='url' and b->>'url' not like '%{{%') then continue;
        else return false; end if;
        if buttons->k->>'type' is distinct from expected then return false; end if;
        buttons:=buttons-k;
      end loop;
    when 'body','footer' then null;
    else return false;
    end case;
  end loop;
  return (seen_header or h is null) and buttons='{}'::jsonb;
exception when invalid_text_representation then return false;
end $function$
;

CREATE OR REPLACE FUNCTION public.api_template_snapshot(p_org uuid, p_sender text, p_template uuid, p_lang text, p_vars jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t public.message_templates; body_text text; keys text[]; n integer;
begin
  select * into t from public.message_templates where id=p_template and organization_id=p_org
    and organization_address=p_sender and language=p_lang and status='approved' for share;
  if not found or jsonb_typeof(p_vars) is distinct from 'object' or jsonb_typeof(t.components)<>'array'
    or not public.api_valid_parts(t.components,p_vars)
    or (select count(*) from jsonb_array_elements(t.components) x where lower(x->>'type')='body')<>1 then return null; end if;
  p_vars:=p_vars-'_header'-'_buttons';
  select x->>'text' into body_text from jsonb_array_elements(t.components) x where lower(x->>'type')='body';
  if nullif(trim(body_text),'') is null or regexp_replace(body_text,'\{\{[1-9][0-9]?\}\}','','g') like '%{{%' then return null; end if;
  select array_agg(distinct m[1]) into keys from regexp_matches(body_text,'\{\{([1-9][0-9]?)\}\}','g') m;
  n:=coalesce(cardinality(keys),0);
  if (select count(*) from jsonb_object_keys(p_vars))<>n or exists(
    select from generate_series(1,n) i where not (i::text=any(keys)) or not (p_vars ? i::text)
  ) or exists(select from jsonb_each(p_vars) v where jsonb_typeof(v.value)<>'string'
    or length(trim(p_vars->>v.key)) not between 1 and 1024 or p_vars->>v.key ~ '[[:cntrl:]]') then return null; end if;
  return jsonb_build_object('name',t.name,'components',t.components,'category',t.category);
end $function$
;

revoke execute on function public.api_valid_parts(jsonb,jsonb) from public,anon,authenticated,service_role;
revoke execute on function public.api_media_preflight(uuid,text,text,text,text,uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.api_media_preflight(uuid,text,text,text,text,uuid,text,text,jsonb) to service_role;


