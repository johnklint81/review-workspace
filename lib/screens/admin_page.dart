import 'package:material_ui/material_ui.dart';

import '../services/admin_service.dart';
import 'assignment_panel.dart';
import 'csv_import_page.dart';
import '../services/project_service.dart';
import '../widgets/summary_widgets.dart';

class AdminPage extends StatefulWidget {
  const AdminPage({super.key});

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  bool loading = true;
  bool resetEnabled = false;
  bool resetting = false;
  int assignmentRevision = 0;
  String? resetMessage;

  Future<void> _openImport() async {
    if (role != 'admin' || resetting || creatingBackup) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const CsvImportPage()));
    if (!mounted) return;
    setState(() => assignmentRevision++);
  }

  Future<void> _resetProject() async {
    final id = projectId;
    if (id == null || !resetEnabled || resetting || creatingBackup) return;
    String confirmation = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Reset project data?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'All articles and review history will be deleted. Accounts and membership are retained. A protected backup is required first. Type RESET PROJECT to confirm.',
                ),
                TextField(
                  onChanged: (value) => update(() => confirmation = value),
                  decoration: const InputDecoration(labelText: 'RESET PROJECT'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: confirmation == 'RESET PROJECT'
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: const Text('Reset project'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      resetting = true;
      resetMessage = null;
    });
    try {
      final filename = await AdminService().resetProject(id, confirmation);
      if (!mounted) return;
      setState(() {
        resetMessage =
            'Project reset completed. Protected backup: $filename. Refresh other open review pages.';
        assignmentRevision++;
      });
    } catch (e) {
      if (!mounted) return;
      setState(
        () => resetMessage = e is ResetRequestException
            ? e.message
            : 'Reset could not be confirmed. Refresh and check project data before retrying.',
      );
    } finally {
      if (mounted) setState(() => resetting = false);
    }
  }

  bool creatingBackup = false;
  String? projectId;
  String? role;
  String? error;
  String? message;
  String? backupError;
  bool backupRestricted = false;

  @override
  void initState() {
    super.initState();
    _loadAccess();
  }

  Future<void> _loadAccess() async {
    try {
      final projects = await ProjectService().getProjects();
      if (projects.isEmpty) {
        throw StateError('No accessible project found.');
      }

      final id = projects.first['id'].toString();
      final currentRole = await AdminService().getMyProjectRole(id);

      bool enabled = false;
      if (currentRole == 'admin') {
        try {
          enabled = await AdminService().resetEnabled(id);
        } catch (_) {
          enabled = false;
        }
      }
      if (!mounted) return;
      setState(() {
        resetEnabled = enabled;
        projectId = id;
        role = currentRole;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = e.toString();
        loading = false;
      });
    }
  }

  Future<void> _createBackup() async {
    final id = projectId;
    if (id == null || role != 'admin') return;

    setState(() {
      creatingBackup = true;
      backupError = null;
      backupRestricted = false;
      message = null;
    });

    try {
      final backup = await AdminService().createReviewBackup(id);
      if (!mounted) return;
      setState(() {
        message =
            'Protected backup created: ${backup.filename}\n'
            'Articles: ${backup.articleCount}; assignments: ${backup.assignmentCount}\n'
            'Size: ${backup.sizeBytes} bytes. Contents are available only through privileged storage access.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        final status = e is BackupRequestException ? e.status : null;
        backupRestricted = status == 409;
        if (backupRestricted) {
          backupError =
              'Full application backups are unavailable while articles have only one screening decision. Use a privileged database backup outside Review Workspace.';
        } else if (status == 401 || status == 403) {
          backupError =
              'Backup access denied. Check your session and administrator permissions.';
        } else {
          backupError = status == null
              ? 'Could not create or open the backup. Please try again.'
              : 'Could not create the backup (HTTP $status). Please try again.';
        }
      });
    } finally {
      if (mounted) {
        setState(() => creatingBackup = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const PageFrame(
        title: 'Administration',
        description: 'Checking project administrator access...',
        children: [
          Center(
            child: Padding(
              padding: EdgeInsets.all(48),
              child: CircularProgressIndicator(),
            ),
          ),
        ],
      );
    }

    if (error != null) {
      return PageFrame(
        title: 'Administration',
        description: 'Unable to load administrator controls.',
        children: [
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      );
    }

    if (role != 'admin') {
      return const PageFrame(
        title: 'Administration',
        description: 'Project administrator controls.',
        children: [
          Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'You do not have administrator access to this project.',
              ),
            ),
          ),
        ],
      );
    }

    return PageFrame(
      title: 'Administration',
      description: 'C. elegans review project administration.',
      children: [
        const Card(
          child: Padding(
            padding: EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Project administrator',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 8),
                Text(
                  'Your administrator privileges apply only to this review project. They do not grant global Supabase or PostgreSQL superuser access.',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Import articles',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Upload a prepared bibliographic CSV, preview records and map columns before importing.',
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: resetting || creatingBackup ? null : _openImport,
                  icon: const Icon(Icons.upload_file_outlined),
                  label: const Text('Import articles'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        AssignmentPanel(
          key: ValueKey(assignmentRevision),
          projectId: projectId!,
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Review application backup',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Creates a protected JSON backup containing the C. elegans review project, members, articles, assignments, screening decisions, conflict messages, and conflict resolutions. Screening decision history, skipped articles and screening positions are included. Supabase Auth accounts, platform tables, and unrelated projects are excluded. Readable downloads are not available through this application.',
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: creatingBackup || resetting ? null : _createBackup,
                  icon: creatingBackup
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.backup_outlined),
                  label: Text(
                    creatingBackup ? 'Creating backup...' : 'Create backup',
                  ),
                ),
                if (message != null) ...[
                  const SizedBox(height: 12),
                  Text(message!),
                ],
                if (backupError != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: backupRestricted
                            ? const Color(0xFF92400E)
                            : Theme.of(context).colorScheme.error,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          backupRestricted
                              ? 'Backup temporarily restricted'
                              : 'Backup failed',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        Text(backupError!),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Project data reset',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Delete all articles and associated review data. Accounts, project membership and protected backups are retained.',
                ),
                const SizedBox(height: 12),
                Text(
                  resetEnabled
                      ? 'Test mode enabled. A protected backup is required before reset.'
                      : 'Reset disabled. Contact the database operator to enable test mode.',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                    foregroundColor: Theme.of(context).colorScheme.onError,
                  ),
                  onPressed: !resetEnabled || resetting || creatingBackup
                      ? null
                      : _resetProject,
                  icon: const Icon(Icons.delete_outline),
                  label: Text(
                    resetting ? 'Resetting...' : 'Reset project data',
                  ),
                ),
                if (resetMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(resetMessage!),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
