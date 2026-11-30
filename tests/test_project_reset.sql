\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
 IF (SELECT count(*) FROM auth.users WHERE email IN ('admin@example.com','reviewer@example.com','reviewer2@example.com')) <> 3 THEN RAISE EXCEPTION 'Three local test accounts required'; END IF;
END $$;
SELECT gen_random_uuid() AS p, gen_random_uuid() AS other, gen_random_uuid() AS a, gen_random_uuid() AS b \gset
SELECT id AS u1 FROM auth.users WHERE email='admin@example.com' \gset
SELECT id AS u2 FROM auth.users WHERE email='reviewer@example.com' \gset
INSERT INTO public.projects(id,title) VALUES (:'p','Reset fixture'),(:'other','Isolation fixture');
INSERT INTO public.project_members(project_id,user_id,display_name,role) VALUES (:'p',:'u1','Admin','admin'),(:'p',:'u2','Reviewer','reviewer'),(:'other',:'u1','Admin','admin');
INSERT INTO public.articles(id,project_id,source,title) VALUES (:'a',:'p','manual','Reset article'),(:'b',:'other','manual','Keep article');
INSERT INTO public.article_assignments(project_id,article_id,reviewer_id) VALUES (:'p',:'a',:'u1'),(:'p',:'a',:'u2');
SELECT set_config('test.p',:'p',true),set_config('test.u1',:'u1',true),set_config('test.u2',:'u2',true);
CREATE FUNCTION pg_temp.check_test(ok boolean, label text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %',label; END IF; RAISE NOTICE 'PASS: %',label; END $$;
CREATE FUNCTION pg_temp.expect_error(stmt text, expected text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE msg text;
BEGIN
 BEGIN EXECUTE stmt; EXCEPTION WHEN OTHERS THEN GET STACKED DIAGNOSTICS msg = MESSAGE_TEXT; END;
 IF msg IS NULL OR position(expected in msg)=0 THEN RAISE EXCEPTION 'FAIL: expected %, got %',expected,msg; END IF;
 RAISE NOTICE 'PASS: rejected with %',expected;
END $$;
SELECT pg_temp.check_test(NOT has_function_privilege('authenticated','public.prepare_project_reset(uuid,uuid)','EXECUTE') AND NOT has_function_privilege('authenticated','public.finish_project_reset(uuid,uuid,text,text)','EXECUTE'),'authenticated RPC denied');
SELECT pg_temp.check_test(NOT has_function_privilege('anon','public.prepare_project_reset(uuid,uuid)','EXECUTE') AND NOT has_function_privilege('anon','public.finish_project_reset(uuid,uuid,text,text)','EXECUTE'),'anonymous RPC denied');
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub',:'u1',true);
SELECT pg_temp.check_test(public.project_reset_enabled(:'p') IS FALSE,'disabled by default');
SELECT public.save_my_screening_vote(:'p',:'a','include');
RESET ROLE;
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(format('SELECT public.prepare_project_reset(%L,%L)', :'p',:'u1'),'Reset not authorized');
RESET ROLE;
INSERT INTO private.project_reset_settings VALUES (:'p',true);
SET LOCAL ROLE authenticated;
SELECT pg_temp.check_test(public.project_reset_enabled(:'p'),'admin sees enabled mode');
SELECT set_config('request.jwt.claim.sub',:'u2',true);
SELECT pg_temp.check_test(public.project_reset_enabled(:'p') IS FALSE,'reviewer cannot enable reset');
RESET ROLE;
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(format('SELECT public.prepare_project_reset(%L,%L)', :'p',:'u2'),'Reset not authorized');
SELECT public.prepare_project_reset(:'p',:'u1')->>'fingerprint' AS fp \gset
SELECT pg_temp.expect_error(format('SELECT public.finish_project_reset(%L,%L,%L,%L)', :'p',:'u1',:'fp',:'p'||'/missing.json'),'Protected backup missing');
RESET ROLE;
SELECT pg_temp.check_test((SELECT count(*)=1 FROM public.articles WHERE project_id=:'p'),'missing backup preserves article');
UPDATE public.articles SET title='Changed after snapshot' WHERE id=:'a';
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(format('SELECT public.finish_project_reset(%L,%L,%L,%L)', :'p',:'u1',:'fp',:'p'||'/missing.json'),'Review data changed');
SELECT public.prepare_project_reset(:'p',:'u1')->>'fingerprint' AS fp \gset
RESET ROLE;
UPDATE private.project_reset_settings SET enabled=false WHERE project_id=:'p';
SET LOCAL ROLE service_role;
SELECT pg_temp.expect_error(format('SELECT public.finish_project_reset(%L,%L,%L,%L)', :'p',:'u1',:'fp',:'p'||'/missing.json'),'Reset not authorized');
RESET ROLE;
SELECT pg_temp.check_test((SELECT count(*)=1 FROM public.articles WHERE project_id=:'p'),'failed resets preserve target');
SELECT pg_temp.check_test((SELECT count(*)=1 FROM public.articles WHERE project_id=:'other'),'other project unchanged after rejected resets');
SELECT pg_temp.check_test((SELECT count(*)=0 FROM private.project_reset_audit WHERE project_id=:'p'),'failed resets create no success audit');
ROLLBACK;
\echo Reset negative-test fixture rolled back successfully.
