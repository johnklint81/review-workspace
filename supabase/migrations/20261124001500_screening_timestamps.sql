begin;
create index if not exists screening_history_reviewer_article_time_idx on public.screening_decision_history(project_id,reviewer_id,article_id,changed_at);
create or replace function public.get_my_screening_articles(p_project_id uuid) returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'title',a.title,'abstract',a.abstract,'authors',a.authors,'publication_year',a.publication_year,'journal',a.journal,'doi',a.doi,'vote',d.vote,'initial_screened_at',case when d.vote is not null then coalesce(h.initial_at,case when h.revised_at is null then d.submitted_at end) end,'last_screened_at',case when d.vote is not null then coalesce(h.last_at,d.submitted_at) end,'last_revised_at',case when d.vote is not null then h.revised_at end) order by a.id),'[]'::jsonb)
 from public.article_assignments x join public.articles a on a.id=x.article_id and a.project_id=x.project_id
 left join public.screening_decisions d on d.article_id=x.article_id and d.reviewer_id=x.reviewer_id
 left join lateral (
   select min(changed_at) filter (where previous_vote is null) as initial_at,
          max(changed_at) as last_at,
          max(changed_at) filter (where previous_vote is not null) as revised_at
   from public.screening_decision_history h
   where h.project_id=x.project_id and h.article_id=x.article_id and h.reviewer_id=x.reviewer_id
 ) h on true
 where x.project_id=p_project_id and x.reviewer_id=auth.uid() and private.is_project_member(p_project_id);
$$;
revoke all on function public.get_my_screening_articles(uuid) from public;
grant execute on function public.get_my_screening_articles(uuid) to authenticated;
commit;
