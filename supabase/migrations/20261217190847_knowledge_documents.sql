


  create table "public"."knowledge_document_answers" (
    "organization_id" uuid not null,
    "entry_id" uuid not null,
    "version_id" uuid not null,
    "sections" integer[] not null,
    "imported_at" timestamp with time zone not null default now()
      );



alter table "public"."knowledge_document_answers" enable row level security;



  create table "public"."knowledge_document_events" (
    "id" uuid not null default gen_random_uuid(),
    "organization_id" uuid not null,
    "document_id" uuid not null,
    "action" text not null,
    "actor" uuid not null,
    "recorded_at" timestamp with time zone not null default now()
      );



alter table "public"."knowledge_document_events" enable row level security;



  create table "public"."knowledge_document_jobs" (
    "id" uuid not null default gen_random_uuid(),
    "organization_id" uuid not null,
    "version_id" uuid not null,
    "kind" text not null,
    "status" text not null default 'queued'::text,
    "phase" text not null default 'pending'::text,
    "cursor" integer not null default 0,
    "calls" integer not null default 0,
    "attempts" integer not null default 0,
    "lease" uuid,
    "lease_until" timestamp with time zone,
    "next_at" timestamp with time zone not null default now(),
    "error_code" text,
    "agent_id" uuid,
    "actor" uuid not null,
    "updated_at" timestamp with time zone not null default now()
      );



alter table "public"."knowledge_document_jobs" enable row level security;



  create table "public"."knowledge_document_settings" (
    "organization_id" uuid not null,
    "enabled" boolean not null default false
      );



alter table "public"."knowledge_document_settings" enable row level security;



  create table "public"."knowledge_document_versions" (
    "id" uuid not null default gen_random_uuid(),
    "organization_id" uuid not null,
    "document_id" uuid not null,
    "number" integer not null,
    "extension" text not null,
    "bytes" integer not null,
    "sha256" text not null,
    "path" text not null,
    "state" text not null default 'uploading'::text,
    "error_code" text,
    "sections" jsonb not null default '[]'::jsonb,
    "created_by" uuid not null,
    "created_at" timestamp with time zone not null default now()
      );



alter table "public"."knowledge_document_versions" enable row level security;



  create table "public"."knowledge_documents" (
    "id" uuid not null default gen_random_uuid(),
    "organization_id" uuid not null,
    "title" text not null,
    "category" text not null default ''::text,
    "branch" text not null default ''::text,
    "note" text not null default ''::text,
    "disabled" boolean not null default false,
    "revision" integer not null default 1,
    "updated_by" uuid not null,
    "updated_at" timestamp with time zone not null default now()
      );



alter table "public"."knowledge_documents" enable row level security;


CREATE UNIQUE INDEX knowledge_document_answers_pkey ON public.knowledge_document_answers USING btree (entry_id);


CREATE UNIQUE INDEX knowledge_document_events_pkey ON public.knowledge_document_events USING btree (id);


CREATE UNIQUE INDEX knowledge_document_jobs_pkey ON public.knowledge_document_jobs USING btree (id);


CREATE UNIQUE INDEX knowledge_document_jobs_version_id_kind_key ON public.knowledge_document_jobs USING btree (version_id, kind);


CREATE INDEX knowledge_document_queue_idx ON public.knowledge_document_jobs USING btree (next_at, id) WHERE (status = ANY (ARRAY['queued'::text, 'processing'::text]));


CREATE UNIQUE INDEX knowledge_document_settings_pkey ON public.knowledge_document_settings USING btree (organization_id);


CREATE UNIQUE INDEX knowledge_document_versions_document_id_number_key ON public.knowledge_document_versions USING btree (document_id, number);


CREATE UNIQUE INDEX knowledge_document_versions_document_id_sha256_key ON public.knowledge_document_versions USING btree (document_id, sha256);


CREATE UNIQUE INDEX knowledge_document_versions_organization_id_id_key ON public.knowledge_document_versions USING btree (organization_id, id);


CREATE UNIQUE INDEX knowledge_document_versions_path_key ON public.knowledge_document_versions USING btree (path);


CREATE UNIQUE INDEX knowledge_document_versions_pkey ON public.knowledge_document_versions USING btree (id);


CREATE UNIQUE INDEX knowledge_documents_organization_id_id_key ON public.knowledge_documents USING btree (organization_id, id);


CREATE UNIQUE INDEX knowledge_documents_pkey ON public.knowledge_documents USING btree (id);


alter table "public"."knowledge_document_answers" add constraint "knowledge_document_answers_pkey" PRIMARY KEY using index "knowledge_document_answers_pkey";


alter table "public"."knowledge_document_events" add constraint "knowledge_document_events_pkey" PRIMARY KEY using index "knowledge_document_events_pkey";


alter table "public"."knowledge_document_jobs" add constraint "knowledge_document_jobs_pkey" PRIMARY KEY using index "knowledge_document_jobs_pkey";


alter table "public"."knowledge_document_settings" add constraint "knowledge_document_settings_pkey" PRIMARY KEY using index "knowledge_document_settings_pkey";


alter table "public"."knowledge_document_versions" add constraint "knowledge_document_versions_pkey" PRIMARY KEY using index "knowledge_document_versions_pkey";


alter table "public"."knowledge_documents" add constraint "knowledge_documents_pkey" PRIMARY KEY using index "knowledge_documents_pkey";


alter table "public"."knowledge_document_answers" add constraint "knowledge_document_answers_organization_id_entry_id_fkey" FOREIGN KEY (organization_id, entry_id) REFERENCES public.knowledge_entries(organization_id, id) ON DELETE CASCADE not valid;


alter table "public"."knowledge_document_answers" validate constraint "knowledge_document_answers_organization_id_entry_id_fkey";


alter table "public"."knowledge_document_answers" add constraint "knowledge_document_answers_organization_id_version_id_fkey" FOREIGN KEY (organization_id, version_id) REFERENCES public.knowledge_document_versions(organization_id, id) ON DELETE CASCADE not valid;


alter table "public"."knowledge_document_answers" validate constraint "knowledge_document_answers_organization_id_version_id_fkey";


alter table "public"."knowledge_document_answers" add constraint "knowledge_document_answers_sections_check" CHECK (((cardinality(sections) >= 1) AND (cardinality(sections) <= 5))) not valid;


alter table "public"."knowledge_document_answers" validate constraint "knowledge_document_answers_sections_check";


alter table "public"."knowledge_document_events" add constraint "knowledge_document_events_action_check" CHECK ((action = ANY (ARRAY['disable'::text, 'enable'::text, 'cancel'::text]))) not valid;


alter table "public"."knowledge_document_events" validate constraint "knowledge_document_events_action_check";


alter table "public"."knowledge_document_events" add constraint "knowledge_document_events_organization_id_document_id_fkey" FOREIGN KEY (organization_id, document_id) REFERENCES public.knowledge_documents(organization_id, id) ON DELETE CASCADE not valid;


alter table "public"."knowledge_document_events" validate constraint "knowledge_document_events_organization_id_document_id_fkey";


alter table "public"."knowledge_document_jobs" add constraint "knowledge_document_jobs_agent_id_fkey" FOREIGN KEY (agent_id) REFERENCES public.agents(id) ON DELETE SET NULL not valid;


alter table "public"."knowledge_document_jobs" validate constraint "knowledge_document_jobs_agent_id_fkey";


alter table "public"."knowledge_document_jobs" add constraint "knowledge_document_jobs_calls_check" CHECK (((calls >= 0) AND (calls <= 10))) not valid;


alter table "public"."knowledge_document_jobs" validate constraint "knowledge_document_jobs_calls_check";


alter table "public"."knowledge_document_jobs" add constraint "knowledge_document_jobs_kind_check" CHECK ((kind = ANY (ARRAY['extract'::text, 'generate'::text]))) not valid;


alter table "public"."knowledge_document_jobs" validate constraint "knowledge_document_jobs_kind_check";


alter table "public"."knowledge_document_jobs" add constraint "knowledge_document_jobs_organization_id_version_id_fkey" FOREIGN KEY (organization_id, version_id) REFERENCES public.knowledge_document_versions(organization_id, id) ON DELETE CASCADE not valid;


alter table "public"."knowledge_document_jobs" validate constraint "knowledge_document_jobs_organization_id_version_id_fkey";


alter table "public"."knowledge_document_jobs" add constraint "knowledge_document_jobs_phase_check" CHECK ((phase = ANY (ARRAY['pending'::text, 'provider_started'::text]))) not valid;


alter table "public"."knowledge_document_jobs" validate constraint "knowledge_document_jobs_phase_check";


alter table "public"."knowledge_document_jobs" add constraint "knowledge_document_jobs_status_check" CHECK ((status = ANY (ARRAY['queued'::text, 'processing'::text, 'finished'::text, 'failed'::text, 'review'::text, 'cancelled'::text]))) not valid;


alter table "public"."knowledge_document_jobs" validate constraint "knowledge_document_jobs_status_check";


alter table "public"."knowledge_document_jobs" add constraint "knowledge_document_jobs_version_id_kind_key" UNIQUE using index "knowledge_document_jobs_version_id_kind_key";


alter table "public"."knowledge_document_settings" add constraint "knowledge_document_settings_organization_id_fkey" FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE not valid;


alter table "public"."knowledge_document_settings" validate constraint "knowledge_document_settings_organization_id_fkey";


alter table "public"."knowledge_document_versions" add constraint "knowledge_document_versions_bytes_check" CHECK (((bytes >= 1) AND (bytes <= 10485760))) not valid;


alter table "public"."knowledge_document_versions" validate constraint "knowledge_document_versions_bytes_check";


alter table "public"."knowledge_document_versions" add constraint "knowledge_document_versions_document_id_number_key" UNIQUE using index "knowledge_document_versions_document_id_number_key";


alter table "public"."knowledge_document_versions" add constraint "knowledge_document_versions_document_id_sha256_key" UNIQUE using index "knowledge_document_versions_document_id_sha256_key";


alter table "public"."knowledge_document_versions" add constraint "knowledge_document_versions_extension_check" CHECK ((extension = ANY (ARRAY['pdf'::text, 'docx'::text, 'txt'::text, 'md'::text]))) not valid;


alter table "public"."knowledge_document_versions" validate constraint "knowledge_document_versions_extension_check";


alter table "public"."knowledge_document_versions" add constraint "knowledge_document_versions_organization_id_document_id_fkey" FOREIGN KEY (organization_id, document_id) REFERENCES public.knowledge_documents(organization_id, id) ON DELETE CASCADE not valid;


alter table "public"."knowledge_document_versions" validate constraint "knowledge_document_versions_organization_id_document_id_fkey";


alter table "public"."knowledge_document_versions" add constraint "knowledge_document_versions_organization_id_id_key" UNIQUE using index "knowledge_document_versions_organization_id_id_key";


alter table "public"."knowledge_document_versions" add constraint "knowledge_document_versions_path_key" UNIQUE using index "knowledge_document_versions_path_key";


alter table "public"."knowledge_document_versions" add constraint "knowledge_document_versions_sections_check" CHECK (((jsonb_typeof(sections) = 'array'::text) AND (octet_length((sections)::text) <= 1400000))) not valid;


alter table "public"."knowledge_document_versions" validate constraint "knowledge_document_versions_sections_check";


alter table "public"."knowledge_document_versions" add constraint "knowledge_document_versions_sha256_check" CHECK ((sha256 ~ '^[a-f0-9]{64}$'::text)) not valid;


alter table "public"."knowledge_document_versions" validate constraint "knowledge_document_versions_sha256_check";


alter table "public"."knowledge_document_versions" add constraint "knowledge_document_versions_state_check" CHECK ((state = ANY (ARRAY['uploading'::text, 'queued'::text, 'extracting'::text, 'ready'::text, 'failed'::text]))) not valid;


alter table "public"."knowledge_document_versions" validate constraint "knowledge_document_versions_state_check";


alter table "public"."knowledge_documents" add constraint "knowledge_documents_branch_check" CHECK ((length(branch) <= 120)) not valid;


alter table "public"."knowledge_documents" validate constraint "knowledge_documents_branch_check";


alter table "public"."knowledge_documents" add constraint "knowledge_documents_category_check" CHECK ((length(category) <= 80)) not valid;


alter table "public"."knowledge_documents" validate constraint "knowledge_documents_category_check";


alter table "public"."knowledge_documents" add constraint "knowledge_documents_note_check" CHECK ((length(note) <= 500)) not valid;


alter table "public"."knowledge_documents" validate constraint "knowledge_documents_note_check";


alter table "public"."knowledge_documents" add constraint "knowledge_documents_organization_id_fkey" FOREIGN KEY (organization_id) REFERENCES public.organizations(id) ON DELETE CASCADE not valid;


alter table "public"."knowledge_documents" validate constraint "knowledge_documents_organization_id_fkey";


alter table "public"."knowledge_documents" add constraint "knowledge_documents_organization_id_id_key" UNIQUE using index "knowledge_documents_organization_id_id_key";


alter table "public"."knowledge_documents" add constraint "knowledge_documents_title_check" CHECK (((length(btrim(title)) >= 1) AND (length(btrim(title)) <= 160))) not valid;


alter table "public"."knowledge_documents" validate constraint "knowledge_documents_title_check";


set check_function_bodies = off;


CREATE OR REPLACE FUNCTION public.knowledge_document_orphans()
 RETURNS SETOF text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select o.name from storage.objects o where o.bucket_id='knowledge-documents'
 and not exists(select 1 from public.knowledge_document_versions v where v.path=o.name)
 order by o.name limit 10;
$function$
;


CREATE OR REPLACE FUNCTION public.knowledge_document_worker(p_action text, p_job uuid DEFAULT NULL::uuid, p_lease uuid DEFAULT NULL::uuid, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare j public.knowledge_document_jobs; v public.knowledge_document_versions; d public.knowledge_documents; eid uuid; item jsonb; ord integer[]; i integer; next_cursor integer;
begin
 if auth.role() is distinct from 'service_role' then raise insufficient_privilege; end if;
 if p_action='confirm' then
   select * into v from public.knowledge_document_versions where id=p_job for update;
   if not found or v.state<>'uploading' then return jsonb_build_object('unchanged',true); end if;
   if not exists(select 1 from public.knowledge_documents where id=v.document_id and not disabled)
     or not exists(select 1 from public.knowledge_document_settings where organization_id=v.organization_id and enabled) then raise exception 'document_disabled'; end if;
   if (p_data->>'bytes')::integer is distinct from v.bytes or p_data->>'sha256' is distinct from v.sha256 then raise exception 'checksum_mismatch'; end if;
   update public.knowledge_document_versions set state='queued',error_code=null where id=v.id;
   insert into public.knowledge_document_jobs(organization_id,version_id,kind,actor) values(v.organization_id,v.id,'extract',v.created_by) on conflict do nothing;
   return jsonb_build_object('ok',true);
 end if;
 if p_action='claim' then
   -- A model call may already have been billed: never automatically retry it.
   update public.knowledge_document_jobs set status='review',error_code='generation_uncertain',lease=null,lease_until=null,updated_at=clock_timestamp()
   where status='processing' and kind='generate' and phase='provider_started' and lease_until<clock_timestamp();
   update public.knowledge_document_jobs set status='failed',error_code='processing_exhausted',lease=null,lease_until=null
   where status='processing' and phase='pending' and attempts>=3 and lease_until<clock_timestamp();
   update public.knowledge_document_versions target set state='failed',error_code='processing_exhausted'
   from public.knowledge_document_jobs x where x.version_id=target.id and x.kind='extract' and x.status='failed'
    and x.error_code='processing_exhausted' and target.state='extracting';
   select x.* into j from public.knowledge_document_jobs x join public.knowledge_document_versions y on y.id=x.version_id
     join public.knowledge_documents z on z.id=y.document_id join public.knowledge_document_settings s on s.organization_id=x.organization_id and s.enabled
   where not z.disabled and public.is_organization_active(x.organization_id) and x.attempts<3 and (x.status='queued' and x.next_at<=clock_timestamp()
     or x.status='processing' and x.phase='pending' and x.lease_until<clock_timestamp())
   order by x.next_at,x.id for update of x skip locked limit 1;
   if not found then return null; end if;
   update public.knowledge_document_jobs set status='processing',attempts=attempts+1,lease=gen_random_uuid(),lease_until=clock_timestamp()+interval '3 minutes',updated_at=clock_timestamp()
   where id=j.id returning * into j;
   update public.knowledge_document_versions set state='extracting' where id=j.version_id and j.kind='extract';
 else
   select * into j from public.knowledge_document_jobs where id=p_job for update;
   if not found or j.status<>'processing' or j.lease is distinct from p_lease or j.lease_until<clock_timestamp() then raise serialization_failure using message='stale_job'; end if;
 end if;
 select * into v from public.knowledge_document_versions where id=j.version_id;
 select * into d from public.knowledge_documents where id=v.document_id for update;
 if d.disabled or not public.is_organization_active(j.organization_id) or not exists(select 1 from public.knowledge_document_settings where organization_id=j.organization_id and enabled) then
   update public.knowledge_document_jobs set status='cancelled',lease=null,lease_until=null where id=j.id;
   update public.knowledge_document_versions set state='failed',error_code='processing_cancelled' where id=v.id and state in ('queued','extracting');
   return null;
 end if;
 if not exists(select 1 from public.agents where organization_id=j.organization_id and user_id=j.actor and extra->>'role' in ('owner','admin')) then
   update public.knowledge_document_jobs set status='cancelled',lease=null,lease_until=null,error_code='access_revoked' where id=j.id;
   update public.knowledge_document_versions set state='failed',error_code='access_revoked' where id=v.id and state in ('queued','extracting');
   return null;
 end if;
 if p_action='claim' then return jsonb_build_object('job',to_jsonb(j),'version',to_jsonb(v),'document',to_jsonb(d),
   'questions',coalesce((select jsonb_agg(s.question) from public.knowledge_document_answers l
     join public.knowledge_entries e on e.id=l.entry_id join public.knowledge_entry_revisions s on s.entry_id=e.id and s.version=e.version
     where l.version_id=v.id),'[]'::jsonb)); end if;
 if p_action='authorize_generation' then
   if j.kind<>'generate' or j.phase<>'pending' or j.calls>=10 then raise exception 'generation_limit'; end if;
   if not exists(select 1 from public.agents where id=j.agent_id and organization_id=j.organization_id and ai and user_id is null
     and coalesce(extra->>'kind','') not in ('chatbot_runtime','external_chatbot')) then raise insufficient_privilege; end if;
   update public.knowledge_document_jobs set phase='provider_started',calls=calls+1,updated_at=clock_timestamp() where id=j.id;
   return jsonb_build_object('ok',true);
 elsif p_action='error' then
   if length(coalesce(p_data->>'code','')) not between 1 and 64 then raise exception 'invalid_error'; end if;
   update public.knowledge_document_jobs set status=case when j.phase='provider_started' then 'review'
     when coalesce((p_data->>'retry')::boolean,false) and j.attempts<3 then 'queued' else 'failed' end,
     next_at=clock_timestamp()+make_interval(secs=>case when j.attempts=1 then 30 else 120 end),
     error_code=p_data->>'code',lease=null,lease_until=null,updated_at=clock_timestamp() where id=j.id;
   if j.kind='extract' then update public.knowledge_document_versions set state=case when coalesce((p_data->>'retry')::boolean,false) and j.attempts<3 then 'queued' else 'failed' end,error_code=p_data->>'code' where id=v.id; end if;
   return jsonb_build_object('ok',true);
 elsif p_action='extracted' then
   if j.kind<>'extract' or jsonb_typeof(p_data->'sections') is distinct from 'array' or jsonb_array_length(p_data->'sections') not between 1 and 50 then raise exception 'invalid_sections'; end if;
   if octet_length((p_data->'sections')::text)>1400000 or
     (select sum(length(x->>'text')) from jsonb_array_elements(p_data->'sections') x)>200000 then raise exception 'text_limit'; end if;
   update public.knowledge_document_versions set sections=p_data->'sections',state='ready',error_code=null where id=v.id;
   update public.knowledge_document_jobs set status='finished',lease=null,lease_until=null,updated_at=clock_timestamp() where id=j.id;
 elsif p_action='generated' then
   if j.kind<>'generate' or j.phase<>'provider_started' or jsonb_typeof(p_data->'items') is distinct from 'array'
     or jsonb_array_length(p_data->'items')>5 then raise exception 'invalid_candidates'; end if;
   next_cursor:=case when coalesce((p_data->>'has_more')::boolean,false) then j.cursor else least(jsonb_array_length(v.sections),j.cursor+5) end;
   if (select count(*) from public.knowledge_document_answers where version_id=v.id)+jsonb_array_length(p_data->'items')>50 then raise exception 'candidate_limit'; end if;
   i:=0;
   for item in select value from jsonb_array_elements(p_data->'items') loop
     ord:=array(select value::integer from jsonb_array_elements_text(item->'sections'));
     if cardinality(ord) not between 1 and 5 or exists(select 1 from unnest(ord) x where x<=j.cursor or x>least(jsonb_array_length(v.sections),j.cursor+5)) then raise exception 'invalid_citation'; end if;
     eid:=gen_random_uuid();
     insert into public.knowledge_entries(id,organization_id,source_key) values(eid,j.organization_id,'doc:'||v.id||':call:'||j.calls||':'||i)
       on conflict(organization_id,source_key) do nothing returning id into eid;
     if eid is not null then
       insert into public.knowledge_entry_revisions(organization_id,entry_id,version,action,actor,question,answer,aliases,tags,category,branch,source)
       values(j.organization_id,eid,1,'save',j.actor,btrim(item->>'question'),btrim(item->>'answer'),array(select value from jsonb_array_elements_text(coalesce(item->'aliases','[]'))),
         '{}',d.category,d.branch,left(d.title||' v'||v.number||' · '||array_to_string(ord,', '),1000));
       insert into public.knowledge_document_answers(organization_id,entry_id,version_id,sections) values(j.organization_id,eid,v.id,ord);
     end if;
     i:=i+1;
   end loop;
   update public.knowledge_document_jobs set cursor=next_cursor,status=case when next_cursor>=jsonb_array_length(v.sections) then 'finished' else 'queued' end,
     phase='pending',attempts=0,lease=null,lease_until=null,next_at=clock_timestamp()+interval '2 seconds',updated_at=clock_timestamp() where id=j.id;
 else raise exception 'unknown_action'; end if;
 return jsonb_build_object('ok',true);
end;
$function$
;


CREATE OR REPLACE FUNCTION public.list_knowledge_document_answers_page(p_organization_id uuid, p_version uuid, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_search text DEFAULT ''::text, p_state text DEFAULT ''::text, p_category text DEFAULT ''::text, p_branch text DEFAULT ''::text)
 RETURNS TABLE(id uuid, version integer, published_version integer, state text, updated_at timestamp with time zone, question text, answer text, aliases text[], tags text[], category text, branch text, source text, conflicts bigint, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform public.require_knowledge_admin(p_organization_id);
 return query with latest as(
 select e.id,e.version,e.published_version,case when e.disabled then 'disabled' when e.version=e.published_version then 'published' else 'draft' end state,
 e.updated_at,r.question,r.answer,r.aliases,r.tags,r.category,r.branch,r.source,
 (select count(*) from public.knowledge_entries other join public.knowledge_entry_revisions snap on snap.entry_id=other.id and snap.version=other.published_version
 where other.organization_id=p_organization_id and other.id<>e.id and not other.disabled and lower(btrim(snap.question))=lower(btrim(r.question))) conflicts
 from public.knowledge_entries e join public.knowledge_entry_revisions r on r.entry_id=e.id and r.version=e.version
 join public.knowledge_document_answers link on link.entry_id=e.id
 where e.organization_id=p_organization_id and link.version_id=p_version
 and (p_category='' or lower(r.category)=lower(p_category)) and (p_branch='' or lower(r.branch)=lower(p_branch))
 and (p_search='' or strpos(lower(concat_ws(' ',r.question,r.answer,array_to_string(r.aliases||r.tags,' '))),lower(btrim(p_search)))>0)
 ) select l.*,count(*) over() from latest l where p_state='' or l.state=p_state order by l.updated_at desc,l.id desc
 limit least(50,greatest(1,p_page_size)) offset (greatest(1,p_page)::bigint-1)*least(50,greatest(1,p_page_size));
end; $function$
;


CREATE OR REPLACE FUNCTION public.list_knowledge_document_versions_page(p_organization_id uuid, p_document uuid, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10)
 RETURNS TABLE(id uuid, number integer, state text, error_code text, created_at timestamp with time zone, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform public.require_knowledge_admin(p_organization_id);
 return query select v.id,v.number,v.state,v.error_code,v.created_at,count(*) over() from public.knowledge_document_versions v
 where v.organization_id=p_organization_id and v.document_id=p_document order by v.number desc,v.id desc
 limit least(50,greatest(1,p_page_size)) offset (greatest(1,p_page)::bigint-1)*least(50,greatest(1,p_page_size));
end; $function$
;


CREATE OR REPLACE FUNCTION public.list_knowledge_documents_page(p_organization_id uuid, p_page integer DEFAULT 1, p_page_size integer DEFAULT 10, p_search text DEFAULT ''::text, p_state text DEFAULT ''::text)
 RETURNS TABLE(id uuid, title text, category text, branch text, disabled boolean, revision integer, updated_at timestamp with time zone, version_id uuid, number integer, state text, error_code text, answer_count bigint, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 perform public.require_knowledge_admin(p_organization_id);
 return query with data as(
   select d.*,v.id vid,v.number num,v.state st,v.error_code err,
     (select count(*) from public.knowledge_document_answers l where l.version_id=v.id) cnt
   from public.knowledge_documents d left join lateral(select x.* from public.knowledge_document_versions x where x.document_id=d.id order by x.number desc limit 1) v on true
   where d.organization_id=p_organization_id and (p_search='' or strpos(lower(d.title),lower(p_search))>0)
     and (p_state='' or (p_state='disabled' and d.disabled) or (not d.disabled and v.state=p_state))
 ) select x.id,x.title,x.category,x.branch,x.disabled,x.revision,x.updated_at,x.vid,x.num,x.st,x.err,x.cnt,count(*) over()
 from data x order by x.updated_at desc,x.id desc limit least(50,greatest(1,p_page_size)) offset (greatest(1,p_page)::bigint-1)*least(50,greatest(1,p_page_size));
end;
$function$
;


CREATE OR REPLACE FUNCTION public.manage_knowledge_document(p_organization_id uuid, p_action text, p_document uuid DEFAULT NULL::uuid, p_version uuid DEFAULT NULL::uuid, p_revision integer DEFAULT NULL::integer, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare d public.knowledge_documents; v public.knowledge_document_versions; j public.knowledge_document_jobs;
  vid uuid; n integer; eid uuid; r record; prior_entry record; ord integer[]; a uuid:=auth.uid(); item jsonb;
begin
 perform public.require_knowledge_admin(p_organization_id);
 if not public.is_organization_active(p_organization_id) then raise insufficient_privilege; end if;
 if octet_length(p_payload::text)>40000 then raise exception 'payload_limit'; end if;
 if p_action not in ('disable','enable','cancel') and not exists(select 1 from public.knowledge_document_settings where organization_id=p_organization_id and enabled) then raise exception 'documents_disabled'; end if;
 if p_action='upload' then
   if (p_payload->>'extension') not in ('pdf','docx','txt','md') or p_payload->>'sha256' is null then raise exception 'invalid_file'; end if;
   -- Per-organization lock serializes identical concurrent uploads, not other tenants.
   perform pg_advisory_xact_lock(hashtextextended('knowledge_documents:'||p_organization_id::text,0));
   if p_document is null then
     select x.* into v from public.knowledge_document_versions x join public.knowledge_documents t on t.id=x.document_id
     where x.organization_id=p_organization_id and x.sha256=p_payload->>'sha256' and not t.disabled order by x.created_at desc limit 1;
     if found then return jsonb_build_object('document',v.document_id,'version',v.id,'path',v.path,'state',v.state,'duplicate',true); end if;
     insert into public.knowledge_documents(organization_id,title,category,branch,note,updated_by)
     values(p_organization_id,p_payload->>'title',coalesce(p_payload->>'category',''),coalesce(p_payload->>'branch',''),coalesce(p_payload->>'note',''),a) returning * into d;
   else
     select * into d from public.knowledge_documents where id=p_document and organization_id=p_organization_id for update;
     if not found or d.revision is distinct from p_revision or d.disabled then raise serialization_failure using message='document_changed'; end if;
     select * into v from public.knowledge_document_versions where document_id=d.id and sha256=p_payload->>'sha256';
     if found then return jsonb_build_object('document',d.id,'version',v.id,'path',v.path,'state',v.state,'duplicate',true); end if;
     update public.knowledge_documents set revision=revision+1,updated_at=clock_timestamp(),updated_by=a where id=d.id;
   end if;
   select coalesce(max(number),0)+1 into n from public.knowledge_document_versions where document_id=d.id;
   vid:=gen_random_uuid();
   insert into public.knowledge_document_versions(id,organization_id,document_id,number,extension,bytes,sha256,path,created_by)
   values(vid,p_organization_id,d.id,n,p_payload->>'extension',(p_payload->>'bytes')::integer,p_payload->>'sha256',
   'organizations/'||p_organization_id||'/knowledge/'||vid||'.'||(p_payload->>'extension'),a) returning * into v;
   return jsonb_build_object('document',d.id,'version',v.id,'path',v.path,'state',v.state,'duplicate',false);
 end if;
 if p_version is not null then
   select * into v from public.knowledge_document_versions where id=p_version and organization_id=p_organization_id;
   if not found then raise insufficient_privilege; end if;
   p_document:=v.document_id;
 end if;
 select * into d from public.knowledge_documents where id=p_document and organization_id=p_organization_id for update;
 if not found then raise insufficient_privilege; end if;
 if p_action in ('disable','enable','cancel') then
   if d.revision is distinct from p_revision then raise serialization_failure using message='document_changed'; end if;
   update public.knowledge_documents set disabled=case when p_action='cancel' then disabled else p_action='disable' end,
     revision=revision+1,updated_by=a,updated_at=clock_timestamp() where id=d.id;
   insert into public.knowledge_document_events(organization_id,document_id,action,actor) values(p_organization_id,d.id,p_action,a);
   if p_action in ('disable','cancel') then
     update public.knowledge_document_jobs set status='cancelled',lease=null,lease_until=null,updated_at=clock_timestamp()
     where version_id in(select id from public.knowledge_document_versions where document_id=d.id) and status in ('queued','processing','review');
     update public.knowledge_document_versions set state='failed',error_code='processing_cancelled'
     where document_id=d.id and state in ('queued','extracting');
   end if;
   return jsonb_build_object('ok',true);
 end if;
 if d.disabled or v.id is null then raise exception 'document_disabled'; end if;
 if p_action='generate' then
   if v.state<>'ready' then raise exception 'not_ready'; end if;
   if coalesce((p_payload->>'confirm_cost')::boolean,false) is not true then raise exception 'confirm_cost'; end if;
   if not exists(select 1 from public.agents where id=(p_payload->>'agent')::uuid and organization_id=p_organization_id and ai and user_id is null and coalesce(extra->>'kind','') not in ('chatbot_runtime','external_chatbot')) then raise insufficient_privilege; end if;
   insert into public.knowledge_document_jobs(organization_id,version_id,kind,agent_id,actor)
   values(p_organization_id,v.id,'generate',(p_payload->>'agent')::uuid,a)
   on conflict(version_id,kind) do nothing;
 elsif p_action='retry' then
   select * into j from public.knowledge_document_jobs where version_id=v.id and kind=coalesce(p_payload->>'kind','extract') for update;
   if not found or j.status not in ('failed','review','cancelled') or j.updated_at>clock_timestamp()-interval '30 seconds' then raise exception 'retry_unavailable'; end if;
   if j.kind='generate' and coalesce((p_payload->>'confirm_cost')::boolean,false) is not true then raise exception 'confirm_cost'; end if;
   if j.calls>=10 then raise exception 'generation_limit'; end if;
   update public.knowledge_document_jobs set status='queued',phase='pending',attempts=0,actor=a,lease=null,lease_until=null,error_code=null,next_at=clock_timestamp(),updated_at=clock_timestamp() where id=j.id;
   if j.kind='extract' then update public.knowledge_document_versions set state='queued',error_code=null where id=v.id; end if;
 elsif p_action='manual' then
   if v.state<>'ready' then raise exception 'not_ready'; end if;
   if p_payload->>'request' is null then raise exception 'request_required'; end if;
   if (select count(*) from public.knowledge_document_answers where version_id=v.id)>=50
     and not exists(select 1 from public.knowledge_entries where organization_id=p_organization_id and source_key='doc:'||v.id||':manual:'||(p_payload->>'request')::uuid)
     then raise exception 'candidate_limit'; end if;
   ord:=array(select value::integer from jsonb_array_elements_text(p_payload->'sections'));
   if cardinality(ord) not between 1 and 5 or exists(select 1 from unnest(ord) x where x<1 or x>jsonb_array_length(v.sections)) then raise exception 'invalid_sections'; end if;
   eid:=public.change_knowledge_entry(p_organization_id,'save',0,p_content:=jsonb_build_object('question',p_payload->>'question','answer',p_payload->>'answer',
     'aliases',coalesce(p_payload->'aliases','[]'),'tags',coalesce(p_payload->'tags','[]'),'category',d.category,'branch',d.branch,
     'source',left(d.title||' v'||v.number||' · '||array_to_string(ord,', '),1000)),
     p_source_key:='doc:'||v.id||':manual:'||(p_payload->>'request')::uuid);
   insert into public.knowledge_document_answers(organization_id,entry_id,version_id,sections) values(p_organization_id,eid,v.id,ord) on conflict do nothing;
 elsif p_action='publish' then
   if jsonb_array_length(p_payload->'entries') not between 1 and 50 then raise exception 'selection_limit'; end if;
   for item in select value from jsonb_array_elements(p_payload->'entries') loop
     select e.id,e.version,snap.question into r from public.knowledge_entries e join public.knowledge_document_answers l on l.entry_id=e.id
     join public.knowledge_entry_revisions snap on snap.entry_id=e.id and snap.version=e.version
     where e.id=(item->>'id')::uuid and l.version_id=v.id and l.organization_id=p_organization_id for update of e;
     if not found or r.version is distinct from (item->>'version')::integer then raise serialization_failure using message='answer_changed'; end if;
     -- Replace only same-question approved answers derived from older versions
     -- of this same source, and only after the owner explicitly confirms.
     for prior_entry in select e.id,e.version from public.knowledge_entries e
       join public.knowledge_entry_revisions x on x.entry_id=e.id and x.version=e.published_version
       join public.knowledge_document_answers l on l.entry_id=e.id
       join public.knowledge_document_versions oldv on oldv.id=l.version_id
       where e.organization_id=p_organization_id and oldv.document_id=d.id and oldv.number<v.number
       and not e.disabled and lower(btrim(x.question))=lower(btrim(r.question)) for update of e loop
         if coalesce((p_payload->>'replace_older')::boolean,false) is not true then raise exception 'confirm_replacement'; end if;
         perform public.change_knowledge_entry(p_organization_id,'disable',prior_entry.version,p_id:=prior_entry.id);
     end loop;
     if exists(select 1 from public.knowledge_entries e join public.knowledge_entry_revisions x on x.entry_id=e.id and x.version=e.published_version
       where e.organization_id=p_organization_id and e.id<>r.id and not e.disabled and lower(btrim(x.question))=lower(btrim(r.question)))
       and coalesce((p_payload->>'acknowledge_conflicts')::boolean,false) is not true then raise exception 'review_conflicts'; end if;
     perform public.change_knowledge_entry(p_organization_id,'publish',r.version,p_id:=r.id);
   end loop;
 else raise exception 'unknown_action';
 end if;
 return jsonb_build_object('ok',true,'entry',eid);
end;
$function$
;


CREATE OR REPLACE FUNCTION public.match_knowledge(p_organization_id uuid, p_question text, p_drafts boolean DEFAULT false)
 RETURNS TABLE(entry_id uuid, version integer, question text, answer text, branch text, source text, exact_match boolean, score integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  normalized text := btrim(regexp_replace(lower(left(p_question,1000)), '[[:space:][:punct:]،؟]+', ' ', 'g'));
  terms text[];
begin
  if auth.role()='service_role' then
    if p_drafts or not public.is_organization_active(p_organization_id) then
      raise insufficient_privilege;
    end if;
  else
    perform public.require_knowledge_admin(p_organization_id);
  end if;
  terms := tsvector_to_array(to_tsvector('pg_catalog.simple',normalized));
  return query
  with eligible as (
    select r.* from public.knowledge_entries e join public.knowledge_entry_revisions r
      on r.entry_id=e.id and r.version=case when p_drafts then e.version else e.published_version end
    where e.organization_id=p_organization_id and not e.disabled
      and not exists(select 1 from public.knowledge_document_answers l
        join public.knowledge_document_versions v on v.id=l.version_id
        join public.knowledge_documents d on d.id=v.document_id
        where l.entry_id=e.id and d.disabled)
  ), ranked as (
    select r.*,
      exists(select 1 from unnest(array_append(r.aliases,r.question)) a
        where btrim(regexp_replace(lower(a),'[[:space:][:punct:]،؟]+',' ','g'))=normalized) as hit,
      (select count(*)::integer from unnest(terms) t where t not in
        ('i','what','the','is','in','where','to','of','do','you','a','your','are','please','an','at','my','can','for','me','about','how','ka','ki','hai','kya','کیا','ہے')
        and t=any(tsvector_to_array(to_tsvector('pg_catalog.simple',
          concat_ws(' ',r.question,r.branch,array_to_string(r.aliases||r.tags,' ')))))) as matches
    from eligible r
  )
  select t.entry_id,t.version,t.question,t.answer,t.branch,t.source,t.hit,t.matches
  from ranked t where t.hit or t.matches>0
  order by t.hit desc,t.matches desc,t.entry_id limit 12;
end;
$function$
;


CREATE OR REPLACE FUNCTION public.media_storage_path_organization_id(p_bucket_id text, p_name text)
 RETURNS uuid
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  path_parts text[];
begin
  if p_bucket_id not in ('media','knowledge-documents') or p_bucket_id is null or p_name is null then
    return null;
  end if;

  path_parts := string_to_array(trim(both '/' from p_name), '/');

  if cardinality(path_parts) < 4
    or path_parts[1] <> 'organizations'
    or path_parts[3] <> (case when p_bucket_id='knowledge-documents' then 'knowledge' else 'attachments' end)
    or nullif(path_parts[4], '') is null
  then
    return null;
  end if;

  return path_parts[2]::uuid;
exception
  when invalid_text_representation then
    return null;
end;
$function$
;


grant select on table "public"."knowledge_document_answers" to "authenticated";


grant delete on table "public"."knowledge_document_answers" to "service_role";


grant insert on table "public"."knowledge_document_answers" to "service_role";


grant references on table "public"."knowledge_document_answers" to "service_role";


grant select on table "public"."knowledge_document_answers" to "service_role";


grant trigger on table "public"."knowledge_document_answers" to "service_role";


grant truncate on table "public"."knowledge_document_answers" to "service_role";


grant update on table "public"."knowledge_document_answers" to "service_role";


grant select on table "public"."knowledge_document_events" to "authenticated";


grant delete on table "public"."knowledge_document_events" to "service_role";


grant insert on table "public"."knowledge_document_events" to "service_role";


grant references on table "public"."knowledge_document_events" to "service_role";


grant select on table "public"."knowledge_document_events" to "service_role";


grant trigger on table "public"."knowledge_document_events" to "service_role";


grant truncate on table "public"."knowledge_document_events" to "service_role";


grant update on table "public"."knowledge_document_events" to "service_role";


grant select on table "public"."knowledge_document_jobs" to "authenticated";


grant delete on table "public"."knowledge_document_jobs" to "service_role";


grant insert on table "public"."knowledge_document_jobs" to "service_role";


grant references on table "public"."knowledge_document_jobs" to "service_role";


grant select on table "public"."knowledge_document_jobs" to "service_role";


grant trigger on table "public"."knowledge_document_jobs" to "service_role";


grant truncate on table "public"."knowledge_document_jobs" to "service_role";


grant update on table "public"."knowledge_document_jobs" to "service_role";


grant select on table "public"."knowledge_document_settings" to "authenticated";


grant delete on table "public"."knowledge_document_settings" to "service_role";


grant insert on table "public"."knowledge_document_settings" to "service_role";


grant references on table "public"."knowledge_document_settings" to "service_role";


grant select on table "public"."knowledge_document_settings" to "service_role";


grant trigger on table "public"."knowledge_document_settings" to "service_role";


grant truncate on table "public"."knowledge_document_settings" to "service_role";


grant update on table "public"."knowledge_document_settings" to "service_role";


grant select on table "public"."knowledge_document_versions" to "authenticated";


grant delete on table "public"."knowledge_document_versions" to "service_role";


grant insert on table "public"."knowledge_document_versions" to "service_role";


grant references on table "public"."knowledge_document_versions" to "service_role";


grant select on table "public"."knowledge_document_versions" to "service_role";


grant trigger on table "public"."knowledge_document_versions" to "service_role";


grant truncate on table "public"."knowledge_document_versions" to "service_role";


grant update on table "public"."knowledge_document_versions" to "service_role";


grant select on table "public"."knowledge_documents" to "authenticated";


grant delete on table "public"."knowledge_documents" to "service_role";


grant insert on table "public"."knowledge_documents" to "service_role";


grant references on table "public"."knowledge_documents" to "service_role";


grant select on table "public"."knowledge_documents" to "service_role";


grant trigger on table "public"."knowledge_documents" to "service_role";


grant truncate on table "public"."knowledge_documents" to "service_role";


grant update on table "public"."knowledge_documents" to "service_role";



  create policy "knowledge admins see document provenance"
  on "public"."knowledge_document_answers"
  as permissive
  for select
  to authenticated
using ((organization_id IN ( SELECT public.get_authorized_orgs('admin'::public.role) AS get_authorized_orgs)));




  create policy "knowledge admins see document events"
  on "public"."knowledge_document_events"
  as permissive
  for select
  to authenticated
using ((organization_id IN ( SELECT public.get_authorized_orgs('admin'::public.role) AS get_authorized_orgs)));




  create policy "knowledge admins see document jobs"
  on "public"."knowledge_document_jobs"
  as permissive
  for select
  to authenticated
using ((organization_id IN ( SELECT public.get_authorized_orgs('admin'::public.role) AS get_authorized_orgs)));




  create policy "knowledge admins see document settings"
  on "public"."knowledge_document_settings"
  as permissive
  for select
  to authenticated
using ((organization_id IN ( SELECT public.get_authorized_orgs('admin'::public.role) AS get_authorized_orgs)));




  create policy "knowledge admins see document versions"
  on "public"."knowledge_document_versions"
  as permissive
  for select
  to authenticated
using ((organization_id IN ( SELECT public.get_authorized_orgs('admin'::public.role) AS get_authorized_orgs)));




  create policy "knowledge admins see documents"
  on "public"."knowledge_documents"
  as permissive
  for select
  to authenticated
using ((organization_id IN ( SELECT public.get_authorized_orgs('admin'::public.role) AS get_authorized_orgs)));
-- Explicit function ACLs omitted by db diff.
revoke execute on function public.manage_knowledge_document(uuid,text,uuid,uuid,integer,jsonb) from public,anon;
grant execute on function public.manage_knowledge_document(uuid,text,uuid,uuid,integer,jsonb) to authenticated;
revoke execute on function public.list_knowledge_documents_page(uuid,integer,integer,text,text) from public,anon;
grant execute on function public.list_knowledge_documents_page(uuid,integer,integer,text,text) to authenticated;
revoke execute on function public.knowledge_document_worker(text,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.knowledge_document_worker(text,uuid,uuid,jsonb) to service_role;
revoke execute on function public.knowledge_document_orphans() from public,anon,authenticated;
grant execute on function public.knowledge_document_orphans() to service_role;
revoke execute on function public.list_knowledge_document_versions_page(uuid,uuid,integer,integer) from public,anon;
grant execute on function public.list_knowledge_document_versions_page(uuid,uuid,integer,integer) to authenticated;
revoke execute on function public.list_knowledge_document_answers_page(uuid,uuid,integer,integer,text,text,text,text) from public,anon;
grant execute on function public.list_knowledge_document_answers_page(uuid,uuid,integer,integer,text,text,text,text) to authenticated;
-- Bucket and cron row data (documented migration data exception).

-- Data definitions are appended to the generated migration: db diff omits rows.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('knowledge-documents','knowledge-documents',false,10485760,
 array['application/pdf','application/vnd.openxmlformats-officedocument.wordprocessingml.document','text/plain','text/markdown'])
on conflict(id) do nothing;

select cron.schedule('knowledge-documents-every-minute','* * * * *',
 $job$ select net.http_post(
  url:=(select decrypted_secret from vault.decrypted_secrets where name='edge_functions_url')||'/knowledge-documents/work',
  headers:=jsonb_build_object('content-type','application/json','authorization','Bearer '||
   (select decrypted_secret from vault.decrypted_secrets where name='edge_functions_token')),
  body:='{}'::jsonb,timeout_milliseconds:=30000); $job$);



