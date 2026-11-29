-- Run only against local PostgreSQL as postgres.
\set ON_ERROR_STOP on
begin;
do $$
begin
  if not exists (select 1 from public.project_members pm join auth.users u on u.id=pm.user_id
    where u.email='reviewer@example.com' and pm.role='reviewer'
    and pm.project_id='11111111-1111-4111-8111-111111111111') then
    raise exception 'Local reviewer fixture missing';
  end if;
end $$;
select set_config('request.jwt.claim.sub', id::text, true) from auth.users where email='reviewer@example.com';
set local role authenticated;
do $$
begin
  begin
    perform public.import_bibliographic_articles('11111111-1111-4111-8111-111111111111',
      jsonb_build_array(jsonb_build_object('title','Unauthorized test ' || gen_random_uuid()::text)));
    raise exception 'FAIL: reviewer import was allowed';
  exception when insufficient_privilege then
    if sqlerrm <> 'Project administrator access required' then raise; end if;
    raise notice 'PASS: reviewer import rejected by explicit administrator check';
  end;
end $$;
rollback;
