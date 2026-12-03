
"""Local-only screening deferral concurrency and reset integration tests."""

import getpass
import os
import time
import uuid
import json
from concurrent.futures import ThreadPoolExecutor

import psycopg
import requests


DSN = 'postgresql://postgres:postgres@127.0.0.1:54322/postgres'
URL = 'http://127.0.0.1:54321'


def connect():
    return psycopg.connect(
        DSN,
        autocommit=True,
        connect_timeout=5,
        options='-c statement_timeout=20000',
    )


def scalar(c, q, args=()):
    return c.execute(q, args).fetchone()[0]


def check(ok, label):
    if not ok:
        raise AssertionError(label)
    print('PASS:', label, flush=True)


def main():
    key = (
        os.environ.get('LOCAL_SUPABASE_SERVICE_ROLE_KEY')
        or getpass.getpass('Local legacy service_role JWT: ')
    )

    headers = {
        'apikey': key,
        'Authorization': f'Bearer {key}',
    }

    p, other = uuid.uuid4(), uuid.uuid4()
    a, b, d, e = [uuid.uuid4() for _ in range(4)]

    path = f'{p}/deferral-test-{uuid.uuid4()}.json'
    storage = URL + '/storage/v1/object/review-backups'
    uploaded = False

    with connect() as db:
        admin = scalar(
            db,
            "SELECT id FROM auth.users WHERE email='admin@example.com'",
        )

        reviewer = scalar(
            db,
            "SELECT id FROM auth.users WHERE email='reviewer@example.com'",
        )

        if not admin or not reviewer:
            raise RuntimeError('Local test accounts required')

        def baseline():
            return scalar(
                db,
                '''
                SELECT jsonb_object_agg(
                    id::text,
                    private.reset_snapshot(id)
                )
                FROM public.projects
                WHERE id NOT IN (%s,%s)
                ''',
                (p, other),
            )

        original = baseline()

        def operation(c, project, article, action):
            c.execute('SET LOCAL ROLE authenticated')

            c.execute(
                "SELECT set_config('request.jwt.claim.sub',%s,true)",
                (str(reviewer),),
            )

            if action == 'vote':
                c.execute(
                    "SELECT public.save_my_screening_vote(%s,%s,'include')",
                    (project, article),
                )
            else:
                c.execute(
                    'SELECT public.set_my_screening_position(%s,%s,%s)',
                    (project, article, action == 'skip'),
                )

        def run(project, article, action):
            with connect() as c:
                try:
                    with c.transaction():
                        operation(c, project, article, action)

                    return ('ok', '')

                except psycopg.Error as exc:
                    return (exc.sqlstate, str(exc))

        def race(article, first, second):
            with connect() as c, ThreadPoolExecutor(max_workers=1) as pool:
                with c.transaction():
                    operation(c, p, article, first)

                    future = pool.submit(
                        run,
                        p,
                        article,
                        second,
                    )

                    time.sleep(0.5)

                    check(
                        not future.done(),
                        f'{second} waits for uncommitted {first}',
                    )

                return future.result(timeout=25)

        def count(table, article):
            assert table in (
                'screening_deferrals',
                'screening_decisions',
                'screening_positions',
            )

            return scalar(
                db,
                f'''
                SELECT count(*)
                FROM public.{table}
                WHERE article_id=%s
                AND reviewer_id=%s
                ''',
                (article, reviewer),
            )

        def prepare():
            with db.transaction():
                db.execute('SET LOCAL ROLE service_role')

                return scalar(
                    db,
                    'SELECT public.prepare_project_reset(%s,%s)',
                    (p, admin),
                )

        def finish(snapshot):
            with db.transaction():
                db.execute('SET LOCAL ROLE service_role')

                return scalar(
                    db,
                    'SELECT public.finish_project_reset(%s,%s,%s,%s)',
                    (p, admin, snapshot['fingerprint'], path),
                )

        print('Temporary project IDs:', p, other, flush=True)

        try:
            # Create isolated temporary fixtures.
            with db.transaction():
                for project in (p, other):
                    db.execute(
                        '''
                        INSERT INTO public.projects(id,title)
                        VALUES (%s,%s)
                        ''',
                        (project, 'Deferral concurrency fixture'),
                    )

                    db.execute(
                        '''
                        INSERT INTO public.project_members(
                            project_id,
                            user_id,
                            display_name,
                            role
                        )
                        VALUES
                            (%s,%s,'Admin','admin'),
                            (%s,%s,'Reviewer','reviewer')
                        ''',
                        (project, admin, project, reviewer),
                    )

                for project, article in (
                    (p, a),
                    (p, b),
                    (p, d),
                    (other, e),
                ):
                    db.execute(
                        '''
                        INSERT INTO public.articles(
                            id,
                            project_id,
                            source,
                            title
                        )
                        VALUES (%s,%s,'manual','Deferral fixture')
                        ''',
                        (article, project),
                    )

                    db.execute(
                        '''
                        INSERT INTO public.article_assignments(
                            project_id,
                            article_id,
                            reviewer_id
                        )
                        VALUES (%s,%s,%s),(%s,%s,%s)
                        ''',
                        (
                            project, article, admin,
                            project, article, reviewer,
                        ),
                    )

                db.execute(
                    '''
                    INSERT INTO private.project_reset_settings
                    VALUES (%s,true)
                    ''',
                    (p,),
                )

            # Test 1: skip first, vote second.
            check(
                race(a, 'skip', 'vote')[0] == 'ok',
                'Vote succeeds after skip',
            )

            check(
                count('screening_decisions', a) == 1
                and count('screening_deferrals', a) == 0,
                'Vote removes concurrent deferral',
            )

            # Test 2: vote first, skip second.
            result = race(b, 'vote', 'skip')

            check(
                result[0] == 'P0001'
                and 'Already screened' in result[1],
                'Skip rejected after concurrent vote',
            )

            check(
                count('screening_decisions', b) == 1
                and count('screening_deferrals', b) == 0,
                'No deferral survives vote-first race',
            )

            # Test 3: concurrent skipping.
            check(
                race(d, 'skip', 'skip')[0] == 'ok',
                'Both skip requests succeed',
            )

            check(
                count('screening_deferrals', d) == 1
                and count('screening_decisions', d) == 0,
                'Concurrent skips produce one deferral and no vote',
            )

            # Test 4: populate screening positions.
            check(
                run(p, d, 'position')[0] == 'ok',
                'Target position saved',
            )

            check(
                run(other, e, 'skip')[0] == 'ok'
                and run(other, e, 'position')[0] == 'ok',
                'Unrelated queues populated',
            )

            unrelated = scalar(
                db,
                'SELECT private.reset_snapshot(%s)',
                (other,),
            )

            # Test 5: invalidate a stale reset snapshot.
            stale = prepare()

            check(
                run(p, d, 'skip')[0] == 'ok',
                'Deferral timestamp updated',
            )

            try:
                finish(stale)

            except psycopg.Error as exc:
                check(
                    exc.sqlstate == 'P0001'
                    and 'Review data changed' in str(exc),
                    'Deferral change invalidates reset snapshot',
                )

            else:
                raise AssertionError(
                    'Stale reset unexpectedly succeeded'
                )

            # Test 6: prepare a fresh protected backup.
            snapshot = prepare()

            check(
                len(snapshot['tables']['screening_deferrals']) == 1
                and len(snapshot['tables']['screening_positions']) == 1,
                'Fresh snapshot contains populated queues',
            )

            payload = {
                'backup_version': 7,
                'application': 'Review Workspace',
                'project': snapshot['tables']['projects'][0],
                'tables': snapshot['tables'],
            }

            response = requests.post(
                f'{storage}/{path}',
                headers={
                    **headers,
                    'Content-Type': 'application/json',
                    'x-upsert': 'false',
                },
                data=json.dumps(payload),
                timeout=30,
            )

            response.raise_for_status()
            uploaded = True

            # Test 7: reset a project with populated queues.
            counts = finish(snapshot)

            check(
                counts['screening_deferrals'] == 1
                and counts['screening_positions'] == 1,
                'Reset audit counts include both queues',
            )

            check(
                count('screening_deferrals', d) == 0
                and count('screening_positions', d) == 0,
                'Successful reset clears both queues',
            )

            check(
                scalar(
                    db,
                    '''
                    SELECT count(*)
                    FROM public.articles
                    WHERE project_id=%s
                    ''',
                    (p,),
                ) == 0,
                'Target articles cleared',
            )

            check(
                scalar(
                    db,
                    'SELECT private.reset_snapshot(%s)',
                    (other,),
                ) == unrelated,
                'Unrelated project and queues unchanged',
            )

        finally:
            # Remove the temporary backup through the Storage API.
            try:
                if uploaded:
                    requests.delete(
                        storage,
                        headers=headers,
                        json={'prefixes': [path]},
                        timeout=30,
                    ).raise_for_status()

            finally:
                # Delete dependent records before their parent projects.
                with db.transaction():
                    db.execute(
                        '''
                        DELETE FROM public.screening_positions
                        WHERE project_id IN (%s,%s)
                        ''',
                        (p, other),
                    )

                    db.execute(
                        '''
                        DELETE FROM public.screening_deferrals
                        WHERE project_id IN (%s,%s)
                        ''',
                        (p, other),
                    )

                    db.execute(
                        '''
                        DELETE FROM private.project_reset_audit
                        WHERE project_id=%s
                        ''',
                        (p,),
                    )

                    db.execute(
                        '''
                        DELETE FROM private.project_reset_settings
                        WHERE project_id=%s
                        ''',
                        (p,),
                    )

                    db.execute(
                        '''
                        DELETE FROM public.projects
                        WHERE id IN (%s,%s)
                        ''',
                        (p, other),
                    )

            # Verify cleanup and preservation of original projects.
            check(
                baseline() == original,
                'All original local projects unchanged',
            )

            check(
                scalar(
                    db,
                    '''
                    SELECT count(*)
                    FROM public.projects
                    WHERE id IN (%s,%s)
                    ''',
                    (p, other),
                ) == 0,
                'Temporary projects removed',
            )

            check(
                scalar(
                    db,
                    '''
                    SELECT count(*)
                    FROM storage.objects
                    WHERE bucket_id='review-backups'
                    AND name=%s
                    ''',
                    (path,),
                ) == 0,
                'Temporary Storage object absent',
            )

            print('Fixture cleanup completed.', flush=True)


if __name__ == '__main__':
    main()
