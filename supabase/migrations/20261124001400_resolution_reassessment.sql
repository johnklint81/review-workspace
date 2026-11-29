begin;
create table public.conflict_resolution_history (
 id uuid primary key default gen_random_uuid(),
 project_id uuid not null,
 article_id uuid not null,
 changed_by uuid not null,
 changed_at timestamptz not null default clock_timestamp(),
 previous_vote public.screening_vote not null,
 new_vote public.screening_vote not null,
 resolution_snapshot jsonb,
 arbitration_snapshot jsonb,
 proposal_snapshot jsonb not null default '[]'::jsonb,
 foreign key(project_id,article_id) references public.articles(project_id,id) on delete cascade,
 foreign key(project_id,changed_by) references public.project_members(project_id,user_id)
);
create index conflict_resolution_history_article_idx on public.conflict_resolution_history(project_id,article_id,changed_at);
alter table public.conflict_resolution_history enable row level security;
revoke all on public.conflict_resolution_history from public,anon,authenticated;
grant select on public.conflict_resolution_history to authenticated,service_role;
create policy resolution_history_read on public.conflict_resolution_history for select to authenticated using (private.can_read_conflict_thread(project_id,article_id));
create or replace function public.save_my_screening_vote(p_project_id uuid,p_article_id uuid,p_vote public.screening_vote)
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); old_vote public.screening_vote; other_vote public.screening_vote;
begin
 if uid is null or not private.is_project_member(p_project_id) or p_vote is null or p_vote not in ('include','exclude') then raise exception 'Invalid screening request' using errcode='42501'; end if;
 perform 1 from public.articles where id=p_article_id and project_id=p_project_id for update;
 if not found then raise exception 'Article unavailable'; end if;
 perform 1 from public.article_assignments where project_id=p_project_id and article_id=p_article_id and reviewer_id=uid for update;
 if not found then raise exception 'Article is not assigned to you' using errcode='42501'; end if;
 select vote into old_vote from public.screening_decisions where article_id=p_article_id and reviewer_id=uid;
 if old_vote is not distinct from p_vote then return; end if;
 -- Archive superseded state before removing it. All operations share the article lock.
 if old_vote is not null then
   insert into public.conflict_resolution_history(project_id,article_id,changed_by,previous_vote,new_vote,resolution_snapshot,arbitration_snapshot,proposal_snapshot)
   select p_project_id,p_article_id,uid,old_vote,p_vote,
     (select to_jsonb(r) from public.conflict_resolutions r where r.article_id=p_article_id),
     (select to_jsonb(r) from public.arbitration_requests r where r.article_id=p_article_id),
     coalesce((select jsonb_agg(to_jsonb(r)) from public.conflict_proposals r where r.article_id=p_article_id),'[]'::jsonb)
   where exists(select 1 from public.conflict_resolutions where article_id=p_article_id)
      or exists(select 1 from public.arbitration_requests where article_id=p_article_id)
      or exists(select 1 from public.conflict_proposals where article_id=p_article_id);
   delete from public.conflict_resolutions where article_id=p_article_id;
   delete from public.arbitration_requests where article_id=p_article_id;
   delete from public.conflict_proposals where article_id=p_article_id;
 end if;
 -- Record resolution while the original disagreement still exists (legacy validation trigger).
 if old_vote is not null and private.screening_pair_complete(p_project_id,p_article_id) then
   select vote into other_vote from public.screening_decisions where project_id=p_project_id and article_id=p_article_id and reviewer_id<>uid;
   if old_vote is distinct from other_vote and p_vote=other_vote then
     insert into public.conflict_resolutions(project_id,article_id,method,final_vote,decided_by,rationale)
     values(p_project_id,p_article_id,'discussion',p_vote,uid,'Reviewer revised their decision to match the other reviewer.');
   end if;
 end if;
 insert into public.screening_decisions(project_id,article_id,reviewer_id,vote) values(p_project_id,p_article_id,uid,p_vote)
 on conflict(article_id,reviewer_id) do update set vote=excluded.vote, submitted_at=clock_timestamp();
 insert into public.screening_decision_history(project_id,article_id,reviewer_id,previous_vote,new_vote) values(p_project_id,p_article_id,uid,old_vote,p_vote);
end; $$;

commit;
