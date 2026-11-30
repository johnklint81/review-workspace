"""Local-only RPC concurrency test. Uses real temporary Storage objects."""
import os
import getpass
import json
import time
import requests
import uuid
from concurrent.futures import ThreadPoolExecutor
import psycopg

DSN = 'postgresql://postgres:postgres@127.0.0.1:54322/postgres'
p, other, a, b = [uuid.uuid4() for _ in range(4)]
paths = [f'{p}/concurrency-{uuid.uuid4()}.json' for _ in range(2)]

URL = "http://127.0.0.1:54321"
KEY = os.environ.get("LOCAL_SUPABASE_SERVICE_ROLE_KEY") or getpass.getpass("Local legacy service_role JWT: ")
HEADERS = {"apikey": KEY, "Authorization": f"Bearer {KEY}"}

def upload(path, snapshot):
    r = requests.post(f"{URL}/storage/v1/object/review-backups/{path}", headers={**HEADERS, "Content-Type": "application/json", "x-upsert": "false"}, data=json.dumps(snapshot), timeout=30)
    r.raise_for_status()

def remove(path):
    r = requests.delete(f"{URL}/storage/v1/object/review-backups", headers=HEADERS, json={"prefixes": [path]}, timeout=30)
    r.raise_for_status()

def connect():
    return psycopg.connect(DSN, autocommit=True, connect_timeout=5, options='-c statement_timeout=20000')

def scalar(c, sql, args=()):
    return c.execute(sql, args).fetchone()[0]

def check(ok, label):
    if not ok:
        raise AssertionError(label)
    print('PASS:', label, flush=True)

def prepare(c):
    with c.transaction():
        c.execute('SET LOCAL ROLE service_role')
        return scalar(c, 'SELECT public.prepare_project_reset(%s,%s)', (p, admin))

def finish(c, fingerprint, path):
    with c.transaction():
        c.execute('SET LOCAL ROLE service_role')
        return scalar(c, 'SELECT public.finish_project_reset(%s,%s,%s,%s)', (p, admin, fingerprint, path))

def attempt(fingerprint, path):
    with connect() as c:
        try:
            return ('ok', finish(c, fingerprint, path))
        except psycopg.Error as e:
            return (e.sqlstate, str(e))

def vote(c, article):
    c.execute('SET LOCAL ROLE authenticated')
    c.execute("SELECT set_config('request.jwt.claim.sub',%s,true)", (str(reviewer),))
    c.execute("SELECT public.save_my_screening_vote(%s,%s,'include')", (p, article))

def baseline(c):
    return scalar(c, "SELECT private.reset_snapshot('11111111-1111-4111-8111-111111111111')")

with connect() as db:
    admin = scalar(db, "SELECT id FROM auth.users WHERE email='admin@example.com'")
    reviewer = scalar(db, "SELECT id FROM auth.users WHERE email='reviewer@example.com'")
    original = baseline(db)
    print('Temporary project IDs:', p, other, flush=True)
    try:
        with db.transaction():
            for project, article in [(p,a),(other,b)]:
                db.execute('INSERT INTO public.projects(id,title) VALUES (%s,%s)', (project,'Concurrency fixture'))
                db.execute("INSERT INTO public.project_members(project_id,user_id,display_name,role) VALUES (%s,%s,'Admin','admin'),(%s,%s,'Reviewer','reviewer')", (project,admin,project,reviewer))
                db.execute("INSERT INTO public.articles(id,project_id,source,title) VALUES (%s,%s,'manual','Concurrency fixture')", (article,project))
                db.execute('INSERT INTO public.article_assignments(project_id,article_id,reviewer_id) VALUES (%s,%s,%s),(%s,%s,%s)', (project,article,admin,project,article,reviewer))
            db.execute('INSERT INTO private.project_reset_settings VALUES (%s,true)', (p,))
        unrelated = scalar(db,'SELECT private.reset_snapshot(%s)',(other,))
        fingerprint = prepare(db)["fingerprint"]
        with connect() as writer, ThreadPoolExecutor(max_workers=1) as pool:
            with writer.transaction():
                vote(writer,a)
                start=time.monotonic()
                result=pool.submit(attempt,fingerprint,paths[0]).result(timeout=25)
                check(result[0]=='55P03', f'Actual reset RPC times out on active screening transaction ({time.monotonic()-start:.2f}s)')
        result=attempt(fingerprint,paths[0])
        check(result[0]!='ok' and 'Review data changed' in result[1], 'Committed screening invalidates old snapshot')
        check(scalar(db,'SELECT count(*) FROM public.screening_decisions WHERE project_id=%s',(p,))==1,'Committed vote preserved')
        snapshot = prepare(db)
        fingerprint = snapshot["fingerprint"]
        for path in paths:
            upload(path, snapshot)
        # Hold a completed reset uncommitted; competing reset and reviewer must wait.
        with connect() as first, ThreadPoolExecutor(max_workers=2) as pool:
            def late_vote():
                with connect() as c:
                    try:
                        with c.transaction():
                            vote(c,a)
                        return 'ok'
                    except psycopg.Error as e:
                        return str(e)
            with first.transaction():
                finish(first,fingerprint,paths[0])
                second=pool.submit(attempt,fingerprint,paths[1])
                late=pool.submit(late_vote)
                time.sleep(0.5)
                check(not second.done() and not late.done(),'Competing operations wait while reset is uncommitted')
            result=second.result(timeout=25)
            check(result[0]!='ok' and 'Review data changed' in result[1],'Second reset rejects same populated snapshot')
            check(late.result(timeout=25)!='ok','Late screening rejected after article deletion')
        check(scalar(db,'SELECT count(*) FROM public.articles WHERE project_id=%s',(p,))==0,'Target articles cleared')
        check(scalar(db,'SELECT count(*) FROM public.screening_decisions WHERE project_id=%s',(p,))==0,'No orphaned votes')
        check(scalar(db,'SELECT count(*) FROM private.project_reset_audit WHERE project_id=%s',(p,))==1,'Exactly one successful reset audit')
        check(scalar(db,'SELECT private.reset_snapshot(%s)',(other,))==unrelated,'Unrelated project unchanged after successful reset')
    finally:
        cleanup_errors = []
        for path in paths:
            try:
                remove(path)
            except Exception as e:
                cleanup_errors.append(f"Storage cleanup {path}: {e}")
        try:
            with db.transaction():
                db.execute('DELETE FROM private.project_reset_audit WHERE project_id=%s',(p,))
                db.execute('DELETE FROM private.project_reset_settings WHERE project_id=%s',(p,))
                db.execute('DELETE FROM public.projects WHERE id IN (%s,%s)',(p,other))
        except Exception as e:
            cleanup_errors.append(f"Database cleanup: {e}")
        check(baseline(db)==original,'Original local test project unchanged')
        if cleanup_errors:
            raise RuntimeError("; ".join(cleanup_errors))
        check(scalar(db,"SELECT count(*) FROM storage.objects WHERE bucket_id='review-backups' AND name IN (%s,%s)",tuple(paths))==0,"Temporary Storage objects removed")
        print('Fixture cleanup completed.',flush=True)
