import 'package:supabase_flutter/supabase_flutter.dart';

class ArticleReviewerDecision {
  final String reviewerId;
  final String reviewerName;
  final String vote;

  const ArticleReviewerDecision({
    required this.reviewerId,
    required this.reviewerName,
    required this.vote,
  });
}

class ReviewArticle {
  final String id;
  final String title;
  final String? doi;
  final String? abstractText, pmid, journal, volume, issue, sourceDatabases;
  final String? authors;
  final int? publicationYear;
  final String? source;
  final List<ArticleReviewerDecision> decisions;
  final List<ArticleReviewerAssignment> assignments;
  final bool hasConflict;
  final bool isComplete;

  const ReviewArticle({
    required this.id,
    required this.title,
    required this.doi,
    this.abstractText,
    this.pmid,
    this.journal,
    this.volume,
    this.issue,
    this.sourceDatabases,
    required this.authors,
    required this.publicationYear,
    required this.source,
    required this.decisions,
    required this.assignments,
    required this.hasConflict,
    required this.isComplete,
  });

  int get completedDecisions => decisions.length;

  int get requiredDecisions => assignments.length;
}

class ArticleReviewerAssignment {
  final String reviewerId;
  final String reviewerName;

  const ArticleReviewerAssignment({
    required this.reviewerId,
    required this.reviewerName,
  });
}

class ArticleService {
  final SupabaseClient _client = Supabase.instance.client;

  Future<List<Map<String, dynamic>>> _all(
    String table,
    String columns,
    String projectId,
    List<String> keys,
  ) async {
    final rows = <Map<String, dynamic>>[];
    while (true) {
      var query = _client
          .from(table)
          .select(columns)
          .eq('project_id', projectId)
          .order(keys.first);
      for (final key in keys.skip(1)) {
        query = query.order(key);
      }
      final page = await query.range(rows.length, rows.length + 499);
      if (page.isEmpty) return rows;
      rows.addAll(page);
    }
  }

  Future<List<ReviewArticle>> getArticles(String projectId) async {
    final results = await Future.wait([
      _all(
        'articles',
        'id, title, doi, authors, publication_year, source, abstract, pmid, journal, volume, issue, source_databases',
        projectId,
        ['id'],
      ),
      _all('article_assignments', 'article_id, reviewer_id', projectId, [
        'article_id',
        'reviewer_id',
      ]),
      _all('screening_decisions', 'article_id, reviewer_id, vote', projectId, [
        'article_id',
        'reviewer_id',
      ]),
      _all('project_members', 'user_id, display_name', projectId, ['user_id']),
    ]);

    final articleRows = List<Map<String, dynamic>>.from(results[0] as List);
    final assignmentRows = List<Map<String, dynamic>>.from(results[1] as List);
    final decisionRows = List<Map<String, dynamic>>.from(results[2] as List);
    final memberRows = List<Map<String, dynamic>>.from(results[3] as List);

    final memberNames = <String, String>{
      for (final member in memberRows)
        member['user_id'].toString(): member['display_name'].toString(),
    };

    final assignmentsByArticle = <String, List<ArticleReviewerAssignment>>{};

    for (final row in assignmentRows) {
      final articleId = row['article_id'].toString();
      final reviewerId = row['reviewer_id'].toString();

      assignmentsByArticle
          .putIfAbsent(articleId, () => <ArticleReviewerAssignment>[])
          .add(
            ArticleReviewerAssignment(
              reviewerId: reviewerId,
              reviewerName: memberNames[reviewerId] ?? 'Unknown reviewer',
            ),
          );
    }

    final decisionsByArticle = <String, Map<String, String>>{};

    for (final row in decisionRows) {
      final articleId = row['article_id'].toString();
      final reviewerId = row['reviewer_id'].toString();

      final assigned =
          assignmentsByArticle[articleId]?.any(
            (a) => a.reviewerId == reviewerId,
          ) ??
          false;

      if (!assigned) {
        continue;
      }

      decisionsByArticle.putIfAbsent(
        articleId,
        () => <String, String>{},
      )[reviewerId] = row['vote']
          .toString();
    }

    final articles = <ReviewArticle>[];

    for (final row in articleRows) {
      final articleId = row['id'].toString();

      final assignments =
          assignmentsByArticle[articleId] ?? <ArticleReviewerAssignment>[];

      final decisionMap = decisionsByArticle[articleId] ?? <String, String>{};

      final decisions =
          decisionMap.entries
              .map(
                (entry) => ArticleReviewerDecision(
                  reviewerId: entry.key,
                  reviewerName: memberNames[entry.key] ?? 'Unknown reviewer',
                  vote: entry.value,
                ),
              )
              .toList()
            ..sort((a, b) => a.reviewerName.compareTo(b.reviewerName));

      final hasConflict =
          decisions.length >= 2 &&
          decisions.map((d) => d.vote).toSet().length > 1;

      final isComplete =
          assignments.isNotEmpty && decisions.length == assignments.length;

      articles.add(
        ReviewArticle(
          id: articleId,
          title: row['title']?.toString() ?? 'Untitled article',
          doi: row['doi']?.toString(),
          abstractText: row['abstract']?.toString(),
          pmid: row['pmid']?.toString(),
          journal: row['journal']?.toString(),
          volume: row['volume']?.toString(),
          issue: row['issue']?.toString(),
          sourceDatabases: row['source_databases']?.toString(),
          authors: row['authors']?.toString(),
          publicationYear: (row['publication_year'] as num?)?.toInt(),
          source: row['source']?.toString(),
          decisions: decisions,
          assignments: assignments,
          hasConflict: hasConflict,
          isComplete: isComplete,
        ),
      );
    }

    articles.sort((a, b) => a.title.compareTo(b.title));
    return articles;
  }
}
