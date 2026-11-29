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
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',:'u2',true);
SELECT public.save_my_screening_vote(:'p',:'a','exclude');
SELECT pg_temp.check_test((SELECT count(*)=1 FROM public.screening_decisions WHERE article_id=:'a'),'own vote visible');
SELECT set_config('request.jwt.claim.sub',:'u1',true);
SELECT pg_temp.check_test((SELECT count(*)=0 FROM public.screening_decisions WHERE article_id=:'a'),'admin blinded');
SELECT pg_temp.check_test(NOT has_table_privilege(current_user,'public.screening_decisions','UPDATE') AND NOT has_table_privilege(current_user,'public.screening_decisions','INSERT'),'direct vote writes denied');
SELECT pg_temp.check_test(NOT has_table_privilege(current_user,'public.conflict_resolutions','INSERT') AND NOT has_table_privilege(current_user,'public.conflict_messages','INSERT'),'direct conflict writes denied');
SELECT pg_temp.check_test((SELECT count(*)=0 FROM storage.objects WHERE bucket_id='review-backups'),'admin backup objects hidden');
SELECT public.save_my_screening_vote(:'p',:'a','include');
SELECT pg_temp.check_test((SELECT count(*)=2 FROM public.screening_decisions WHERE article_id=:'a'),'pair visible after completion');
SELECT public.post_conflict_message(:'p',:'a','Test discussion');
SELECT set_config('request.jwt.claim.sub',:'u3',true);
SELECT pg_temp.check_test((SELECT count(*)=0 FROM public.conflict_messages WHERE article_id=:'a'),'third reviewer cannot read discussion before request');
DO $$ BEGIN
 BEGIN PERFORM public.save_my_screening_vote(current_setting('test.p')::uuid,current_setting('test.a')::uuid,'include'); RAISE EXCEPTION 'FAIL: unassigned vote accepted'; EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS: unassigned vote denied'; END;
 BEGIN PERFORM public.act_on_conflict(current_setting('test.p')::uuid,current_setting('test.a')::uuid,'request'); RAISE EXCEPTION 'FAIL: unassigned request accepted'; EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS: unassigned request denied'; END;
END $$;
SELECT set_config('request.jwt.claim.sub',:'u1',true);
SELECT public.act_on_conflict(:'p',:'a','request');
SELECT set_config('request.jwt.claim.sub',:'u3',true);
SELECT pg_temp.check_test((SELECT count(*)=1 FROM public.conflict_messages WHERE article_id=:'a'),'arbitrator reads discussion');
DO $$ BEGIN BEGIN PERFORM public.act_on_conflict(current_setting('test.p')::uuid,current_setting('test.a')::uuid,'arbitrate','include',''); RAISE EXCEPTION 'FAIL: empty rationale accepted'; EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS: empty rationale denied'; END; END $$;
SELECT public.act_on_conflict(:'p',:'a','arbitrate','include','Test rationale');
SELECT pg_temp.check_test((SELECT count(*)=1 FROM public.conflict_resolutions WHERE article_id=:'a' AND method='arbitration'),'arbitration saved');
SELECT set_config('request.jwt.claim.sub',:'u2',true);
SELECT public.save_my_screening_vote(:'p',:'a','include');
SELECT pg_temp.check_test((SELECT count(*)=1 FROM public.conflict_resolutions WHERE article_id=:'a' AND method='discussion'),'revision supersedes arbitration');
SELECT pg_temp.check_test((public.get_review_statistics(:'p')->>'disagreements')::int=1,'initial disagreement preserved');
SELECT public.save_my_screening_vote(:'p',:'a','exclude');
SELECT pg_temp.check_test((SELECT count(*)=0 FROM public.conflict_resolutions WHERE article_id=:'a'),'conflict reopened');
SELECT pg_temp.check_test((SELECT count(*)=2 FROM public.conflict_resolution_history WHERE article_id=:'a'),'superseded resolutions archived');
SELECT public.act_on_conflict(:'p',:'a','request');
SELECT public.act_on_conflict(:'p',:'a','agree','include');
SELECT pg_temp.check_test((SELECT count(*)=0 FROM public.arbitration_requests WHERE article_id=:'a'),'pending arbitration cancelled');
SELECT pg_temp.check_test((SELECT count(*)=1 FROM public.conflict_resolutions WHERE article_id=:'a' AND method='discussion'),'single reviewer resolves');
RESET ROLE;
ROLLBACK;
\echo Security fixture rolled back successfully.
