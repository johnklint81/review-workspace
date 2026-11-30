import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/project_service.dart';

import 'package:csv/csv.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/summary_widgets.dart';

class CsvImportPage extends StatefulWidget {
  const CsvImportPage({super.key});

  @override
  State<CsvImportPage> createState() => _CsvImportPageState();
}

class _CsvImportPageState extends State<CsvImportPage> {
  String? fileName;
  String? error;
  List<String> headers = [];
  List<List<String>> records = [];
  final Map<String, String?> mapping = {};
  final Set<String> visibleColumns = {};
  final ScrollController _horizontalController = ScrollController();

  bool _isPicking = false;
  bool _importing = false;
  String? _importStatus;
  double _progress = 0;

  int _previewVersion = 0;
  late Future<Map<String, dynamic>?> _access;

  @override
  void initState() {
    super.initState();
    _access = ProjectService().getImportProject();
  }

  static const _maxPreviewBytes = 100 * 1024 * 1024;

  @override
  void dispose() {
    _horizontalController.dispose();
    super.dispose();
  }

  static const fields = <String, String>{
    'title': 'Title',
    'abstract': 'Abstract',
    'doi': 'DOI',
    'pmid': 'PMID',
    'authors': 'Authors',
    'publication_year': 'Publication year',
    'journal': 'Journal / publication source',
    'volume': 'Volume',
    'issue': 'Issue',
    'source_databases': 'Source databases',
  };

  Future<void> _importArticles() async {
    if (_importing || _isPicking || records.isEmpty) return;
    setState(() {
      _importing = true;
      error = null;
      _importStatus = null;
      _progress = 0;
    });
    var processed = 0;
    var inserted = 0;
    try {
      if (mapping['title'] == null) {
        throw const FormatException('Map the Title column first.');
      }
      final mapped = mapping.values.whereType<String>().toList();
      if (mapped.toSet().length != mapped.length) {
        throw const FormatException('Map each CSV column only once.');
      }
      final rows = <Map<String, dynamic>>[];
      var warnings = 0;
      for (var i = 0; i < records.length; i++) {
        final row = <String, dynamic>{};
        for (final field in fields.keys) {
          final header = mapping[field];
          final value = header == null
              ? ''
              : records[i][headers.indexOf(header)].trim();
          row[field] = value.isEmpty ? null : value;
        }
        if (row['title'] == null) {
          throw FormatException('Data row ${i + 1}: missing title.');
        }
        final year = row['publication_year'];
        final parsedYear = year == null ? null : int.tryParse(year.toString());
        if (year != null &&
            (parsedYear == null || parsedYear < 1800 || parsedYear > 2200)) {
          throw FormatException('Data row ${i + 1}: invalid publication year.');
        }
        row['publication_year'] = parsedYear;
        if ([
          'abstract',
          'authors',
          'publication_year',
          'journal',
          'source_databases',
        ].any((k) => row[k] == null)) {
          warnings++;
        }
        rows.add(row);
      }
      final project = await ProjectService().getImportProject();
      if (!mounted) return;
      if (project == null) {
        throw StateError('Project administrator access required.');
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Confirm article import'),
          content: Text(
            'Import ${rows.length} prepared records into ${project['title']}? '
            '$warnings records have missing bibliographic or source metadata. '
            'Scientific deduplication must already be completed outside this application.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Import'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      for (var start = 0; start < rows.length; start += 100) {
        final end = start + 100 < rows.length ? start + 100 : rows.length;
        final result = await Supabase.instance.client.rpc(
          'import_bibliographic_articles',
          params: {
            'p_project_id': project['id'],
            'p_rows': rows.sublist(start, end),
          },
        );
        inserted += (result as num).toInt();
        processed = end;
        if (!mounted) return;
        setState(() {
          _progress = processed / rows.length;
          _importStatus =
              '$processed / ${rows.length} processed; $inserted inserted.';
        });
      }
      if (!mounted) return;
      setState(
        () => _importStatus =
            'Import complete: $inserted inserted; ${processed - inserted} exact repeats skipped. $warnings rows with missing metadata.',
      );
    } catch (e) {
      if (!mounted) return;
      setState(
        () => error =
            'Import stopped: $e. Confirmed batches: $processed rows processed, $inserted inserted. Retrying the same file is safe for exact repeats.',
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> pickFile() async {
    if (_isPicking || _importing || !mounted) return;

    setState(() {
      _isPicking = true;
      error = null;
      _importStatus = null;
    });

    try {
      // file_picker 13: static method, one nullable PlatformFile.
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['csv'],
      );

      // Cancellation leaves the previous successful preview unchanged.
      if (!mounted || file == null) return;

      // Clear the previous file before reading a new selection.
      setState(() {
        fileName = null;
        headers = [];
        records = [];
        mapping.clear();
        visibleColumns.clear();
      });

      // Check the reported size before loading the contents, when available.
      final size = await file.length();
      if (!mounted) return;
      if (size != null && size > _maxPreviewBytes) {
        throw const FormatException('File exceeds the 100 MiB preview limit.');
      }

      // file_picker 13 exposes a method, not a .bytes property.
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.length > _maxPreviewBytes) {
        throw const FormatException('File exceeds the 100 MiB preview limit.');
      }

      var content = utf8.decode(bytes, allowMalformed: false);
      if (content.startsWith('\uFEFF')) {
        content = content.substring(1);
      }

      // Preserve identifiers such as 00123 as text.
      final parsed = Csv(dynamicTyping: false).decode(content);
      if (parsed.isEmpty) {
        throw const FormatException('CSV is empty.');
      }

      final newHeaders = parsed.first
          .map((value) => value.toString().trim())
          .toList();

      if (newHeaders.isEmpty || newHeaders.every((header) => header.isEmpty)) {
        throw const FormatException('The CSV has no column headers.');
      }
      if (newHeaders.any((header) => header.isEmpty)) {
        throw const FormatException(
          'Every column needs a header. Please name any blank headers.',
        );
      }
      if (newHeaders.toSet().length != newHeaders.length) {
        throw const FormatException(
          'Column headers must be unique. Please rename duplicate headers.',
        );
      }

      final newRecords = <List<String>>[];
      for (var i = 1; i < parsed.length; i++) {
        final row = parsed[i].map((value) => value.toString()).toList();
        if (row.every((value) => value.trim().isEmpty)) continue;
        if (row.length != newHeaders.length) {
          throw FormatException(
            'CSV record ${i + 1} has ${row.length} columns; '
            'expected ${newHeaders.length}.',
          );
        }
        newRecords.add(row);
      }

      final detected = <String, String?>{};
      for (final field in fields.keys) {
        final candidates = switch (field) {
          'title' => ['title', 'article_title'],
          'abstract' => ['abstract'],
          'doi' => ['doi'],
          'pmid' => ['pmid', 'pubmed_id'],
          'authors' => ['authors', 'author_names'],
          'publication_year' => ['publication_year', 'year'],
          'journal' => ['journal', 'source_title', 'journal/book'],
          'volume' => ['volume'],
          'issue' => ['issue'],
          'source_databases' => ['source_databases'],
          _ => <String>[],
        };
        final matches = newHeaders.where(
          (header) =>
              candidates.contains(header.toLowerCase().replaceAll(' ', '_')),
        );
        detected[field] = matches.isEmpty ? null : matches.first;
      }

      setState(() {
        fileName = file.name;
        headers = newHeaders;
        records = newRecords;
        visibleColumns
          ..clear()
          ..addAll(newHeaders.take(8));
        mapping
          ..clear()
          ..addAll(detected);
        error = null;
        // Reset dropdown state even when reloading a file with the same name.
        _previewVersion++;
      });
    } on FormatException catch (exception) {
      if (!mounted) return;
      setState(() {
        error = 'Unable to preview CSV: ${exception.message}';
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        error = 'Could not open or read CSV: $exception';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isPicking = false;
        });
      }
    }
  }

  void _showRecordDetails(int index) {
    final row = records[index];
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Record ${index + 1}'),
        content: SizedBox(
          width: 760,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: headers.length,
            itemBuilder: (context, column) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: SelectableText('${headers[column]}\\n${row[column]}'),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  double _columnWidth(String header) {
    switch (header.trim().toLowerCase()) {
      case 'year':
      case 'volume':
      case 'issue':
        return 45;
      case 'title':
        return 350;
      case 'abstract':
        return 450;
      case 'authors':
        return 300;
      case 'doi':
        return 200;
      default:
        return 180;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_importing,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Administration / Import'),
        automaticallyImplyLeading: false,
        leading: IconButton(
          tooltip: 'Back to Administration',
          onPressed: _importing ? null : () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      body: FutureBuilder<Map<String, dynamic>?>(
        future: _access,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const PageFrame(
              title: 'Import articles',
              description: 'Checking project permissions...',
              children: [Center(child: CircularProgressIndicator())],
            );
          }
          if (snapshot.hasError || snapshot.data == null) {
            return PageFrame(
              title: 'Import articles',
              description: 'Import access restricted',
              children: [
                Text(
                  snapshot.hasError
                      ? 'Unable to verify import permissions: ${snapshot.error}'
                      : 'Only project administrators can import articles. Exactly one accessible project is required.',
                ),
                OutlinedButton(
                  onPressed: () => setState(() {
                    _access = ProjectService().getImportProject();
                  }),
                  child: const Text('Retry'),
                ),
              ],
            );
          }
          return _buildImportPage(context);
        },
      ),
    ),
  );

  Widget _buildImportPage(BuildContext context) => PageFrame(
    title: 'Import articles',
    description:
        'Preview a deduplicated CSV, map bibliographic fields, then confirm import.',
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          onPressed: _isPicking || _importing ? null : pickFile,
          icon: const Icon(Icons.upload_file_outlined),
          label: Text(_isPicking ? 'Opening CSV...' : 'Choose CSV file'),
        ),
      ),
      if (error != null) ...[
        const SizedBox(height: 12),
        Text(
          error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ],
      if (fileName != null) ...[
        const SizedBox(height: 16),
        Text(
          '$fileName \u00b7 ${records.length} data rows \u00b7 '
          '${headers.length} columns',
        ),
        const SizedBox(height: 16),
        Text('Column mapping', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        ...fields.entries.map(
          (entry) => Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: DropdownButtonFormField<String>(
              key: ValueKey('$_previewVersion-${entry.key}'),
              initialValue: mapping[entry.key],
              isExpanded: true,
              hint: const Text('Not mapped'),
              decoration: InputDecoration(
                labelText: entry.value,
                border: const OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<String>(
                  value: null,
                  child: Text('Not mapped'),
                ),
                ...headers.map(
                  (header) => DropdownMenuItem<String>(
                    value: header,
                    child: Text(header, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
              onChanged: _importing
                  ? null
                  : (value) => setState(() => mapping[entry.key] = value),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Preview (first 10 rows)',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        const Text(
          'Choose visible columns. Select a row to inspect every field in full.',
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final header in headers)
              FilterChip(
                label: Text(header),
                selected: visibleColumns.contains(header),
                onSelected: (selected) => setState(() {
                  if (selected) {
                    visibleColumns.add(header);
                  } else {
                    visibleColumns.remove(header);
                  }
                }),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            TextButton(
              onPressed: () => setState(() => visibleColumns.addAll(headers)),
              child: const Text('Show all columns'),
            ),
            TextButton(
              onPressed: () => setState(() {
                visibleColumns
                  ..clear()
                  ..addAll(headers.take(8));
              }),
              child: const Text('Show first 8'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (visibleColumns.isEmpty)
          const Text('Select at least one column to display the preview.')
        else
          Card(
            child: SizedBox(
              height: 420,
              width: double.infinity,
              child: Scrollbar(
                controller: _horizontalController,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: _horizontalController,
                  scrollDirection: Axis.horizontal,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.vertical,
                    child: DataTable(
                      showCheckboxColumn: false,
                      columns: [
                        const DataColumn(label: Text('Record')),
                        for (final header in headers)
                          if (visibleColumns.contains(header))
                            DataColumn(
                              label: SizedBox(
                                width: _columnWidth(header),
                                child: Text(
                                  header,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                      ],
                      rows: [
                        for (
                          var index = 0;
                          index < records.length && index < 10;
                          index++
                        )
                          DataRow(
                            onSelectChanged: (_) => _showRecordDetails(index),
                            cells: [
                              DataCell(Text('${index + 1}')),
                              for (var col = 0; col < headers.length; col++)
                                if (visibleColumns.contains(headers[col]))
                                  DataCell(
                                    SizedBox(
                                      width: _columnWidth(headers[col]),
                                      child: Text(
                                        records[index][col],
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (records.isEmpty) ...[
          const SizedBox(height: 12),
          const Text('The CSV contains column headers but no data rows.'),
        ],
        const SizedBox(height: 12),
        const Text(
          'Use a prepared, deduplicated master CSV. Import requires project administrator access.',
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _importing || _isPicking || records.isEmpty
              ? null
              : _importArticles,
          child: const Text('Import articles into database'),
        ),
        if (_importing) LinearProgressIndicator(value: _progress),
        if (_importStatus != null) Text(_importStatus!),
      ],
    ],
  );
}
