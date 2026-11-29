-- Run only against the local test database after creating the third member.
begin;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='admin@example.com'),true);
set local role authenticated;
do $$
declare p uuid := '11111111-1111-4111-8111-111111111111'; ids uuid[]; v jsonb; w jsonb;
begin
 select array_agg(user_id order by user_id) into ids from public.project_members where project_id=p;
 v := public.plan_reviewer_assignments(p,ids,'local-test');
 w := public.plan_reviewer_assignments(p,ids,'local-test',v->>'token');
 if v <> w then raise exception 'Preview differs from commit'; end if;
 if exists(select 1 from public.articles a left join public.article_assignments aa on aa.article_id=a.id where a.project_id=p group by a.id having count(aa.reviewer_id)<>2) then raise exception 'Incorrect assignment count'; end if;
 if (public.plan_reviewer_assignments(p,ids,'local-test')->>'new_assignments')::int <> 0 then raise exception 'Repeated assignment not empty'; end if;
 raise notice 'PASS: allocation and repeated preview; workloads %',w->'workloads';
end $$;
reset role;
select set_config('request.jwt.claim.sub',(select id::text from auth.users where email='reviewer@example.com'),true);
set local role authenticated;
do $$ begin
 begin
 perform public.plan_reviewer_assignments('11111111-1111-4111-8111-111111111111',array[]::uuid[],'test');
 raise exception 'Reviewer unexpectedly authorized';
 exception when insufficient_privilege then raise notice 'PASS: reviewer denied'; end;
end $$;
rollback;
