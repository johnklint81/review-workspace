begin;
-- Avoid recursive RLS when counting votes. Only expose a boolean, never a vote.
create function private.screening_pair_complete(p_project_id uuid, p_article_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
 select private.is_project_member(p_project_id) and (
   select count(*) = 2 from public.screening_decisions d
   join public.article_assignments a on a.project_id=d.project_id
     and a.article_id=d.article_id and a.reviewer_id=d.reviewer_id
   where d.project_id=p_project_id and d.article_id=p_article_id
 );
$$;
revoke all on function private.screening_pair_complete(uuid,uuid) from public;
grant execute on function private.screening_pair_complete(uuid,uuid) to authenticated;
drop policy decisions_read on public.screening_decisions;
create policy decisions_read on public.screening_decisions for select to authenticated
using (private.is_project_member(project_id) and
 (reviewer_id=auth.uid() or private.screening_pair_complete(project_id,article_id)));
-- Aggregate statistics must count hidden decisions too. Existing function checks membership.
alter function public.get_review_statistics(uuid) security definer;
alter function public.get_review_statistics(uuid) set search_path = public, pg_temp;
-- Disable legacy direct conflict writes until the consensus/arbitration RPCs are installed.
revoke insert, update, delete on public.conflict_messages, public.conflict_resolutions from authenticated, anon;
commit;
