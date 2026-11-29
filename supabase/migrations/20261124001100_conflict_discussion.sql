begin;
create function private.can_read_conflict_thread(p uuid, a uuid)
returns boolean language sql stable security definer set search_path = '' as $$
 select private.is_project_member(p) and exists (
 select 1 from public.article_assignments x where x.project_id=p and x.article_id=a and x.reviewer_id=auth.uid()
 ) and private.screening_pair_complete(p,a);
$$;
revoke all on function private.can_read_conflict_thread(uuid,uuid) from public;
grant execute on function private.can_read_conflict_thread(uuid,uuid) to authenticated;
drop policy messages_read on public.conflict_messages;
create policy messages_read on public.conflict_messages for select to authenticated
using (private.can_read_conflict_thread(project_id,article_id));
create function public.post_conflict_message(p_project_id uuid,p_article_id uuid,p_body text)
returns void language plpgsql security definer set search_path = '' as $$
begin
 if not private.can_read_conflict_thread(p_project_id,p_article_id) then
 raise exception 'Discussion access denied' using errcode='42501';
 end if;
 perform 1 from public.articles where project_id=p_project_id and id=p_article_id for update;
 if not private.can_read_conflict_thread(p_project_id,p_article_id)
 or (select count(distinct vote) from public.screening_decisions where project_id=p_project_id and article_id=p_article_id) <> 2
 or exists(select 1 from public.conflict_resolutions where project_id=p_project_id and article_id=p_article_id) then
 raise exception 'No active conflict';
 end if;
 if p_body is null or length(btrim(p_body)) not between 1 and 10000 then
 raise exception 'Message must contain 1 to 10000 characters';
 end if;
 insert into public.conflict_messages(project_id,article_id,author_id,body)
 values(p_project_id,p_article_id,auth.uid(),btrim(p_body));
end;
$$;
revoke all on function public.post_conflict_message(uuid,uuid,text) from public,anon;
grant execute on function public.post_conflict_message(uuid,uuid,text) to authenticated;
commit;
