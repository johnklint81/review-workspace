import 'package:material_ui/material_ui.dart';
import '../widgets/doi_link.dart';
import '../services/conflict_service.dart';

class ConflictDiscussionPage extends StatefulWidget {
  final String projectId;
  final ConflictItem conflict;
  const ConflictDiscussionPage({
    super.key,
    required this.projectId,
    required this.conflict,
  });
  @override
  State<ConflictDiscussionPage> createState() => _ConflictDiscussionPageState();
}

class _ConflictDiscussionPageState extends State<ConflictDiscussionPage> {
  final service = ConflictService();
  final draft = TextEditingController();
  final rationale = TextEditingController();
  Map<String, dynamic>? request, resolution;
  bool get arbitrator =>
      request != null && request!['arbitrator_id'] == service.userId;
  Map<String, dynamic>? article;
  List<Map<String, dynamic>> messages = [];
  ConflictItem? current;
  bool busy = true;
  String? error;
  bool get participant =>
      current?.decisions.any((d) => d.reviewerId == service.userId) ?? false;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    draft.dispose();
    rationale.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final stats = await service.getStatistics(widget.projectId);
      final matches = stats.conflicts.where(
        (c) => c.articleId == widget.conflict.articleId,
      );
      final item = matches.isEmpty ? null : matches.first;
      final data = await service.article(
        widget.projectId,
        widget.conflict.articleId,
      );
      final thread = await service.messages(
        widget.projectId,
        widget.conflict.articleId,
      );
      final requests = await service.requests(widget.projectId);
      final matching = requests.where(
        (r) => r['article_id'] == widget.conflict.articleId,
      );
      final rs = await service.resolutions(
        widget.projectId,
        widget.conflict.articleId,
      );
      if (!mounted) return;
      setState(() {
        request = matching.isEmpty ? null : matching.first;
        resolution = rs.isEmpty ? null : rs.first;
        current = item;
        article = data;
        messages = thread;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          error = 'Could not load discussion. Please refresh.';
          current = null;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> send() async {
    if (busy ||
        !participant ||
        current?.isResolved != false ||
        draft.text.trim().isEmpty) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await service.post(
        widget.projectId,
        widget.conflict.articleId,
        draft.text.trim(),
      );
      if (!mounted) return;
      draft.clear();
      await load();
    } catch (e) {
      if (mounted) {
        setState(
          () => error =
              'Message not sent. Refresh to check conflict status before retrying.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> act(String action, {String? vote}) async {
    if (busy) return;
    if (action == 'arbitrate' && rationale.text.trim().isEmpty) {
      setState(
        () => error = 'Enter an arbitration rationale before submitting.',
      );
      return;
    }
    if (action == 'request' || action == 'agree' || action == 'arbitrate') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            action == 'request'
                ? 'Request arbitration?'
                : action == 'arbitrate'
                ? 'Submit final arbitration decision?'
                : 'Resolve conflict?',
          ),
          content: Text(
            action == 'request'
                ? 'The third reviewer will receive this article.'
                : action == 'arbitrate'
                ? 'Final decision: ${vote == 'include' ? 'Include' : 'Exclude'}. Confirm to resolve this conflict.'
                : 'Your decision will change to match the other reviewer. The conflict will be resolved.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      );
      if (!mounted || ok != true || busy) return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await service.act(
        widget.projectId,
        widget.conflict.articleId,
        action,
        vote: vote,
        rationale: rationale.text.trim(),
      );
      if (mounted) await load();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = action == 'arbitrate'
              ? 'Could not submit arbitration. Refresh to check whether the request is still active and assigned to you.'
              : 'Could not update the conflict. Refresh to check its current status before retrying.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget decisionButton(String vote, String action) => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: vote == 'include'
          ? const Color(0xFF166534)
          : const Color(0xFFB91C1C),
      foregroundColor: Colors.white,
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
    ),
    onPressed: busy || (action == 'arbitrate' && rationale.text.trim().isEmpty)
        ? null
        : () => act(action, vote: vote),
    child: Text(
      action == 'agree'
          ? (vote == 'include'
                ? 'Change decision to Include'
                : 'Change decision to Exclude')
          : (vote == 'include' ? 'Include' : 'Do not include'),
    ),
  );

  Color resolutionColor(BuildContext context) =>
      switch (resolution?['final_vote']) {
        'include' => const Color(0xFF166534),
        'exclude' => const Color(0xFFB91C1C),
        _ => Theme.of(context).colorScheme.onSurface,
      };

  String author(dynamic id) {
    if (id == service.userId) return 'You';
    for (final d in widget.conflict.decisions) {
      if (d.reviewerId == id) return d.displayName;
    }
    return 'Reviewer';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Conflict discussion'),
      actions: [
        IconButton(
          onPressed: busy ? null : load,
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh',
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (busy) const LinearProgressIndicator(),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                Expanded(
                  child: ListView(
                    children: [
                      SelectableText(
                        article?['title']?.toString() ?? widget.conflict.title,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      if (article != null) ...[
                        SelectableText(
                          [
                            article!['authors'],
                            article!['journal'],
                            article!['publication_year'],
                            article!['volume'],
                            article!['issue'],
                            article!['pmid'],
                          ].whereType<Object>().join(' • '),
                        ),
                        DoiLink(doi: article!['doi']?.toString()),
                        const SizedBox(height: 12),
                        const Text(
                          'Abstract',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        SelectableText(
                          article!['abstract']?.toString() ??
                              'No abstract available.',
                        ),
                      ],
                      const Divider(),
                      if (current == null && !busy)
                        const Text('No active conflict found.'),
                      for (final d
                          in current?.decisions ?? <ConflictReviewerDecision>[])
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Chip(
                              label: Text(
                                '${d.displayName}: ${d.vote}',
                                style: TextStyle(
                                  color: d.vote == 'include'
                                      ? const Color(0xFF166534)
                                      : d.vote == 'exclude'
                                      ? const Color(0xFFB91C1C)
                                      : Theme.of(context).colorScheme.onSurface,
                                ),
                              ),
                              side: BorderSide(
                                color: d.vote == 'include'
                                    ? const Color(0xFF166534)
                                    : d.vote == 'exclude'
                                    ? const Color(0xFFB91C1C)
                                    : Theme.of(context).colorScheme.outline,
                              ),
                            ),
                          ),
                        ),
                      const Divider(),
                      Text(
                        'Conflict resolution',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      if (resolution != null) ...[
                        Text(
                          'Resolved by ${resolution!['method']}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Chip(
                            label: Text(
                              'Final decision: ${resolution!['final_vote'] == 'include'
                                  ? 'Include'
                                  : resolution!['final_vote'] == 'exclude'
                                  ? 'Exclude'
                                  : resolution!['final_vote']}',
                              style: TextStyle(color: resolutionColor(context)),
                            ),
                            side: BorderSide(
                              color: resolutionColor(context),
                              width: 1.5,
                            ),
                          ),
                        ),
                        if (resolution!['method'] == 'arbitration' &&
                            (participant || arbitrator) &&
                            (resolution!['rationale']
                                    ?.toString()
                                    .trim()
                                    .isNotEmpty ??
                                false)) ...[
                          const SizedBox(height: 12),
                          const Text(
                            'Arbitration rationale',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          SelectableText(resolution!['rationale'].toString()),
                        ],
                      ] else if (current != null && request != null) ...[
                        const Text('Awaiting arbitration'),
                        if (participant) ...[
                          const SizedBox(height: 12),
                          const Text(
                            'You can still agree with the other reviewer. This cancels arbitration.',
                          ),
                          const SizedBox(height: 12),
                          for (final d in current!.decisions)
                            if (d.reviewerId != service.userId &&
                                (d.vote == 'include' || d.vote == 'exclude'))
                              Align(
                                alignment: Alignment.centerLeft,
                                child: decisionButton(d.vote, 'agree'),
                              ),
                          const SizedBox(height: 16),
                        ],
                        if (arbitrator) ...[
                          TextField(
                            controller: rationale,
                            onChanged: (_) => setState(() {}),
                            minLines: 2,
                            maxLines: 4,
                            enabled: !busy,
                            maxLength: 10000,
                            decoration: const InputDecoration(
                              labelText: 'Arbitration rationale (required)',
                              hintText:
                                  'Explain the reason for your final decision',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 16,
                            runSpacing: 12,
                            children: [
                              decisionButton('include', 'arbitrate'),
                              decisionButton('exclude', 'arbitrate'),
                            ],
                          ),
                          const SizedBox(height: 16),
                        ],
                      ] else if (current != null && participant) ...[
                        const Text(
                          'Change your decision to match the other reviewer. This resolves the conflict immediately.',
                        ),
                        const SizedBox(height: 12),
                        for (final d in current!.decisions)
                          if (d.reviewerId != service.userId &&
                              (d.vote == 'include' || d.vote == 'exclude'))
                            Align(
                              alignment: Alignment.centerLeft,
                              child: decisionButton(d.vote, 'agree'),
                            ),
                        const SizedBox(height: 20),
                        const Divider(),
                        const SizedBox(height: 8),
                        const Text('If consensus cannot be reached:'),
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FilledButton.icon(
                            onPressed: busy ? null : () => act('request'),
                            icon: const Icon(Icons.gavel_outlined),
                            label: const Text('Request arbitration'),
                          ),
                        ),
                      ],
                      const Divider(),
                      Text(
                        'Discussion',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      if (!participant && !arbitrator)
                        const Text(
                          'Discussion is restricted to the assigned reviewers.',
                        ),
                      if ((participant || arbitrator) && messages.isEmpty)
                        const Text('No messages yet.'),
                      if (participant || arbitrator)
                        for (final m in messages)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    author(m['author_id']),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    DateTime.tryParse(
                                          m['created_at'].toString(),
                                        )?.toLocal().toString() ??
                                        '',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                  const SizedBox(height: 6),
                                  SelectableText(m['body'].toString()),
                                ],
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
                if (participant && current?.isResolved == false) ...[
                  TextField(
                    controller: draft,
                    enabled: !busy,
                    minLines: 1,
                    maxLines: 3,
                    maxLength: 10000,
                    decoration: const InputDecoration(
                      labelText: 'Discussion message',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: busy ? null : send,
                      icon: const Icon(Icons.send_outlined),
                      label: const Text('Send message'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
