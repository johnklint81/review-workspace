begin;
create table public.conflict_proposals (
 project_id uuid not null, article_id uuid not null, reviewer_id uuid not null,
 vote public.screening_vote not null check(vote in ('include','exclude')),
 proposed_at timestamptz not null default clock_timestamp(),
 primary key(article_id,reviewer_id),
 foreign key(project_id,article_id) references public.articles(project_id,id) on delete cascade,
 foreign key(project_id,reviewer_id) references public.project_members(project_id,user_id)
);
create table public.arbitration_requests (
 project_id uuid not null, article_id uuid primary key, arbitrator_id uuid not null,
 requested_by uuid not null, requested_at timestamptz not null default clock_timestamp(),
 foreign key(project_id,article_id) references public.articles(project_id,id) on delete cascade,
 foreign key(project_id,arbitrator_id) references public.project_members(project_id,user_id),
 foreign key(project_id,requested_by) references public.project_members(project_id,user_id)
);
alter table public.conflict_proposals enable row level security;
alter table public.arbitration_requests enable row level security;
revoke all on public.conflict_proposals,public.arbitration_requests from public,anon,authenticated;
grant select on public.conflict_proposals,public.arbitration_requests to authenticated;
create policy arbitration_read on public.arbitration_requests for select to authenticated using(private.is_project_member(project_id) and private.screening_pair_complete(project_id,article_id));
create policy proposals_read on public.conflict_proposals for select to authenticated using(private.can_read_conflict_thread(project_id,article_id));
create policy arbitration_thread_read on public.conflict_messages for select to authenticated using(private.is_project_member(project_id) and private.screening_pair_complete(project_id,article_id) and exists(select 1 from public.arbitration_requests r where r.project_id=conflict_messages.project_id and r.article_id=conflict_messages.article_id and r.arbitrator_id=auth.uid()));
create function public.act_on_conflict(p_project_id uuid,p_article_id uuid,p_action text,p_vote public.screening_vote default null,p_rationale text default null) returns void language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); assigned boolean; arb uuid; n integer;
begin
 if u is null or not private.is_project_member(p_project_id) then raise exception 'Access denied' using errcode='42501'; end if;
 perform 1 from public.articles where project_id=p_project_id and id=p_article_id for update;
 if not found or not private.screening_pair_complete(p_project_id,p_article_id) or (select count(distinct vote) from public.screening_decisions where project_id=p_project_id and article_id=p_article_id)<>2 or exists(select 1 from public.conflict_resolutions where article_id=p_article_id) then raise exception 'No active conflict'; end if;
 select exists(select 1 from public.article_assignments where project_id=p_project_id and article_id=p_article_id and reviewer_id=u) into assigned;
 select arbitrator_id into arb from public.arbitration_requests where article_id=p_article_id;
 if p_action='request' then
  if not assigned or arb is not null then raise exception 'Request not permitted' using errcode='42501'; end if;
  select count(*) into n from public.project_members where project_id=p_project_id and user_id not in(select reviewer_id from public.article_assignments where article_id=p_article_id);
  if n<>1 then raise exception 'Exactly one eligible third member required'; end if;
  select user_id into arb from public.project_members where project_id=p_project_id and user_id not in(select reviewer_id from public.article_assignments where article_id=p_article_id);
  insert into public.arbitration_requests(project_id,article_id,arbitrator_id,requested_by) values(p_project_id,p_article_id,arb,u);
 elsif p_action='propose' then
  if not assigned or arb is not null or p_vote is null or p_vote not in ('include','exclude') then raise exception 'Proposal not permitted' using errcode='42501'; end if;
  insert into public.conflict_proposals(project_id,article_id,reviewer_id,vote) values(p_project_id,p_article_id,u,p_vote) on conflict(article_id,reviewer_id) do update set vote=excluded.vote,proposed_at=clock_timestamp();
  if (select count(*) from public.conflict_proposals where article_id=p_article_id and vote=p_vote)=2 then
   insert into public.conflict_resolutions(project_id,article_id,method,final_vote,decided_by,rationale) values(p_project_id,p_article_id,'discussion',p_vote,u,'Both assigned reviewers proposed the same outcome.');
  end if;
 elsif p_action='arbitrate' then
  if assigned or arb is distinct from u or p_vote is null or p_vote not in ('include','exclude') or p_rationale is null or length(btrim(p_rationale)) not between 1 and 10000 then raise exception 'Arbitration not permitted or rationale missing' using errcode='42501'; end if;
  insert into public.conflict_resolutions(project_id,article_id,method,final_vote,decided_by,rationale) values(p_project_id,p_article_id,'arbitration',p_vote,u,btrim(p_rationale));
 else raise exception 'Unknown action'; end if;
end; $$;
revoke all on function public.act_on_conflict(uuid,uuid,text,public.screening_vote,text) from public,anon;
grant execute on function public.act_on_conflict(uuid,uuid,text,public.screening_vote,text) to authenticated;
-- Until reassessment is implemented, freeze original votes once resolution work starts.
create function private.guard_resolution_work() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.vote is distinct from old.vote and (exists(select 1 from public.conflict_proposals where article_id=old.article_id) or exists(select 1 from public.arbitration_requests where article_id=old.article_id)) then raise exception 'Revision requires resolution reassessment (10C.4)'; end if;
 return new;
end; $$;
create trigger guard_resolution_work before update on public.screening_decisions for each row execute function private.guard_resolution_work();
commit;
