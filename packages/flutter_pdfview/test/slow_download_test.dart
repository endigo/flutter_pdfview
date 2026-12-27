import 'package:flutter_pdfview/src/download/slow_download.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tells versions of a document apart', () {
    const String date = 'Sun, 27 Dec 2026 08:00:00 GMT';
    expect(versionOf(etag: '"a"', lastModified: null), versionOf(etag: '"a"', lastModified: date));
    expect(versionOf(etag: null, lastModified: null), isNull);
    expect(versionOf(etag: 'W/"a"', lastModified: null), isNull);
    expect(versionOf(etag: '"a", "b"', lastModified: null), isNull);
    for (final String unclear in <String>['', 'yesterday', '$date, $date']) {
      expect(versionOf(etag: null, lastModified: unclear), isNull);
    }
    expect(versionOf(etag: null, lastModified: date), isNotNull);
    expect(
      versionOf(etag: 'W/"a"', lastModified: date),
      isNot(versionOf(etag: 'W/"b"', lastModified: date)),
    );
  });
}
