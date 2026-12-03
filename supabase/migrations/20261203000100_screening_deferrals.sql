begin;
create table public.screening_deferrals (
 project_id uuid not null references public.projects(id), article_id uuid not null, reviewer_id uuid not null,
 deferred_at timestamptz not null default clock_timestamp(), primary key(article_id,reviewer_id),
 foreign key(article_id,reviewer_id) references public.article_assignments(article_id,reviewer_id) on delete cascade);
create table public.screening_positions (
 project_id uuid not null references public.projects(id), article_id uuid not null, reviewer_id uuid not null,
 primary key(project_id,reviewer_id), foreign key(article_id,reviewer_id) references public.article_assignments(article_id,reviewer_id) on delete cascade);
alter table public.screening_deferrals enable row level security;
revoke all on public.screening_deferrals from public, anon, authenticated;
grant select on public.screening_deferrals to authenticated;
grant select on public.screening_deferrals to service_role;
create policy own_read on public.screening_deferrals for select to authenticated using (reviewer_id=auth.uid() and private.is_project_member(project_id));
alter table public.screening_positions enable row level security;
revoke all on public.screening_positions from public, anon, authenticated;
grant select on public.screening_positions to authenticated;
grant select on public.screening_positions to service_role;
create policy own_read on public.screening_positions for select to authenticated using (reviewer_id=auth.uid() and private.is_project_member(project_id));
create function public.set_my_screening_position(p_project_id uuid,p_article_id uuid,p_defer boolean default false) returns void language plpgsql security definer set search_path='' as $$
declare uid uuid := auth.uid();
begin
 if uid is null or not private.is_project_member(p_project_id) then raise exception 'Access denied' using errcode='42501'; end if;
 perform 1 from public.articles where id=p_article_id and project_id=p_project_id for update;
 if not found then raise exception 'Article unavailable'; end if;
 perform 1 from public.article_assignments where project_id=p_project_id and article_id=p_article_id and reviewer_id=uid for update;
 if not found then raise exception 'Not assigned' using errcode='42501'; end if;
 if p_defer then
  if exists(select 1 from public.screening_decisions where article_id=p_article_id and reviewer_id=uid) then raise exception 'Already screened'; end if;
  insert into public.screening_deferrals(project_id,article_id,reviewer_id) values(p_project_id,p_article_id,uid) on conflict(article_id,reviewer_id) do update set deferred_at=clock_timestamp();
 else
  insert into public.screening_positions values(p_project_id,p_article_id,uid) on conflict(project_id,reviewer_id) do update set article_id=excluded.article_id;
 end if;
end; $$;
revoke all on function public.set_my_screening_position(uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.set_my_screening_position(uuid,uuid,boolean) to authenticated;
create function private.clear_screening_deferral() returns trigger language plpgsql security definer set search_path='' as $$
begin delete from public.screening_deferrals where article_id=new.article_id and reviewer_id=new.reviewer_id; return new; end; $$;
revoke all on function private.clear_screening_deferral() from public,anon,authenticated;
create trigger clear_screening_deferral after insert or update on public.screening_decisions for each row execute function private.clear_screening_deferral();
CREATE OR REPLACE FUNCTION public.get_my_screening_articles(p_project_id uuid) RETURNS jsonb
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$
 select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'title',a.title,'abstract',a.abstract,'authors',a.authors,'publication_year',a.publication_year,'journal',a.journal,'doi',a.doi,'deferred_at',f.deferred_at,'resume',coalesce(pos.article_id=a.id,false),'vote',d.vote,'initial_screened_at',case when d.vote is not null then coalesce(h.initial_at,case when h.revised_at is null then d.submitted_at end) end,'last_screened_at',case when d.vote is not null then coalesce(h.last_at,d.submitted_at) end,'last_revised_at',case when d.vote is not null then h.revised_at end) order by a.id),'[]'::jsonb)
 from public.article_assignments x join public.articles a on a.id=x.article_id and a.project_id=x.project_id
 left join public.screening_decisions d on d.article_id=x.article_id and d.reviewer_id=x.reviewer_id
 left join public.screening_deferrals f on f.article_id=x.article_id and f.reviewer_id=x.reviewer_id
 left join public.screening_positions pos on pos.project_id=x.project_id and pos.reviewer_id=x.reviewer_id
 left join lateral (
   select min(changed_at) filter (where previous_vote is null) as initial_at,
          max(changed_at) as last_at,
          max(changed_at) filter (where previous_vote is not null) as revised_at
   from public.screening_decision_history h
   where h.project_id=x.project_id and h.article_id=x.article_id and h.reviewer_id=x.reviewer_id
 ) h on true
 where x.project_id=p_project_id and x.reviewer_id=auth.uid() and private.is_project_member(p_project_id);
$$;
create or replace function private.reset_snapshot(p_project_id uuid) returns jsonb language sql stable set search_path = '' as $$
 select jsonb_build_object(
'projects', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.projects t where t.id=p_project_id),
'project_members', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.project_members t where t.project_id=p_project_id),
'articles', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.articles t where t.project_id=p_project_id),
'article_assignments', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.article_assignments t where t.project_id=p_project_id),
'screening_decisions', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.screening_decisions t where t.project_id=p_project_id),
'conflict_messages', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.conflict_messages t where t.project_id=p_project_id),
'conflict_resolutions', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.conflict_resolutions t where t.project_id=p_project_id),
'model_characterizations', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.model_characterizations t where t.project_id=p_project_id),
'screening_decision_history', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.screening_decision_history t where t.project_id=p_project_id),
'conflict_proposals', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.conflict_proposals t where t.project_id=p_project_id),
'arbitration_requests', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.arbitration_requests t where t.project_id=p_project_id),
'screening_deferrals', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.screening_deferrals t where t.project_id=p_project_id),
'screening_positions', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.screening_positions t where t.project_id=p_project_id),
'conflict_resolution_history', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.conflict_resolution_history t where t.project_id=p_project_id));
$$;
create or replace function public.finish_project_reset(p_project_id uuid,p_actor uuid,p_fingerprint text,p_backup_path text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare s jsonb; counts jsonb;
begin
 set local lock_timeout = '5s';
 lock table private.project_reset_settings in share row exclusive mode;
 lock table public.projects, public.project_members, public.articles, public.article_assignments, public.screening_decisions, public.conflict_messages, public.conflict_resolutions, public.model_characterizations, public.screening_decision_history, public.conflict_proposals, public.arbitration_requests, public.conflict_resolution_history, public.screening_deferrals, public.screening_positions in share row exclusive mode;
 if not exists(select 1 from public.project_members where project_id=p_project_id and user_id=p_actor and role='admin') or not exists(select 1 from private.project_reset_settings where project_id=p_project_id and enabled) then raise exception 'Reset not authorized'; end if;
 s := private.reset_snapshot(p_project_id);
 if p_fingerprint is distinct from encode(sha256(convert_to(s::text,'UTF8')),'hex') then raise exception 'Review data changed; retry reset'; end if;
 if p_backup_path is null or split_part(p_backup_path,'/',1) <> p_project_id::text or not exists(select 1 from storage.objects where bucket_id='review-backups' and name=p_backup_path) or not exists(select 1 from storage.buckets where id='review-backups' and not public) then raise exception 'Protected backup missing'; end if;
 select jsonb_object_agg(key,jsonb_array_length(value)) into counts from jsonb_each(s);
 delete from public.conflict_resolution_history where project_id=p_project_id;
 delete from public.screening_decision_history where project_id=p_project_id;
 delete from public.conflict_proposals where project_id=p_project_id;
 delete from public.arbitration_requests where project_id=p_project_id;
 delete from public.conflict_messages where project_id=p_project_id;
 delete from public.conflict_resolutions where project_id=p_project_id;
 delete from public.model_characterizations where project_id=p_project_id;
 delete from public.screening_decisions where project_id=p_project_id;
 delete from public.screening_deferrals where project_id=p_project_id;
 delete from public.screening_positions where project_id=p_project_id;
 delete from public.article_assignments where project_id=p_project_id;
 delete from public.articles where project_id=p_project_id;
 insert into private.project_reset_audit(project_id,actor_id,backup_path,counts) values(p_project_id,p_actor,p_backup_path,counts);
 return counts;
end; $$;
commit;
