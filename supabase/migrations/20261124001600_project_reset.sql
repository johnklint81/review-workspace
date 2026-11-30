begin;
create table private.project_reset_settings (project_id uuid primary key references public.projects(id), enabled boolean not null default false);
create table private.project_reset_audit (id uuid primary key default gen_random_uuid(), project_id uuid not null, actor_id uuid not null, reset_at timestamptz not null default now(), backup_path text not null unique, counts jsonb not null);
revoke all on private.project_reset_settings, private.project_reset_audit from public, anon, authenticated;
create function public.project_reset_enabled(p_project_id uuid) returns boolean language sql stable security definer set search_path = '' as $$
 select private.is_project_admin(p_project_id) and exists(select 1 from private.project_reset_settings where project_id=p_project_id and enabled);
$$;
revoke all on function public.project_reset_enabled(uuid) from public, anon, authenticated;
grant execute on function public.project_reset_enabled(uuid) to authenticated;
create function private.reset_snapshot(p_project_id uuid) returns jsonb language sql stable set search_path = '' as $$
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
'conflict_resolution_history', (select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)), '[]'::jsonb) from public.conflict_resolution_history t where t.project_id=p_project_id));
$$;
revoke all on function private.reset_snapshot(uuid) from public, anon, authenticated;
create function public.prepare_project_reset(p_project_id uuid, p_actor uuid) returns jsonb language plpgsql security definer set search_path = '' as $$
declare s jsonb;
begin
 if not exists(select 1 from public.project_members where project_id=p_project_id and user_id=p_actor and role='admin') or not exists(select 1 from private.project_reset_settings where project_id=p_project_id and enabled) then raise exception 'Reset not authorized'; end if;
 s := private.reset_snapshot(p_project_id);
 return jsonb_build_object('tables',s,'fingerprint',encode(sha256(convert_to(s::text,'UTF8')),'hex'));
end; $$;
revoke all on function public.prepare_project_reset(uuid,uuid) from public, anon, authenticated;
grant execute on function public.prepare_project_reset(uuid,uuid) to service_role;
create function public.finish_project_reset(p_project_id uuid,p_actor uuid,p_fingerprint text,p_backup_path text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare s jsonb; counts jsonb;
begin
 set local lock_timeout = '5s';
 lock table private.project_reset_settings in share row exclusive mode;
 lock table public.projects, public.project_members, public.articles, public.article_assignments, public.screening_decisions, public.conflict_messages, public.conflict_resolutions, public.model_characterizations, public.screening_decision_history, public.conflict_proposals, public.arbitration_requests, public.conflict_resolution_history in share row exclusive mode;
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
 delete from public.article_assignments where project_id=p_project_id;
 delete from public.articles where project_id=p_project_id;
 insert into private.project_reset_audit(project_id,actor_id,backup_path,counts) values(p_project_id,p_actor,p_backup_path,counts);
 return counts;
end; $$;
revoke all on function public.finish_project_reset(uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.finish_project_reset(uuid,uuid,text,text) to service_role;
commit;
