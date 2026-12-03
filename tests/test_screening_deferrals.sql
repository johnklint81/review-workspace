\set ON_ERROR_STOP on
BEGIN;
-- Isolated fixture using existing local test accounts; no persistent changes.
DO $$
BEGIN
 IF (SELECT count(*) FROM auth.users WHERE email IN ('admin@example.com','reviewer@example.com','reviewer2@example.com')) <> 3 THEN RAISE EXCEPTION 'Three local test accounts required'; END IF;
END $$;
SELECT gen_random_uuid() AS p, gen_random_uuid() AS a, gen_random_uuid() AS b \gset
SELECT id AS u1 FROM auth.users WHERE email='admin@example.com' \gset
SELECT id AS u2 FROM auth.users WHERE email='reviewer@example.com' \gset
SELECT id AS u3 FROM auth.users WHERE email='reviewer2@example.com' \gset
INSERT INTO public.projects(id,title) VALUES (:'p','Security test fixture');
INSERT INTO public.project_members(project_id,user_id,display_name,role) VALUES (:'p',:'u1','Admin','admin'),(:'p',:'u2','Reviewer','reviewer'),(:'p',:'u3','Third','reviewer');
INSERT INTO public.articles(id,project_id,source,title) VALUES (:'a',:'p','manual','Security A'),(:'b',:'p','manual','Security B');
INSERT INTO public.article_assignments(project_id,article_id,reviewer_id) VALUES (:'p',:'a',:'u1'),(:'p',:'a',:'u2'),(:'p',:'b',:'u1'),(:'p',:'b',:'u2');
SELECT set_config('test.p',:'p',true),set_config('test.a',:'a',true),set_config('test.b',:'b',true),set_config('test.u1',:'u1',true),set_config('test.u2',:'u2',true),set_config('test.u3',:'u3',true);
CREATE FUNCTION pg_temp.check_test(ok boolean, label text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %',label; END IF; RAISE NOTICE 'PASS: %',label; END $$;
SELECT pg_temp.check_test(NOT has_function_privilege('anon','public.set_my_screening_position(uuid,uuid,boolean)','EXECUTE'),'anonymous RPC denied');
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',:'u2',true);
SELECT public.set_my_screening_position(:'p',:'a',true);
SELECT public.set_my_screening_position(:'p',:'b',false);
SELECT pg_temp.check_test((SELECT count(*)=1 FROM public.screening_deferrals WHERE project_id=:'p'),'own deferral visible');
SELECT pg_temp.check_test((SELECT count(*)=1 FROM public.screening_positions WHERE project_id=:'p' AND article_id=:'b'),'position saved');
SELECT pg_temp.check_test((SELECT count(*)=0 FROM public.screening_decisions WHERE project_id=:'p'),'skip creates no vote');
SELECT pg_temp.check_test((public.get_review_statistics(:'p')->>'completed_decisions')::int=0,'statistics unchanged');
SELECT pg_temp.check_test(EXISTS(SELECT 1 FROM jsonb_array_elements(public.get_my_screening_articles(:'p')) r WHERE r->>'id'=:'a' AND r->>'deferred_at' IS NOT NULL),'RPC returns deferral');
SELECT pg_temp.check_test(EXISTS(SELECT 1 FROM jsonb_array_elements(public.get_my_screening_articles(:'p')) r WHERE r->>'id'=:'b' AND (r->>'resume')::boolean),'RPC returns position');
SELECT pg_temp.check_test(NOT has_table_privilege(current_user,'public.screening_deferrals','INSERT') AND NOT has_table_privilege(current_user,'public.screening_deferrals','UPDATE') AND NOT has_table_privilege(current_user,'public.screening_deferrals','DELETE'),'direct deferral writes denied');
SELECT pg_temp.check_test(NOT has_table_privilege(current_user,'public.screening_positions','INSERT') AND NOT has_table_privilege(current_user,'public.screening_positions','UPDATE') AND NOT has_table_privilege(current_user,'public.screening_positions','DELETE'),'direct position writes denied');
SELECT set_config('request.jwt.claim.sub',:'u1',true);
SELECT pg_temp.check_test((SELECT count(*)=0 FROM public.screening_deferrals WHERE project_id=:'p'),'admin cannot see reviewer deferral');
SELECT pg_temp.check_test((SELECT count(*)=0 FROM public.screening_positions WHERE project_id=:'p'),'admin cannot see reviewer position');
SELECT set_config('request.jwt.claim.sub',:'u3',true);
DO $$ BEGIN
 BEGIN PERFORM public.set_my_screening_position(current_setting('test.p')::uuid,current_setting('test.a')::uuid,true); RAISE EXCEPTION 'FAIL: unassigned skip accepted'; EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS: unassigned skip denied'; END;
END $$;
SELECT set_config('request.jwt.claim.sub',:'u2',true);
SELECT public.save_my_screening_vote(:'p',:'a','include');
SELECT pg_temp.check_test((SELECT count(*)=0 FROM public.screening_deferrals WHERE project_id=:'p'),'vote clears deferral');
DO $$ BEGIN
 BEGIN PERFORM public.set_my_screening_position(current_setting('test.p')::uuid,current_setting('test.a')::uuid,true); RAISE EXCEPTION 'FAIL: screened skip accepted'; EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'Already screened' THEN RAISE; END IF; RAISE NOTICE 'PASS: screened skip denied'; END;
END $$;
SELECT public.set_my_screening_position(:'p',:'b',true);
RESET ROLE;
SELECT pg_temp.check_test(jsonb_array_length(private.reset_snapshot(:'p')->'screening_deferrals')=1,'snapshot includes deferrals');
SELECT pg_temp.check_test(jsonb_array_length(private.reset_snapshot(:'p')->'screening_positions')=1,'snapshot includes positions');
ROLLBACK;
