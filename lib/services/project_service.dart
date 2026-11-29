import 'package:supabase_flutter/supabase_flutter.dart';

class ProjectService {
  final SupabaseClient _client = Supabase.instance.client;

  Future<List<Map<String, dynamic>>> getProjects() async {
    final response = await _client
        .from('projects')
        .select('id, title')
        .order('title');

    return List<Map<String, dynamic>>.from(response);
  }

  Future<List<Map<String, dynamic>>> getProjectMembers(String projectId) async {
    final response = await _client
        .from('project_members')
        .select('user_id, display_name')
        .eq('project_id', projectId)
        .order('display_name');

    return List<Map<String, dynamic>>.from(response);
  }

  Future<Map<String, dynamic>?> getImportProject() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return null;
    final projects = await getProjects();
    if (projects.length != 1) return null;
    final project = projects.single;
    final membership = await _client
        .from('project_members')
        .select('role')
        .eq('project_id', project['id'])
        .eq('user_id', userId)
        .maybeSingle();
    if (_client.auth.currentUser?.id != userId) return null;
    return membership?['role'] == 'admin' ? project : null;
  }
}
