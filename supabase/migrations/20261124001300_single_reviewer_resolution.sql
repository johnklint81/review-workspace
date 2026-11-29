begin;
drop trigger guard_resolution_work on public.screening_decisions;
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
 if exists(select 1 from public.conflict_resolutions where article_id=p_article_id) then raise exception 'Resolved conflict: revision requires reassessment (planned in 10C)'; end if;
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
create or replace function public.act_on_conflict(p_project_id uuid,p_article_id uuid,p_action text,p_vote public.screening_vote default null,p_rationale text default null) returns void language plpgsql security definer set search_path='' as $$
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
 elsif p_action='propose' or p_action='agree' then
  if not assigned or p_vote is null or not exists(select 1 from public.screening_decisions where project_id=p_project_id and article_id=p_article_id and reviewer_id<>u and vote=p_vote) then
   raise exception 'Choose the other reviewer decision' using errcode='42501';
  end if;
  perform public.save_my_screening_vote(p_project_id,p_article_id,p_vote);
 elsif p_action='arbitrate' then
  if assigned or arb is distinct from u or p_vote is null or p_vote not in ('include','exclude') or p_rationale is null or length(btrim(p_rationale)) not between 1 and 10000 then raise exception 'Arbitration not permitted or rationale missing' using errcode='42501'; end if;
  insert into public.conflict_resolutions(project_id,article_id,method,final_vote,decided_by,rationale) values(p_project_id,p_article_id,'arbitration',p_vote,u,btrim(p_rationale));
 else raise exception 'Unknown action'; end if;
end; $$;
create or replace function public.get_review_statistics(p_project_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_total_articles integer := 0;
  v_fully_assigned_articles integer := 0;
  v_required_decisions integer := 0;
  v_completed_decisions integer := 0;
  v_fully_screened integer := 0;
  v_partially_screened integer := 0;
  v_not_started integer := 0;
  v_screened_with_two integer := 0;
  v_agreements integer := 0;
  v_disagreements integer := 0;
  v_unresolved_conflicts integer := 0;
  v_resolved_by_discussion integer := 0;
  v_resolved_by_arbitration integer := 0;
  v_decision_completion_rate numeric := 0;
  v_assignment_completion_rate numeric := 0;
  v_agreement_rate numeric := 0;
  v_reviewer_stats jsonb := '[]'::jsonb;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.project_members pm
    where pm.project_id = p_project_id
      and pm.user_id = v_user_id
  ) then
    raise exception 'Project membership required' using errcode = '42501';
  end if;

  select count(*)::int
    into v_total_articles
    from public.articles a
   where a.project_id = p_project_id;

  select count(*)::int
    into v_fully_assigned_articles
    from (
      select aa.article_id
      from public.article_assignments aa
      where aa.project_id = p_project_id
      group by aa.article_id
      having count(distinct aa.reviewer_id) = 2
    ) assigned;

  select count(*)::int
    into v_required_decisions
    from public.article_assignments aa
   where aa.project_id = p_project_id;

  select count(distinct (sd.article_id, sd.reviewer_id))::int
    into v_completed_decisions
    from public.screening_decisions sd
   where sd.project_id = p_project_id
     and exists (
       select 1
       from public.article_assignments aa
       where aa.project_id = sd.project_id
         and aa.article_id = sd.article_id
         and aa.reviewer_id = sd.reviewer_id
     );

  with article_state as (
    select
      a.id,
      (
        select count(distinct aa.reviewer_id)
        from public.article_assignments aa
        where aa.project_id = a.project_id
          and aa.article_id = a.id
      )::int as assigned_reviewers,
      (
        select count(distinct sd.reviewer_id)
        from public.screening_decisions sd
        where sd.project_id = a.project_id
          and sd.article_id = a.id
          and exists (
            select 1
            from public.article_assignments aa2
            where aa2.project_id = sd.project_id
              and aa2.article_id = sd.article_id
              and aa2.reviewer_id = sd.reviewer_id
          )
      )::int as completed_reviewers
    from public.articles a
    where a.project_id = p_project_id
  )
  select
    count(*) filter (
      where assigned_reviewers = 2
        and completed_reviewers = 2
    )::int,
    count(*) filter (
      where completed_reviewers > 0
        and not (
          assigned_reviewers = 2
          and completed_reviewers = 2
        )
    )::int,
    count(*) filter (
      where completed_reviewers = 0
    )::int
  into
    v_fully_screened,
    v_partially_screened,
    v_not_started
  from article_state;

  v_screened_with_two := v_fully_screened;

  with two_reviewer_articles as (
    select a.id as article_id
    from public.articles a
    where a.project_id = p_project_id
      and (
        select count(distinct aa.reviewer_id)
        from public.article_assignments aa
        where aa.project_id = a.project_id
          and aa.article_id = a.id
      ) = 2
      and (
        select count(distinct sd.reviewer_id)
        from public.screening_decisions sd
        where sd.project_id = a.project_id
          and sd.article_id = a.id
          and exists (
            select 1
            from public.article_assignments aa2
            where aa2.project_id = sd.project_id
              and aa2.article_id = sd.article_id
              and aa2.reviewer_id = sd.reviewer_id
          )
      ) = 2
  ),
  decision_patterns as (
    select
      tra.article_id,
      count(distinct coalesce((select h.new_vote from public.screening_decision_history h where h.project_id=sd.project_id and h.article_id=sd.article_id and h.reviewer_id=sd.reviewer_id order by h.changed_at,h.id limit 1),sd.vote)::text) as distinct_votes
    from two_reviewer_articles tra
    join public.screening_decisions sd
      on sd.project_id = p_project_id
     and sd.article_id = tra.article_id
     and exists (
       select 1
       from public.article_assignments aa
       where aa.project_id = sd.project_id
         and aa.article_id = sd.article_id
         and aa.reviewer_id = sd.reviewer_id
     )
    group by tra.article_id
  )
  select
    count(*) filter (where distinct_votes = 1)::int,
    count(*) filter (where distinct_votes > 1)::int
  into v_agreements, v_disagreements
  from decision_patterns;

  select count(*)::int
    into v_unresolved_conflicts
    from (
      select sd.article_id
      from public.screening_decisions sd
      where sd.project_id = p_project_id
        and exists (
          select 1
          from public.article_assignments aa
          where aa.project_id = sd.project_id
            and aa.article_id = sd.article_id
            and aa.reviewer_id = sd.reviewer_id
        )
      group by sd.article_id
      having count(distinct sd.reviewer_id) = 2
         and count(distinct sd.vote::text) > 1
    ) conflicts
    where not exists (
      select 1
      from public.conflict_resolutions cr
      where cr.project_id = p_project_id
        and cr.article_id = conflicts.article_id
    );

  select
    count(*) filter (where cr.method = 'discussion')::int,
    count(*) filter (where cr.method = 'arbitration')::int
  into v_resolved_by_discussion, v_resolved_by_arbitration
  from public.conflict_resolutions cr
  where cr.project_id = p_project_id;

  v_decision_completion_rate := case
    when v_required_decisions = 0 then 0
    else round(
      (v_completed_decisions::numeric / v_required_decisions::numeric) * 100,
      1
    )
  end;

  v_assignment_completion_rate := case
    when v_total_articles = 0 then 0
    else round(
      (v_fully_assigned_articles::numeric / v_total_articles::numeric) * 100,
      1
    )
  end;

  v_agreement_rate := case
    when (v_agreements + v_disagreements) = 0 then 0
    else round(
      (v_agreements::numeric / (v_agreements + v_disagreements)::numeric) * 100,
      1
    )
  end;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'user_id', x.user_id,
        'display_name', x.display_name,
        'assigned', x.assigned,
        'completed', x.completed,
        'remaining', greatest(x.assigned - x.completed, 0),
        'completion_rate', case
          when x.assigned = 0 then 0
          else round((x.completed::numeric / x.assigned::numeric) * 100, 1)
        end
      )
      order by x.completed desc, x.display_name
    ),
    '[]'::jsonb
  )
  into v_reviewer_stats
  from (
    select
      pm.user_id,
      pm.display_name,
      count(distinct aa.article_id)::int as assigned,

      -- IMPORTANT: count actual decision rows.
      -- COUNT(DISTINCT (NULL, NULL)) would incorrectly return 1
      -- for a LEFT JOIN with no screening decisions.
      count(sd.id)::int as completed

    from public.project_members pm
    left join public.article_assignments aa
      on aa.project_id = pm.project_id
     and aa.reviewer_id = pm.user_id
    left join public.screening_decisions sd
      on sd.project_id = aa.project_id
     and sd.article_id = aa.article_id
     and sd.reviewer_id = aa.reviewer_id
    where pm.project_id = p_project_id
    group by pm.user_id, pm.display_name
  ) x;

  return jsonb_build_object(
    'total_articles', v_total_articles,
    'fully_assigned_articles', v_fully_assigned_articles,
    'assignment_completion_rate', v_assignment_completion_rate,
    'required_decisions', v_required_decisions,
    'completed_decisions', v_completed_decisions,
    'decision_completion_rate', v_decision_completion_rate,
    'fully_screened_articles', v_fully_screened,
    'partially_screened_articles', v_partially_screened,
    'not_started_articles', v_not_started,
    'screened_with_two_decisions', v_screened_with_two,
    'agreements', v_agreements,
    'disagreements', v_disagreements,
    'agreement_rate', v_agreement_rate,
    'unresolved_conflicts', v_unresolved_conflicts,
    'resolved_by_discussion', v_resolved_by_discussion,
    'resolved_by_arbitration', v_resolved_by_arbitration,
    'reviewer_stats', v_reviewer_stats
  );
end;
$$;

revoke all
on function public.get_review_statistics(uuid)
from public;

grant execute
on function public.get_review_statistics(uuid)
to authenticated;
commit;
