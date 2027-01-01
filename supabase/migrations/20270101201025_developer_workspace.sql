set check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.developer_api_enabled(p_organization_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select public.is_organization_active(p_organization_id) and exists(
 select from public.api_limits l join public.agents a using(organization_id)
 where l.organization_id=p_organization_id and l.enabled and a.user_id=auth.uid() and not a.ai
 and a.extra->>'role'='owner' and (a.extra->'invitation' is null or a.extra->'invitation'->>'status'='accepted'))
$function$
;

CREATE OR REPLACE FUNCTION public.developer_api_usage(p_organization_id uuid)
 RETURNS TABLE(available bigint, reserved bigint, daily_cap integer, monthly_cap integer, zone text, daily_used bigint, monthly_used bigint, integrations bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if public.developer_api_enabled(p_organization_id) is not true then raise insufficient_privilege; end if;
 return query select l.available_credits,l.reserved_credits,l.daily_cap,l.monthly_cap,l.accounting_timezone,
 u.today,u.monthly,(select count(*) from public.api_clients c where c.organization_id=l.organization_id)
 from public.api_limits l cross join lateral (
 select count(*) filter(where r.created_at>=date_trunc('day',now(),l.accounting_timezone)) today,count(*) monthly
 from public.api_requests r where r.organization_id=l.organization_id and r.created_at>=date_trunc('month',now(),l.accounting_timezone)
 ) u where l.organization_id=p_organization_id;
end $function$
;

CREATE OR REPLACE FUNCTION public.list_developer_messages_page(p_organization_id uuid, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_search text DEFAULT NULL::text)
 RETURNS TABLE(request_id uuid, created_at timestamp with time zone, integration text, status text, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n integer:=least(50,greatest(1,coalesce(p_page_size,10)));
begin
 if public.developer_api_enabled(p_organization_id) is not true then raise insufficient_privilege; end if;
 return query select r.id,r.created_at,coalesce(c.display_name,c.client_id),r.status,count(*) over()
 from public.api_requests r join public.api_clients c on c.organization_id=r.organization_id and c.id=r.api_client_id
 where r.organization_id=p_organization_id and (nullif(trim(p_search),'') is null or r.id::text=trim(p_search)
 or coalesce(c.display_name,c.client_id) ilike '%'||trim(p_search)||'%')
 order by r.created_at desc,r.id desc limit n offset (greatest(1,p_page)::bigint-1)*n;
end $function$
;
revoke execute on function public.developer_api_enabled(uuid),public.developer_api_usage(uuid),public.list_developer_messages_page(uuid,integer,integer,text) from public,anon,service_role;
grant execute on function public.developer_api_enabled(uuid),public.developer_api_usage(uuid),public.list_developer_messages_page(uuid,integer,integer,text) to authenticated;


