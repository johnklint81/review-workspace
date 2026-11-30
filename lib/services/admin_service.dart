import 'package:supabase_flutter/supabase_flutter.dart';

class AdminService {
  final SupabaseClient _client = Supabase.instance.client;

  Future<String?> getMyProjectRole(String projectId) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return null;

    final row = await _client
        .from('project_members')
        .select('role')
        .eq('project_id', projectId)
        .eq('user_id', userId)
        .maybeSingle();

    return row?['role'] as String?;
  }

  Future<bool> resetEnabled(String projectId) async {
    return await _client.rpc(
          'project_reset_enabled',
          params: {'p_project_id': projectId},
        ) ==
        true;
  }

  Future<String> resetProject(String projectId, String confirmation) async {
    final response = await _client.functions.invoke(
      'create-review-backup',
      body: {
        'project_id': projectId,
        'action': 'reset',
        'confirmation': confirmation,
      },
    );
    if (response.status != 200) throw BackupRequestException(response.status);
    return (response.data as Map)['filename'] as String;
  }

  Future<BackupDownload> createReviewBackup(String projectId) async {
    try {
      final response = await _client.functions.invoke(
        'create-review-backup',
        body: {'project_id': projectId},
      );

      if (response.status < 200 || response.status >= 300) {
        throw BackupRequestException(response.status);
      }

      final data = Map<String, dynamic>.from(response.data as Map);
      return BackupDownload(
        filename: data['filename'] as String,
        articleCount: (data['article_count'] as num).toInt(),
        assignmentCount: (data['assignment_count'] as num).toInt(),
        sizeBytes: (data['size_bytes'] as num).toInt(),
      );
    } on FunctionException catch (e) {
      throw BackupRequestException(e.status);
    }
  }
}

class BackupDownload {
  final String filename;
  final int articleCount, assignmentCount, sizeBytes;

  const BackupDownload({
    required this.filename,
    required this.articleCount,
    required this.assignmentCount,
    required this.sizeBytes,
  });
}

class BackupRequestException implements Exception {
  final int status;

  const BackupRequestException(this.status);
}
