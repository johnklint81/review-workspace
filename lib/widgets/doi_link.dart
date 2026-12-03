import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Resolve bibliographic identifiers only through the trusted DOI resolver.
Uri? doiUri(String? value) {
  var doi = value?.trim() ?? '';
  doi = doi.replaceFirst(RegExp(r'^doi\s*:\s*', caseSensitive: false), '');
  final prefix = RegExp(
    r'^(?:https?://)?(?:dx\.)?doi\.org/',
    caseSensitive: false,
  );
  if (prefix.hasMatch(doi)) {
    doi = doi.replaceFirst(prefix, '');
    try {
      doi = Uri.decodeComponent(doi);
    } on FormatException {
      return null;
    }
  }
  doi = doi.trim();
  if (!RegExp(r'^10\.\d{4,9}/\S+$').hasMatch(doi)) return null;
  return Uri(scheme: 'https', host: 'doi.org', path: '/$doi');
}

class DoiLink extends StatelessWidget {
  const DoiLink({super.key, required this.doi});
  final String? doi;

  @override
  Widget build(BuildContext context) {
    final value = doi?.trim() ?? '';
    if (value.isEmpty) return const SizedBox.shrink();
    final uri = doiUri(value);
    if (uri == null) return SelectableText('DOI: $value');
    final color = Theme.of(context).colorScheme.primary;
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 0),
        ),
        onPressed: () async {
          try {
            if (await launchUrl(
              uri,
              mode: LaunchMode.externalApplication,
              webOnlyWindowName: '_blank',
            )) {
              return;
            }
          } catch (_) {
            // Show a useful fallback if the browser blocks the launch.
          }
          if (!context.mounted) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Could not open DOI: $uri')));
        },
        child: Text(
          'DOI: ${uri.path.substring(1)}',
          style: TextStyle(color: color, decoration: TextDecoration.underline),
        ),
      ),
    );
  }
}
