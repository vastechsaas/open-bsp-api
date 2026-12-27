set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.claim_whatsapp_call(p_call_id uuid, p_session uuid, p_expected_revision bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.whatsapp_calls; s public.whatsapp_call_sessions; actor uuid; session_key text;
begin
  if p_session is null or p_expected_revision is null or p_expected_revision<0 then raise exception 'Session and revision required' using errcode='22023'; end if;
  select * into c from public.whatsapp_calls where id=p_call_id for update;
  if not found or not public.can_read_whatsapp_call(c.organization_id,c.conversation_id) then
    raise exception 'Call unavailable' using errcode='42501'; end if;
  actor:=public.get_current_human_agent_id(c.organization_id);
  -- Serialize an agent's claims across different calls as well as per-call
  -- row locking. An uncertain/ending old call must finish cleanup first.
  perform pg_advisory_xact_lock(hashtextextended(actor::text,12860));
  if exists(select 1 from public.whatsapp_calls busy where busy.organization_id=c.organization_id
    and busy.answering_agent_id=actor and busy.id<>c.id and busy.state<>'ended') then
    raise exception 'Finish the current call first' using errcode='40001'; end if;
  if not exists(select 1 from public.whatsapp_call_settings where organization_id=c.organization_id
    and organization_address=c.organization_address and enabled and capability_confirmed)
    or not exists(select 1 from public.organizations_addresses where organization_id=c.organization_id
    and address=c.organization_address and service='whatsapp' and status='connected') then
    raise exception 'Calling unavailable' using errcode='42501'; end if;
  select * into s from public.whatsapp_call_sessions where call_id=c.id for update;
  session_key:=encode(extensions.digest(convert_to(p_session::text,'UTF8'),'sha256'),'hex');
  if s.call_id is null or c.state not in ('ringing','claimed') or c.ring_expires_at<=clock_timestamp()
    or s.pending_action_id is not null then raise exception 'Call no longer answerable' using errcode='40001'; end if;
  if c.state='claimed' and s.user_id=auth.uid() and s.session_hash=session_key then
    return jsonb_build_object('call',to_jsonb(c),'offer',s.offer); end if;
  if c.revision<>p_expected_revision or (s.lease_until>clock_timestamp() and s.session_hash is distinct from session_key) then
    raise exception 'Another session has this call' using errcode='40001'; end if;
  update public.whatsapp_call_sessions set user_id=auth.uid(),session_hash=session_key,
    lease_until=least(c.ring_expires_at,clock_timestamp()+interval '45 seconds') where call_id=c.id;
  update public.whatsapp_calls set state='claimed',answering_agent_id=actor,revision=revision+1 where id=c.id returning * into c;
  return jsonb_build_object('call',to_jsonb(c),'offer',s.offer);
end;
$function$
;


