"""Local-only versions 6 and 7 review backup restoration rehearsal; always rolls back."""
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
          'conflict_resolution_history','model_characterizations','screening_deferrals','screening_positions')

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('backup', type=Path)
    args = parser.parse_args()
    backup = json.loads(args.backup.read_text(encoding='utf-8'))
    if backup.get('backup_version') not in (6,7) or backup.get('application') != 'Review Workspace':
        raise ValueError('Expected Review Workspace backup version 6 or 7')
    tables = backup['tables']
    if backup['backup_version'] == 6:
        if 'screening_deferrals' in tables or 'screening_positions' in tables:
            raise ValueError('Unexpected queue tables in version 6 backup')
        tables = {**tables, 'screening_deferrals': [], 'screening_positions': []}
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
    # Snapshots are full rows from the three conflict tables, not arbitrary JSON.
    archive_fields = {
        'resolution_snapshot': {'id','project_id','article_id','method','final_vote','decided_by','rationale','decided_at'},
        'arbitration_snapshot': {'project_id','article_id','arbitrator_id','requested_by','requested_at'},
        'proposal_snapshot': {'project_id','article_id','reviewer_id','vote','proposed_at'},
    }
    article_ids = {r['id'] for r in tables['articles']}
    member_ids = {r['user_id'] for r in tables['project_members']}
    archived_ids = {}
    def archive(row, field, parent):
        if not isinstance(row, dict) or set(row) != archive_fields[field]:
            raise ValueError(f'Unexpected archive structure: {field}')
        if row['project_id'] != source or row['article_id'] != parent['article_id'] or row['article_id'] not in article_ids:
            raise ValueError('Archive project/article mismatch')
        for key in ('decided_by','arbitrator_id','requested_by','reviewer_id'):
            if key in row and row[key] is not None and row[key] not in member_ids:
                raise ValueError('Unknown archived reviewer')
        result = dict(row)
        result['project_id'] = target
        result['article_id'] = ids[row['article_id']]
        if 'id' in row:
            old = row['id']
            uuid.UUID(old)
            if old in ids:
                raise ValueError('Archived resolution ID collides with live row')
            result['id'] = archived_ids.setdefault(old, str(uuid.uuid4()))
        return result
    def remap(row):
        return {k: ids.get(v,v) if k in ('id','project_id','article_id') and isinstance(v,str) else v for k,v in row.items()}
    rows = {t:[remap(r) for r in tables[t]] for t in TABLES}
    for old, new in zip(tables['conflict_resolution_history'], rows['conflict_resolution_history']):
        for field in ('resolution_snapshot','arbitration_snapshot'):
            if old[field] is not None:
                new[field] = archive(old[field], field, old)
        if not isinstance(old['proposal_snapshot'], list):
            raise ValueError('Expected proposal snapshot array')
        new['proposal_snapshot'] = [archive(r, 'proposal_snapshot', old) for r in old['proposal_snapshot']]
    print(f"Validated {len(rows['conflict_resolution_history'])} archived history rows", flush=True)
    rows['projects'][0]['title'] += ' [RESTORE REHEARSAL]'
    with psycopg.connect(DSN, autocommit=False, connect_timeout=5) as db:
        try:
            db.execute("SET LOCAL lock_timeout = '5s'")
            db.execute("SET LOCAL statement_timeout = '60s'")
            # Keep all original projects stable during comparison.
            db.execute(sql.SQL('LOCK TABLE {} IN SHARE ROW EXCLUSIVE MODE').format(sql.SQL(', ').join(sql.Identifier('public',t) for t in TABLES)))
            original = db.execute('SELECT jsonb_object_agg(id::text, private.reset_snapshot(id)) FROM public.projects WHERE id <> %s',(target,)).fetchone()[0]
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
            if db.execute('SELECT jsonb_object_agg(id::text, private.reset_snapshot(id)) FROM public.projects WHERE id <> %s',(target,)).fetchone()[0] != original:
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
