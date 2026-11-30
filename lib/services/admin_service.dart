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
    try {
      final response = await _client.functions.invoke(
        'create-review-backup',
        body: {
          'project_id': projectId,
          'action': 'reset',
          'confirmation': confirmation,
        },
      );
      if (response.status != 200) {
        throw ResetRequestException.fromResponse(
          response.status,
          response.data,
        );
      }
      return (response.data as Map)['filename'] as String;
    } on FunctionException catch (e) {
      throw ResetRequestException.fromResponse(e.status, e.details);
    }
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

class ResetRequestException implements Exception {
  final String message;
  const ResetRequestException(this.message);

  factory ResetRequestException.fromResponse(int status, Object? details) {
    final code = details is Map ? details['code'] : null;
    final message = switch ((status, code)) {
      (500, 'backup_failed') =>
        'Reset cancelled. The protected backup could not be created. No review data was deleted by this request.',
      (409, 'snapshot_changed') =>
        'Reset cancelled because review data changed. Backup retained. Refresh before retrying.',
      (409, 'reset_busy') =>
        'Reset cancelled because review data is busy. Backup retained. Refresh before retrying.',
      (403, 'reset_unavailable') =>
        'Reset unavailable. Check test mode and administrator permissions.',
      (403, 'access_denied') => 'Project administrator access required.',
      (400, 'confirmation_required') =>
        'The reset confirmation phrase is required.',
      (401, _) =>
        'Authentication required. Sign in again and check project data.',
      _ =>
        'Reset could not be confirmed. Refresh and check project data before retrying.',
    };
    return ResetRequestException(message);
  }
}
