import 'package:supabase_flutter/supabase_flutter.dart';

class ConflictReviewerDecision {
  final String reviewerId;
  final String displayName;
  final String vote;

  const ConflictReviewerDecision({
    required this.reviewerId,
    required this.displayName,
    required this.vote,
  });
}

class ConflictItem {
  final String articleId;
  final String title;
  final String? doi;
  final List<ConflictReviewerDecision> decisions;
  final String? resolutionMethod;
  final int discussionMessageCount;
  final bool hasParticipated;
  final String? lastMessageAuthorId;
  final String? arbitratorId;

  bool isParticipant(String? userId) =>
      userId != null && decisions.any((d) => d.reviewerId == userId);

  bool isInvolved(String? userId) =>
      userId != null && (isParticipant(userId) || arbitratorId == userId);

  String activityStatus(String? userId) {
    if (isResolved) return 'Resolved by $resolutionMethod';
    if (userId == null) return 'Discussion status unavailable';
    if (arbitratorId == userId) return 'Arbitration assigned to you';
    if (!isParticipant(userId)) return 'Not assigned to you';
    if (arbitratorId != null) return 'Awaiting arbitration';
    if (lastMessageAuthorId == null) return 'No discussion started';
    return lastMessageAuthorId == userId
        ? 'Awaiting response'
        : 'Response needed';
  }

  const ConflictItem({
    required this.articleId,
    required this.title,
    required this.doi,
    required this.decisions,
    required this.resolutionMethod,
    required this.discussionMessageCount,
    this.hasParticipated = false,
    this.lastMessageAuthorId,
    this.arbitratorId,
  });

  bool get isResolved => resolutionMethod != null;

  bool get resolvedByDiscussion => resolutionMethod == 'discussion';

  bool get resolvedByArbitration => resolutionMethod == 'arbitration';
}

class ConflictStatistics {
  final List<ConflictItem> conflicts;

  const ConflictStatistics({required this.conflicts});

  int get totalConflicts => conflicts.length;

  int get unresolved =>
      conflicts.where((conflict) => !conflict.isResolved).length;

  int get resolvedByDiscussion =>
      conflicts.where((conflict) => conflict.resolvedByDiscussion).length;

  int get resolvedByArbitration =>
      conflicts.where((conflict) => conflict.resolvedByArbitration).length;

  int get resolved => conflicts.where((conflict) => conflict.isResolved).length;
}

class ConflictService {
  final SupabaseClient _client = Supabase.instance.client;

  Future<List<Map<String, dynamic>>> _all(
    String table,
    String columns,
    String projectId,
    List<String> keys, {
    String? articleId,
  }) async {
    final rows = <Map<String, dynamic>>[];
    while (true) {
      var filter = _client
          .from(table)
          .select(columns)
          .eq('project_id', projectId);
      if (articleId != null) {
        filter = filter.eq('article_id', articleId);
      }
      var query = filter.order(keys.first);
      for (final key in keys.skip(1)) {
        query = query.order(key);
      }
      final page = await query.range(rows.length, rows.length + 499);
      if (page.isEmpty) return rows;
      rows.addAll(page);
    }
  }

  String? get userId => _client.auth.currentUser?.id;

  Future<Map<String, dynamic>> article(
    String projectId,
    String articleId,
  ) async => await _client
      .from('articles')
      .select(
        'title, abstract, authors, journal, publication_year, doi, pmid, volume, issue',
      )
      .eq('project_id', projectId)
      .eq('id', articleId)
      .single();

  Future<List<Map<String, dynamic>>> messages(
    String projectId,
    String articleId,
  ) => _all('conflict_messages', 'id, author_id, body, created_at', projectId, [
    'created_at',
    'id',
  ], articleId: articleId);

  Future<void> post(String projectId, String articleId, String body) async {
    await _client.rpc(
      'post_conflict_message',
      params: {
        'p_project_id': projectId,
        'p_article_id': articleId,
        'p_body': body,
      },
    );
  }

  Future<List<Map<String, dynamic>>> requests(String projectId) =>
      _all('arbitration_requests', '*', projectId, ['article_id']);

  Future<List<Map<String, dynamic>>> proposals(
    String projectId,
    String articleId,
  ) => _all('conflict_proposals', '*', projectId, [
    'reviewer_id',
  ], articleId: articleId);

  Future<List<Map<String, dynamic>>> resolutions(
    String projectId,
    String articleId,
  ) => _all('conflict_resolutions', '*', projectId, [
    'article_id',
  ], articleId: articleId);

  Future<void> act(
    String projectId,
    String articleId,
    String action, {
    String? vote,
    String? rationale,
  }) async {
    await _client.rpc(
      'act_on_conflict',
      params: {
        'p_project_id': projectId,
        'p_article_id': articleId,
        'p_action': action,
        'p_vote': vote,
        'p_rationale': rationale,
      },
    );
  }

  Future<ConflictStatistics> getStatistics(String projectId) async {
    final viewerId = userId;
    final results = await Future.wait([
      _all('articles', 'id, title, doi', projectId, ['id']),
      _all('article_assignments', 'article_id, reviewer_id', projectId, [
        'article_id',
        'reviewer_id',
      ]),
      _all('screening_decisions', 'article_id, reviewer_id, vote', projectId, [
        'article_id',
        'reviewer_id',
      ]),
      _all('project_members', 'user_id, display_name', projectId, ['user_id']),
      _all(
        'conflict_messages',
        'article_id, author_id, created_at, id',
        projectId,
        ['created_at', 'id'],
      ),
      _all('conflict_resolutions', 'article_id, method', projectId, [
        'article_id',
      ]),
      requests(projectId),
    ]);
    if (userId != viewerId) throw StateError('Session changed; refresh.');

    final articles = List<Map<String, dynamic>>.from(results[0] as List);
    final assignments = List<Map<String, dynamic>>.from(results[1] as List);
    final decisions = List<Map<String, dynamic>>.from(results[2] as List);
    final members = List<Map<String, dynamic>>.from(results[3] as List);
    final messages = List<Map<String, dynamic>>.from(results[4] as List);
    final resolutions = List<Map<String, dynamic>>.from(results[5] as List);

    final memberNames = <String, String>{
      for (final member in members)
        member['user_id'].toString(): member['display_name'].toString(),
    };

    final articleById = <String, Map<String, dynamic>>{
      for (final article in articles) article['id'].toString(): article,
    };

    final assignedReviewers = <String, Set<String>>{};

    for (final assignment in assignments) {
      final articleId = assignment['article_id'].toString();
      final reviewerId = assignment['reviewer_id'].toString();

      assignedReviewers
          .putIfAbsent(articleId, () => <String>{})
          .add(reviewerId);
    }

    final decisionsByArticle = <String, Map<String, String>>{};

    for (final decision in decisions) {
      final articleId = decision['article_id'].toString();
      final reviewerId = decision['reviewer_id'].toString();

      final reviewers = assignedReviewers[articleId];

      if (reviewers == null || !reviewers.contains(reviewerId)) {
        continue;
      }

      decisionsByArticle.putIfAbsent(
        articleId,
        () => <String, String>{},
      )[reviewerId] = decision['vote']
          .toString();
    }

    final messageCounts = <String, int>{};
    final lastAuthors = <String, String>{};
    final participated = <String>{};
    final arbitrators = <String, String>{
      for (final request in results[6])
        request['article_id'].toString(): request['arbitrator_id'].toString(),
    };

    for (final message in messages) {
      final articleId = message['article_id'].toString();
      messageCounts[articleId] = (messageCounts[articleId] ?? 0) + 1;
      lastAuthors[articleId] = message['author_id'].toString();
      if (message['author_id'] == viewerId) participated.add(articleId);
    }

    final resolutionByArticle = <String, String>{};

    for (final resolution in resolutions) {
      final articleId = resolution['article_id'].toString();
      resolutionByArticle[articleId] = resolution['method'].toString();
    }

    final conflicts = <ConflictItem>[];

    for (final entry in decisionsByArticle.entries) {
      final articleId = entry.key;
      final articleVotes = entry.value;
      final assigned = assignedReviewers[articleId] ?? <String>{};

      // A conflict requires exactly two assigned reviewers and two
      // completed decisions by those assigned reviewers.
      if (assigned.length != 2 || articleVotes.length != 2) {
        continue;
      }

      final votes = articleVotes.values.toSet();

      if (votes.length <= 1 && !resolutionByArticle.containsKey(articleId)) {
        continue;
      }

      final article = articleById[articleId];

      if (article == null) {
        continue;
      }

      final reviewerDecisions =
          articleVotes.entries
              .map(
                (entry) => ConflictReviewerDecision(
                  reviewerId: entry.key,
                  displayName: memberNames[entry.key] ?? 'Unknown reviewer',
                  vote: entry.value,
                ),
              )
              .toList()
            ..sort((a, b) => a.displayName.compareTo(b.displayName));

      conflicts.add(
        ConflictItem(
          articleId: articleId,
          title: article['title']?.toString() ?? 'Untitled article',
          doi: article['doi']?.toString(),
          decisions: reviewerDecisions,
          resolutionMethod: resolutionByArticle[articleId],
          discussionMessageCount: messageCounts[articleId] ?? 0,
          hasParticipated: participated.contains(articleId),
          lastMessageAuthorId: lastAuthors[articleId],
          arbitratorId: arbitrators[articleId],
        ),
      );
    }

    conflicts.sort((a, b) {
      if (a.isResolved != b.isResolved) {
        return a.isResolved ? 1 : -1;
      }

      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

    return ConflictStatistics(conflicts: conflicts);
  }
}
