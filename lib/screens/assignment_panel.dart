import 'package:material_ui/material_ui.dart';
import '../services/assignment_service.dart';
import '../services/project_service.dart';

class AssignmentPanel extends StatefulWidget {
  final String projectId;
  const AssignmentPanel({super.key, required this.projectId});
  @override
  State<AssignmentPanel> createState() => _AssignmentPanelState();
}

class _AssignmentPanelState extends State<AssignmentPanel> {
  final service = AssignmentService();
  final selected = <String>{};
  final seed = TextEditingController(
    text: DateTime.now().microsecondsSinceEpoch.toString(),
  );
  List<Map<String, dynamic>> members = [];
  Map<String, dynamic>? preview;
  bool busy = true;
  String? message;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    seed.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final data = await ProjectService().getProjectMembers(widget.projectId);
      if (!mounted) return;
      setState(() {
        members = data;
        if (data.length == 3) {
          selected.addAll(data.map((m) => m['user_id'].toString()));
        }
      });
    } catch (e) {
      if (mounted) setState(() => message = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> run({bool confirm = false}) async {
    if (busy || selected.length != 3) return;
    final token = confirm && preview != null
        ? preview!['token']?.toString()
        : null;
    if (confirm && token == null) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final result = await service.plan(
        widget.projectId,
        selected.toList(),
        seed.text.trim(),
        token: token,
      );
      if (!mounted) return;
      setState(() {
        preview = confirm ? null : result;
        if (confirm) {
          message =
              'Created ${result['new_assignments']} assignments. Seed: ${result['seed']}';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          preview = null;
          message = e.toString();
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Reviewer assignment',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const Text(
            'Select three reviewers. Each article receives two assignments. Existing assignments are preserved.',
          ),
          for (final m in members)
            CheckboxListTile(
              title: Text(m['display_name'].toString()),
              value: selected.contains(m['user_id'].toString()),
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                      final id = m['user_id'].toString();
                      if (v == true) {
                        selected.add(id);
                      } else {
                        selected.remove(id);
                      }
                      preview = null;
                    }),
            ),
          TextField(
            controller: seed,
            enabled: !busy,
            decoration: const InputDecoration(labelText: 'Allocation seed'),
            onChanged: (_) => setState(() => preview = null),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: busy || selected.length != 3 ? null : () => run(),
              icon: const Icon(Icons.preview_outlined),
              label: const Text('Generate assignment preview'),
            ),
          ),
          if (preview != null) ...[
            Text('Total articles: ${preview!['total_articles']}'),
            Text('New assignments: ${preview!['new_assignments']}'),
            for (final m in members.where(
              (m) => selected.contains(m['user_id'].toString()),
            ))
              Text(
                '${m['display_name']}: ${(preview!['workloads'] as Map)[m['user_id'].toString()]} articles',
              ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: busy || preview!['new_assignments'] == 0
                    ? null
                    : () => run(confirm: true),
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Confirm and create assignments'),
              ),
            ),
          ],
          if (busy) const LinearProgressIndicator(),
          if (message != null) SelectableText(message!),
        ],
      ),
    ),
  );
}
