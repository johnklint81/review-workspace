"""Local-only version 6 review backup restoration rehearsal; always rolls back."""
import argparse
import json
import uuid
from pathlib import Path
import psycopg
from psycopg import sql
from psycopg.types.json import Jsonb

DSN = 'postgresql://postgres:postgres@127.0.0.1:54322/postgres'
TABLES = ('projects','project_members','articles','article_assignments',
          'screening_decisions','screening_decision_history','conflict_messages',
          'conflict_resolutions','conflict_proposals','arbitration_requests',
          'conflict_resolution_history','model_characterizations')

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('backup', type=Path)
    args = parser.parse_args()
    backup = json.loads(args.backup.read_text(encoding='utf-8'))
    if backup.get('backup_version') != 6 or backup.get('application') != 'Review Workspace':
        raise ValueError('Expected Review Workspace backup version 6')
    tables = backup['tables']
    if set(tables) != set(TABLES) or any(not isinstance(v,list) for v in tables.values()):
        raise ValueError('Unexpected or missing tables')
    if len(tables['projects']) != 1:
        raise ValueError('Expected exactly one project')
    source = tables['projects'][0]['id']
    uuid.UUID(source)
    if backup['project'] != tables['projects'][0]:
        raise ValueError('Project metadata mismatch')
    target = str(uuid.uuid4())
    ids = {source: target}
    for table in TABLES[1:]:
        for row in tables[table]:
            if row['project_id'] != source:
                raise ValueError('Cross-project record')
            if 'id' in row:
                old = row['id']; uuid.UUID(old)
                if old in ids: raise ValueError('Duplicate row identifier')
                ids[old] = str(uuid.uuid4())
    # Archived JSON can contain historical IDs not present in the live tables.
    # Refuse rather than silently alter historical references in this rehearsal.
    if tables['conflict_resolution_history']:
        raise ValueError('Nonempty resolution history requires a dedicated archive-ID mapping review')
    def remap(row):
        return {k: ids.get(v,v) if k in ('id','project_id','article_id') and isinstance(v,str) else v for k,v in row.items()}
    rows = {t:[remap(r) for r in tables[t]] for t in TABLES}
    rows['projects'][0]['title'] += ' [RESTORE REHEARSAL]'
    with psycopg.connect(DSN, autocommit=False, connect_timeout=5) as db:
        try:
            db.execute("SET LOCAL lock_timeout = '5s'")
            db.execute("SET LOCAL statement_timeout = '60s'")
            # Keep all original projects stable during comparison.
            db.execute(sql.SQL('LOCK TABLE {} IN SHARE ROW EXCLUSIVE MODE').format(sql.SQL(', ').join(sql.Identifier('public',t) for t in TABLES)))
            original = db.execute('SELECT private.reset_snapshot(%s)',(source,)).fetchone()[0]
            for member in rows['project_members']:
                if not db.execute('SELECT EXISTS(SELECT 1 FROM auth.users WHERE id=%s)',(member['user_id'],)).fetchone()[0]:
                    raise ValueError('Missing authentication account: '+member['user_id'])
            if db.execute('SELECT EXISTS(SELECT 1 FROM public.projects WHERE id=%s)',(target,)).fetchone()[0]:
                raise ValueError('Target already exists')
            print('Temporary restore project:',target,flush=True)
            # The live insertion trigger requires disagreement at insertion time.
            # Historical discussion resolutions can legitimately have matching votes.
            # Disable only this trigger, transactionally, while holding table locks.
            db.execute('ALTER TABLE public.conflict_resolutions DISABLE TRIGGER check_conflict_resolution')
            for table in TABLES:
                relation = sql.Identifier('public',table)
                columns = {r[0] for r in db.execute("SELECT column_name FROM information_schema.columns WHERE table_schema='public' AND table_name=%s",(table,))}
                for row in rows[table]:
                    if set(row) != columns:
                        raise ValueError(f'{table}: backup columns differ from live schema')
                db.execute(sql.SQL('INSERT INTO {} SELECT * FROM jsonb_populate_recordset(NULL::{}, %s)').format(relation,relation),(Jsonb(rows[table]),))
                where = sql.SQL('id') if table=='projects' else sql.SQL('project_id')
                # Compare typed rows, including timestamps and nulls, in both directions.
                q=sql.SQL('WITH expected AS (SELECT * FROM jsonb_populate_recordset(NULL::{rel}, %s)), actual AS (SELECT * FROM {rel} WHERE {key}=%s) SELECT count(*) FROM ((SELECT * FROM expected EXCEPT ALL SELECT * FROM actual) UNION ALL (SELECT * FROM actual EXCEPT ALL SELECT * FROM expected)) AS differences').format(rel=relation,key=where)
                if db.execute(q,(Jsonb(rows[table]),target)).fetchone()[0]:
                    raise AssertionError(f'{table}: restored rows differ')
                print(f'PASS: {table}: {len(rows[table])} rows match',flush=True)
            db.execute('ALTER TABLE public.conflict_resolutions ENABLE TRIGGER check_conflict_resolution')
            db.execute('SET CONSTRAINTS ALL IMMEDIATE')
            if db.execute('SELECT private.reset_snapshot(%s)',(source,)).fetchone()[0] != original:
                raise AssertionError('Original project changed')
            print('PASS: Original project unchanged',flush=True)
        finally:
            db.rollback()
            print('ROLLBACK: rehearsal changes discarded',flush=True)
        if db.execute('SELECT EXISTS(SELECT 1 FROM public.projects WHERE id=%s)',(target,)).fetchone()[0]:
            raise AssertionError('Temporary project remains')
        print('PASS: Temporary project absent after rollback')

if __name__ == '__main__':
    main()
