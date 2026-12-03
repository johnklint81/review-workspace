import 'package:flutter_test/flutter_test.dart';
import 'package:review_workspace/widgets/doi_link.dart';

void main() {
  test('normalizes DOI variants to the trusted resolver', () {
    for (final value in [
      '10.1234/abc',
      'doi: 10.1234/abc',
      'https://doi.org/10.1234/abc',
      'http://dx.doi.org/10.1234/abc',
    ]) {
      expect(doiUri(value).toString(), 'https://doi.org/10.1234/abc');
    }
  });
  test('rejects missing and unrelated URLs', () {
    for (final value in [
      null,
      '',
      'https://example.com/10.1234/abc',
      'not a DOI',
    ]) {
      expect(doiUri(value), isNull);
    }
  });
  test('encodes DOI suffix punctuation as path data', () {
    final uri = doiUri('10.1234/a?b#c')!;
    expect(uri.hasQuery, isFalse);
    expect(uri.hasFragment, isFalse);
    expect(uri.toString(), 'https://doi.org/10.1234/a%3Fb%23c');
  });
}
