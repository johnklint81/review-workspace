import 'package:supabase_flutter/supabase_flutter.dart';

class AssignmentService {
  Future<Map<String, dynamic>> plan(
    String projectId,
    List<String> reviewers,
    String seed, {
    String? token,
  }) async {
    final result = await Supabase.instance.client.rpc(
      'plan_reviewer_assignments',
      params: {
        'p_project_id': projectId,
        'p_reviewers': reviewers,
        'p_seed': seed,
        'p_confirm_token': token,
      },
    );
    return Map<String, dynamic>.from(result as Map);
  }
}
