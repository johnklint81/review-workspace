import 'package:supabase_flutter/supabase_flutter.dart';

class ScreeningService {
  final _client = Supabase.instance.client;
  Future<List<Map<String, dynamic>>> load(String projectId) async {
    final result = await _client.rpc(
      'get_my_screening_articles',
      params: {'p_project_id': projectId},
    );
    return (result as List)
        .map((r) => Map<String, dynamic>.from(r as Map))
        .toList();
  }

  Future<void> save(String projectId, String articleId, String vote) async {
    await _client.rpc(
      'save_my_screening_vote',
      params: {
        'p_project_id': projectId,
        'p_article_id': articleId,
        'p_vote': vote,
      },
    );
  }
}
