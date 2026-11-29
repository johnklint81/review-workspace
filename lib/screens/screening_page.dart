import 'package:material_ui/material_ui.dart';
import '../services/project_service.dart';
import '../services/conflict_service.dart';
import 'conflict_discussion_page.dart';
import '../services/screening_service.dart';

class ScreeningPage extends StatefulWidget {
  const ScreeningPage({super.key});
  @override
  State<ScreeningPage> createState() => _ScreeningPageState();
}

class _ScreeningPageState extends State<ScreeningPage> {
  final service = ScreeningService();
  List<Map<String, dynamic>> rows = [];
  String? projectId, selected, error;
  bool busy = true, history = false;
  String query = '';
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final projects = await ProjectService().getProjects();
      if (projects.length != 1) {
        throw StateError('Exactly one accessible project is required.');
      }
      final id = projects.single['id'].toString();
      final data = await service.load(id);
      if (!mounted) return;
      setState(() {
        projectId = id;
        rows = data;
        selected = null;
      });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save(Map<String, dynamic> row, String vote) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await service.save(projectId!, row['id'].toString(), vote);
      if (!mounted) return;
      await load();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  DateTime? _timestamp(dynamic value) =>
      value == null ? null : DateTime.tryParse(value.toString());

  String _formatTimestamp(dynamic value) {
    final date = _timestamp(value)?.toLocal();
    if (date == null) return 'Not available';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)} '
        '${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
  }

  Widget _decisionTimes(Map<String, dynamic> row, {bool detail = false}) {
    final first = _timestamp(row['initial_screened_at']);
    final last = _timestamp(row['last_screened_at']);
    final revised = row['last_revised_at'] != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (detail || !revised) Text('Screened: ${_formatTimestamp(first)}'),
        if (revised)
          Text('Last revised: ${_formatTimestamp(row['last_revised_at'])}'),
        if (detail && first == null && last != null)
          Text('Last recorded decision: ${_formatTimestamp(last)}'),
      ],
    );
  }

  Color _voteColor(BuildContext context, String vote) => switch (vote) {
    'include' => const Color(0xFF166534),
    'exclude' => const Color(0xFFB91C1C),
    _ => Theme.of(context).colorScheme.onSurface,
  };

  String _voteText(String vote) => switch (vote) {
    'include' => 'Include',
    'exclude' => 'Exclude',
    'maybe' => 'Maybe',
    _ => vote,
  };

  Widget _voteLabel(BuildContext context, String vote, {String prefix = ''}) {
    final color = _voteColor(context, vote);
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 1.5),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          '$prefix${_voteText(vote)}',
          style: TextStyle(color: color, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  Future<void> openArbitration() async {
    final id = projectId;
    if (id == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ArbitrationQueue(projectId: id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final done = rows.where((r) => r['vote'] != null).toList()
      ..sort((a, b) {
        final at = _timestamp(a['last_screened_at']);
        final bt = _timestamp(b['last_screened_at']);
        if (at == null && bt == null) {
          return a['id'].toString().compareTo(b['id'].toString());
        }
        if (at == null) return 1;
        if (bt == null) return -1;
        final order = bt.compareTo(at);
        return order == 0
            ? a['id'].toString().compareTo(b['id'].toString())
            : order;
      });
    final pending = rows.where((r) => r['vote'] == null).toList();
    final candidates = rows.where((r) => r['id'] == selected).toList();
    final current = candidates.isNotEmpty
        ? candidates.first
        : (!history && pending.isNotEmpty ? pending.first : null);
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Screening',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Text('${done.length} / ${rows.length} completed'),
                LinearProgressIndicator(
                  value: rows.isEmpty ? 0 : done.length / rows.length,
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                              history = false;
                              selected = null;
                              error = null;
                            }),
                      child: const Text('Unscreened'),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                              history = true;
                              selected = null;
                              error = null;
                            }),
                      child: const Text('My history'),
                    ),
                    TextButton(
                      onPressed: busy ? null : load,
                      child: const Text('Refresh'),
                    ),
                    TextButton(
                      onPressed: busy ? null : openArbitration,
                      child: const Text('Arbitration'),
                    ),
                  ],
                ),
                if (busy) const LinearProgressIndicator(),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                Expanded(
                  child: history && selected == null
                      ? Column(
                          children: [
                            TextField(
                              decoration: const InputDecoration(
                                labelText: 'Search screened articles',
                              ),
                              onChanged: (v) =>
                                  setState(() => query = v.toLowerCase()),
                            ),
                            Expanded(
                              child: ListView(
                                children: [
                                  for (final r in done.where(
                                    (r) => r['title']
                                        .toString()
                                        .toLowerCase()
                                        .contains(query),
                                  ))
                                    ListTile(
                                      title: Text(r['title'].toString()),
                                      subtitle: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          _voteLabel(
                                            context,
                                            r['vote'].toString(),
                                          ),
                                          const SizedBox(height: 4),
                                          _decisionTimes(r),
                                        ],
                                      ),
                                      onTap: busy
                                          ? null
                                          : () => setState(() {
                                              selected = r['id'].toString();
                                              error = null;
                                            }),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : current == null
                      ? Center(
                          child: Text(
                            busy
                                ? 'Loading...'
                                : rows.isEmpty
                                ? 'No assigned articles.'
                                : 'All assigned articles screened.',
                          ),
                        )
                      : SingleChildScrollView(
                          key: ValueKey(current['id']),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                current['title'].toString(),
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineSmall,
                              ),
                              const SizedBox(height: 12),
                              SelectableText(
                                [
                                  current['authors'],
                                  current['journal'],
                                  current['publication_year'],
                                  current['doi'],
                                ].where((v) => v != null).join(' • '),
                              ),
                              if (current['vote'] != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: _voteLabel(
                                    context,
                                    current['vote'].toString(),
                                    prefix: 'Current decision: ',
                                  ),
                                ),
                              if (current['vote'] != null) ...[
                                const SizedBox(height: 8),
                                _decisionTimes(current, detail: true),
                              ],
                              const Divider(),
                              Text(
                                'Abstract',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              const SizedBox(height: 8),
                              SelectableText(
                                current['abstract']
                                            ?.toString()
                                            .trim()
                                            .isNotEmpty ==
                                        true
                                    ? current['abstract'].toString()
                                    : 'No abstract available. Consider manual retrieval before excluding.',
                              ),
                            ],
                          ),
                        ),
                ),
                if (current != null)
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final buttons = [
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF166534),
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 52),
                          ),
                          onPressed: busy
                              ? null
                              : () => save(current, 'include'),
                          child: const Text('Include'),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFB91C1C),
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 52),
                          ),
                          onPressed: busy
                              ? null
                              : () => save(current, 'exclude'),
                          child: const Text('Do not include'),
                        ),
                      ];
                      return constraints.maxWidth < 500
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                buttons[0],
                                const SizedBox(height: 8),
                                buttons[1],
                              ],
                            )
                          : Row(
                              children: [
                                Expanded(child: buttons[0]),
                                const SizedBox(width: 12),
                                Expanded(child: buttons[1]),
                              ],
                            );
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ArbitrationQueue extends StatefulWidget {
  final String projectId;
  const ArbitrationQueue({super.key, required this.projectId});
  @override
  State<ArbitrationQueue> createState() => _ArbitrationQueueState();
}

class _ArbitrationQueueState extends State<ArbitrationQueue> {
  final service = ConflictService();
  late Future<List<ConflictItem>> future;
  @override
  void initState() {
    super.initState();
    future = load();
  }

  Future<List<ConflictItem>> load() async {
    final requests = await service.requests(widget.projectId);
    final ids = requests
        .where((r) => r['arbitrator_id'] == service.userId)
        .map((r) => r['article_id'])
        .toSet();
    final stats = await service.getStatistics(widget.projectId);
    return stats.conflicts.where((c) => ids.contains(c.articleId)).toList();
  }

  void refresh() => setState(() => future = load());
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Arbitration'),
      actions: [
        IconButton(onPressed: refresh, icon: const Icon(Icons.refresh)),
      ],
    ),
    body: SafeArea(
      child: FutureBuilder<List<ConflictItem>>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text(snapshot.error.toString()));
          }
          final items = snapshot.data!;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Text(
                '${items.where((c) => !c.isResolved).length} pending / ${items.length} assigned',
              ),
              for (final c in items)
                ListTile(
                  title: Text(c.title),
                  subtitle: Text(
                    c.isResolved ? 'Completed' : 'Awaiting arbitration',
                  ),
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ConflictDiscussionPage(
                          projectId: widget.projectId,
                          conflict: c,
                        ),
                      ),
                    );
                    if (mounted) refresh();
                  },
                ),
            ],
          );
        },
      ),
    ),
  );
}
