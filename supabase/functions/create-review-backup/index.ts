import { createClient } from 'npm:@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const SUPABASE_URL = Deno.env.get('SUPABASE_URL')!;
const SUPABASE_ANON_KEY = Deno.env.get('SUPABASE_ANON_KEY')!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

if (!SUPABASE_SERVICE_ROLE_KEY) {
  throw new Error('SUPABASE_SERVICE_ROLE_KEY is not configured');
}

const admin = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
  auth: { autoRefreshToken: false, persistSession: false },
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  if (req.method !== 'POST') {
    return json({ error: 'Method not allowed' }, 405);
  }

  const authHeader = req.headers.get('Authorization');
  if (!authHeader?.startsWith('Bearer ')) {
    return json({ error: 'Missing authentication' }, 401);
  }

  const accessToken = authHeader.substring('Bearer '.length);

  // Validate the caller's session with the normal authenticated API key.
  const userClient = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, {
    global: { headers: { Authorization: `Bearer ${accessToken}` } },
    auth: { autoRefreshToken: false, persistSession: false },
  });

  const { data: userData, error: userError } = await userClient.auth.getUser();
  const user = userData.user;

  if (userError || !user) {
    return json({ error: 'Invalid or expired session' }, 401);
  }

  let body: { project_id?: string; action?: string; confirmation?: string } = {};
  try {
    body = await req.json();
  } catch {
    return json({ error: 'Request body must be JSON' }, 400);
  }

  const projectId = body.project_id;
  if (!projectId) {
    return json({ error: 'project_id is required' }, 400);
  }

  // Explicitly enforce the project-scoped admin role. This function uses the
  // service role below, so this check must happen before any privileged query.
  const { data: membership, error: membershipError } = await admin
    .from('project_members')
    .select('project_id, user_id, display_name, role')
    .eq('project_id', projectId)
    .eq('user_id', user.id)
    .maybeSingle();

  if (membershipError) {
    return json({ error: membershipError.message }, 500);
  }

  if (!membership || membership.role !== 'admin') {
    return json({ error: 'Project administrator access required', code: 'access_denied' }, 403);
  }

  if (body.action === 'reset') {
    if (body.confirmation !== 'RESET PROJECT') return json({error: 'Confirmation required', code: 'confirmation_required'}, 400);
    const args = {p_project_id: projectId, p_actor: user.id};
    const prepared = await admin.rpc('prepare_project_reset', args);
    if (prepared.error) return json({error: 'Reset unavailable or not authorized', code: 'reset_unavailable'}, 403);
    const snapshot = prepared.data;
    const exportedAt = new Date().toISOString();
    const filename = `pre-reset-${crypto.randomUUID()}.json`;
    const path = `${projectId}/${filename}`;
    const payload = JSON.stringify({backup_version: 7, application: 'Review Workspace', project: snapshot.tables.projects[0], exported_at: exportedAt, exported_by: user.id, tables: snapshot.tables}, null, 2);
    const uploaded = await admin.storage.from('review-backups').upload(path, new Blob([payload], {type: 'application/json'}), {contentType: 'application/json', upsert: false});
    if (uploaded.error) return json({error: 'Backup failed; reset cancelled', code: 'backup_failed'}, 500);
    const result = await admin.rpc('finish_project_reset', {...args, p_fingerprint: snapshot.fingerprint, p_backup_path: path});
    if (result.error) {
      if (result.error.code === 'P0001' && result.error.message === 'Review data changed; retry reset') {
        return json({error: 'Review data changed; reset cancelled', code: 'snapshot_changed'}, 409);
      }
      if (result.error.code === 'P0001' && result.error.message === 'Reset not authorized') {
        return json({error: 'Reset unavailable or not authorized', code: 'reset_unavailable'}, 403);
      }
      if (result.error.code === '55P03') {
        return json({error: 'Review data busy; reset cancelled', code: 'reset_busy'}, 409);
      }
      return json({error: 'Reset outcome unconfirmed. Refresh before retrying.', code: 'reset_unconfirmed'}, 409);
    }
    return json({filename, deleted_counts: result.data});
  }
  if (body.action !== undefined && body.action !== 'backup') return json({error: 'Invalid action'}, 400);

  async function allRows(table: string, keys: string[]) {
    const rows: Record<string, unknown>[] = [];
    while (true) {
      let query = admin.from(table).select('*').eq('project_id', projectId);
      for (const key of keys) query = query.order(key);
      const { data, error } = await query.range(rows.length, rows.length + 499);
      if (error) throw new Error(`${table}: ${error.message}`);
      if (!data?.length) return rows;
      rows.push(...data);
    }
  }

  const project = await admin.from('projects').select('id, title, created_at').eq('id', projectId).single();
  if (project.error) return json({error: project.error.message}, 500);
  let tables;
  try {
    const [members, articles, assignments, decisions, messages, resolutions, characterizations, history, proposals, arbitration, resolutionHistory, deferrals, positions] = await Promise.all([
      allRows('project_members', ['user_id']),
      allRows('articles', ['id']),
      allRows('article_assignments', ['article_id', 'reviewer_id']),
      allRows('screening_decisions', ['id']),
      allRows('conflict_messages', ['id']),
      allRows('conflict_resolutions', ['article_id']),
      allRows('model_characterizations', ['id']),
      allRows('screening_decision_history', ['id']),
      allRows('conflict_proposals', ['article_id', 'reviewer_id']),
      allRows('arbitration_requests', ['article_id']),
      allRows('conflict_resolution_history', ['id']),
      allRows('screening_deferrals', ['article_id','reviewer_id']),
      allRows('screening_positions', ['reviewer_id']),
    ]);
    tables = {projects: [project.data], project_members: members, articles,
      article_assignments: assignments, screening_decisions: decisions,
      conflict_messages: messages, conflict_resolutions: resolutions,
      model_characterizations: characterizations, screening_decision_history: history, conflict_proposals: proposals, arbitration_requests: arbitration, conflict_resolution_history: resolutionHistory, screening_deferrals: deferrals, screening_positions: positions};
  } catch (error) {
    return json({error: String(error)}, 500);
  }

  const exportedAt = new Date().toISOString();
  const backup = {
    backup_version: 7,
    application: 'Review Workspace',
    project: project.data,
    exported_at: exportedAt,
    exported_by: user.id,
    tables,
    excluded_from_this_backup: [
      'Supabase Auth users and credentials',
      'Supabase Storage objects outside review-backups',
      'Supabase platform/system tables',
    ],
  };

  const payload = JSON.stringify(backup, null, 2);
  const filename = `c-elegans-review-backup-${exportedAt.replace(/[:.]/g, '-')}.json`;

    const { data: upload, error: uploadError } = await admin.storage
      .from('review-backups')
      .upload(
        `${projectId}/${filename}`,
        new Blob([payload], { type: 'application/json' }),
        {
          contentType: 'application/json',
          upsert: false,
        },
      );

    if (uploadError) {
      return json({ error: uploadError.message }, 500);
    }

    // Never issue a readable URL from the reviewer application.
    // Privileged operators can retrieve the private object outside it.
    return json({
      filename,
      exported_at: exportedAt,
      project_id: projectId,
      backup_version: 7,
      protected: true,
      size_bytes: new TextEncoder().encode(payload).length,
      article_count: tables.articles.length,
      assignment_count: tables.article_assignments.length,
    });
});
