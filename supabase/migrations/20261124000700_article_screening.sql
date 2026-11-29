begin;
create table public.screening_decision_history (
 id uuid primary key default gen_random_uuid(),
 project_id uuid not null references public.projects(id) on delete cascade,
 article_id uuid not null,
 reviewer_id uuid not null,
 previous_vote public.screening_vote,
 new_vote public.screening_vote not null,
 changed_at timestamptz not null default clock_timestamp(),
 foreign key (project_id, article_id) references public.articles(project_id,id) on delete cascade
);
alter table public.screening_decision_history enable row level security;
revoke all on public.screening_decision_history from anon, authenticated;
grant select on public.screening_decision_history to authenticated;
create policy own_history on public.screening_decision_history for select to authenticated using (reviewer_id = auth.uid() and private.is_project_member(project_id));
create function public.save_my_screening_vote(p_project_id uuid,p_article_id uuid,p_vote public.screening_vote)
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); old_vote public.screening_vote;
begin
 if uid is null or not private.is_project_member(p_project_id) or p_vote is null or p_vote not in ('include','exclude') then raise exception 'Invalid screening request' using errcode='42501'; end if;
 perform 1 from public.articles where id=p_article_id and project_id=p_project_id for update;
 if not found then raise exception 'Article unavailable'; end if;
 perform 1 from public.article_assignments where project_id=p_project_id and article_id=p_article_id and reviewer_id=uid for update;
 if not found then raise exception 'Article is not assigned to you' using errcode='42501'; end if;
 select vote into old_vote from public.screening_decisions where article_id=p_article_id and reviewer_id=uid;
 if old_vote is not distinct from p_vote then return; end if;
 if exists(select 1 from public.conflict_resolutions where article_id=p_article_id) then raise exception 'Resolved conflict: revision requires reassessment (planned in 10C)'; end if;
 insert into public.screening_decisions(project_id,article_id,reviewer_id,vote) values(p_project_id,p_article_id,uid,p_vote)
 on conflict(article_id,reviewer_id) do update set vote=excluded.vote, submitted_at=clock_timestamp();
 insert into public.screening_decision_history(project_id,article_id,reviewer_id,previous_vote,new_vote) values(p_project_id,p_article_id,uid,old_vote,p_vote);
end; $$;
revoke all on function public.save_my_screening_vote(uuid,uuid,public.screening_vote) from public;
grant execute on function public.save_my_screening_vote(uuid,uuid,public.screening_vote) to authenticated;
-- Serialize resolution creation with screening revisions.
create function private.lock_resolution_article() returns trigger language plpgsql security definer set search_path='' as $$
begin
 perform 1 from public.articles where id=new.article_id and project_id=new.project_id for update;
 return new;
end; $$;
create trigger a_lock_resolution_article before insert on public.conflict_resolutions for each row execute function private.lock_resolution_article();
-- All app writes now go through the audited RPC.
revoke insert, update, delete on public.screening_decisions from authenticated, anon;
create function public.get_my_screening_articles(p_project_id uuid) returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'title',a.title,'abstract',a.abstract,'authors',a.authors,'publication_year',a.publication_year,'journal',a.journal,'doi',a.doi,'vote',d.vote) order by a.id),'[]'::jsonb)
 from public.article_assignments x join public.articles a on a.id=x.article_id and a.project_id=x.project_id
 left join public.screening_decisions d on d.article_id=x.article_id and d.reviewer_id=x.reviewer_id
 where x.project_id=p_project_id and x.reviewer_id=auth.uid() and private.is_project_member(p_project_id);
$$;
revoke all on function public.get_my_screening_articles(uuid) from public;
grant execute on function public.get_my_screening_articles(uuid) to authenticated;
commit;
