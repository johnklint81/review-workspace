begin;
create function public.plan_reviewer_assignments(p_project_id uuid, p_reviewers uuid[], p_seed text, p_confirm_token text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a record; r uuid; chosen uuid; plan jsonb := '[]'; workloads jsonb := '{}';
  token text; result jsonb; n integer; total integer;
begin
  if not private.is_project_admin(p_project_id) then
    raise exception 'Project administrator access required' using errcode = '42501';
  end if;
  if p_reviewers is null or cardinality(p_reviewers) <> 3 or
    (select count(distinct x) from unnest(p_reviewers) x) <> 3 or
    (select count(*) from public.project_members where project_id=p_project_id and user_id=any(p_reviewers)) <> 3 then
    raise exception 'Select three distinct project members';
  end if;
  if p_seed is null or length(p_seed) not between 1 and 128 then raise exception 'Invalid seed'; end if;
  -- Serialize assignment operations and prevent changes to the input during planning.
  lock table public.project_members, public.articles, public.article_assignments in share row exclusive mode;
  if not private.is_project_admin(p_project_id) or
    (select count(*) from public.project_members where project_id=p_project_id and user_id=any(p_reviewers)) <> 3 then
    raise exception 'Project membership changed';
  end if;
  if exists(select 1 from public.article_assignments where project_id=p_project_id and not (reviewer_id=any(p_reviewers))) then
    raise exception 'Existing assignments involve a reviewer outside the selected team';
  end if;
  foreach r in array p_reviewers loop
    select count(*) into n from public.article_assignments where project_id=p_project_id and reviewer_id=r;
    workloads := jsonb_set(workloads,array[r::text],to_jsonb(n));
  end loop;
  select count(*) into total from public.articles where project_id=p_project_id;
  -- Complete partial assignments first, then allocate unassigned articles.
  for a in select ar.id, array(select aa.reviewer_id from public.article_assignments aa where aa.article_id=ar.id) as assigned
    from public.articles ar where ar.project_id=p_project_id
    order by (select count(*) from public.article_assignments aa where aa.article_id=ar.id) desc, md5(p_seed || ar.id::text), ar.id
  loop
    while cardinality(a.assigned)<2 loop
      select x into chosen from unnest(p_reviewers) x where not (x=any(a.assigned))
        order by (workloads->>x::text)::integer, md5(p_seed || a.id::text || x::text), x limit 1;
      plan := plan || jsonb_build_array(jsonb_build_object('article_id',a.id,'reviewer_id',chosen));
      workloads := jsonb_set(workloads,array[chosen::text],to_jsonb((workloads->>chosen::text)::integer+1));
      a.assigned := array_append(a.assigned,chosen);
    end loop;
  end loop;
  token := encode(sha256(convert_to(jsonb_build_object('project',p_project_id,'seed',p_seed,'plan',plan,'workloads',workloads,'total',total)::text,'UTF8')),'hex');
  result := jsonb_build_object('token',token,'seed',p_seed,'total_articles',total,'new_assignments',jsonb_array_length(plan),'workloads',workloads);
  if p_confirm_token is not null then
    if p_confirm_token <> token then raise exception 'Assignment preview is stale. Generate a new preview.'; end if;
    insert into public.article_assignments(project_id,article_id,reviewer_id)
      select p_project_id,(x->>'article_id')::uuid,(x->>'reviewer_id')::uuid from jsonb_array_elements(plan) x;
  end if;
  return result;
end;
$$;
revoke all on function public.plan_reviewer_assignments(uuid,uuid[],text,text) from public;
grant execute on function public.plan_reviewer_assignments(uuid,uuid[],text,text) to authenticated;
commit;
