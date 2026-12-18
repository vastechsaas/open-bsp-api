
create table public.knowledge_document_settings (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  enabled boolean not null default false
);
create table public.knowledge_documents (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  title text not null check(length(btrim(title)) between 1 and 160),
  category text not null default '' check(length(category)<=80),
  branch text not null default '' check(length(branch)<=120),
  note text not null default '' check(length(note)<=500),
  disabled boolean not null default false,
  revision integer not null default 1,
  updated_by uuid not null,
  updated_at timestamptz not null default now(),
  unique(organization_id,id)
);
create table public.knowledge_document_events (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 document_id uuid not null,
 action text not null check(action in ('disable','enable','cancel')),
 actor uuid not null,
 recorded_at timestamptz not null default now(),
 foreign key(organization_id,document_id) references public.knowledge_documents(organization_id,id) on delete cascade
);
alter table public.knowledge_document_events enable row level security;
revoke all on public.knowledge_document_events from public,anon,authenticated;
grant all on public.knowledge_document_events to service_role;
grant select on public.knowledge_document_events to authenticated;
create policy "knowledge admins see document events" on public.knowledge_document_events for select to authenticated using(organization_id in(select public.get_authorized_orgs('admin')));
create table public.knowledge_document_versions (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  document_id uuid not null,
  number integer not null,
  extension text not null check(extension in ('pdf','docx','txt','md')),
  bytes integer not null check(bytes between 1 and 10485760),
  sha256 text not null check(sha256 ~ '^[a-f0-9]{64}$'),
  path text not null unique,
  state text not null default 'uploading' check(state in ('uploading','queued','extracting','ready','failed')),
  error_code text,
  sections jsonb not null default '[]',
  created_by uuid not null,
  created_at timestamptz not null default now(),
  foreign key(organization_id,document_id) references public.knowledge_documents(organization_id,id) on delete cascade,
  unique(document_id,number),
  unique(organization_id,id),
  unique(document_id,sha256),
  check(jsonb_typeof(sections)='array' and octet_length(sections::text)<=1400000)
);
create table public.knowledge_document_jobs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  version_id uuid not null,
  kind text not null check(kind in ('extract','generate')),
  status text not null default 'queued' check(status in ('queued','processing','finished','failed','review','cancelled')),
  phase text not null default 'pending' check(phase in ('pending','provider_started')),
  cursor integer not null default 0,
  calls integer not null default 0 check(calls between 0 and 10),
  attempts integer not null default 0,
  lease uuid,
  lease_until timestamptz,
  next_at timestamptz not null default now(),
  error_code text,
  agent_id uuid references public.agents(id) on delete set null,
  actor uuid not null,
  updated_at timestamptz not null default now(),
  unique(version_id,kind),
  foreign key(organization_id,version_id) references public.knowledge_document_versions(organization_id,id) on delete cascade
);
create index knowledge_document_queue_idx on public.knowledge_document_jobs(next_at,id) where status in ('queued','processing');
create table public.knowledge_document_answers (
  organization_id uuid not null,
  entry_id uuid primary key,
  version_id uuid not null,
  sections integer[] not null check(cardinality(sections) between 1 and 5),
  imported_at timestamptz not null default now(),
  foreign key(organization_id,entry_id) references public.knowledge_entries(organization_id,id) on delete cascade,
  foreign key(organization_id,version_id) references public.knowledge_document_versions(organization_id,id) on delete cascade
);
alter table public.knowledge_document_settings enable row level security;
alter table public.knowledge_documents enable row level security;
alter table public.knowledge_document_versions enable row level security;
alter table public.knowledge_document_jobs enable row level security;
alter table public.knowledge_document_answers enable row level security;
revoke all on public.knowledge_document_settings,public.knowledge_documents,public.knowledge_document_versions,public.knowledge_document_jobs,public.knowledge_document_answers from public,anon,authenticated;
grant all on public.knowledge_document_settings,public.knowledge_documents,public.knowledge_document_versions,public.knowledge_document_jobs,public.knowledge_document_answers to service_role;
grant select on public.knowledge_document_settings,public.knowledge_documents,public.knowledge_document_versions,public.knowledge_document_jobs,public.knowledge_document_answers to authenticated;
create policy "knowledge admins see document settings" on public.knowledge_document_settings for select to authenticated using(organization_id in(select public.get_authorized_orgs('admin')));
create policy "knowledge admins see documents" on public.knowledge_documents for select to authenticated using(organization_id in(select public.get_authorized_orgs('admin')));
create policy "knowledge admins see document versions" on public.knowledge_document_versions for select to authenticated using(organization_id in(select public.get_authorized_orgs('admin')));
create policy "knowledge admins see document jobs" on public.knowledge_document_jobs for select to authenticated using(organization_id in(select public.get_authorized_orgs('admin')));
create policy "knowledge admins see document provenance" on public.knowledge_document_answers for select to authenticated using(organization_id in(select public.get_authorized_orgs('admin')));

create function public.manage_knowledge_document(p_organization_id uuid,p_action text,
 p_document uuid default null,p_version uuid default null,p_revision integer default null,p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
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
$$;

create function public.list_knowledge_documents_page(p_organization_id uuid,p_page integer default 1,p_page_size integer default 10,p_search text default '',p_state text default '')
returns table(id uuid,title text,category text,branch text,disabled boolean,revision integer,updated_at timestamptz,version_id uuid,number integer,state text,error_code text,answer_count bigint,total_count bigint)
language plpgsql stable security definer set search_path='' as $$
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
$$;

create function public.knowledge_document_worker(p_action text,p_job uuid default null,p_lease uuid default null,p_data jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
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
   where public.organization_feature_enabled(x.organization_id,'ai') and not z.disabled and public.is_organization_active(x.organization_id) and x.attempts<3 and (x.status='queued' and x.next_at<=clock_timestamp()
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
 if not public.organization_feature_enabled(j.organization_id,'ai') or d.disabled or not public.is_organization_active(j.organization_id) or not exists(select 1 from public.knowledge_document_settings where organization_id=j.organization_id and enabled) then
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
$$;

revoke execute on function public.manage_knowledge_document(uuid,text,uuid,uuid,integer,jsonb) from public,anon;
grant execute on function public.manage_knowledge_document(uuid,text,uuid,uuid,integer,jsonb) to authenticated;
revoke execute on function public.list_knowledge_documents_page(uuid,integer,integer,text,text) from public,anon;
grant execute on function public.list_knowledge_documents_page(uuid,integer,integer,text,text) to authenticated;
revoke execute on function public.knowledge_document_worker(text,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.knowledge_document_worker(text,uuid,uuid,jsonb) to service_role;

create function public.knowledge_document_orphans() returns setof text
language sql stable security definer set search_path='' as $$
 select o.name from storage.objects o where o.bucket_id='knowledge-documents'
 and not exists(select 1 from public.knowledge_document_versions v where v.path=o.name)
 order by o.name limit 10;
$$;
revoke execute on function public.knowledge_document_orphans() from public,anon,authenticated;
grant execute on function public.knowledge_document_orphans() to service_role;
