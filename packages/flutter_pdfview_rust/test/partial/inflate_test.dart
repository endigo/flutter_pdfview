import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_pdfview_rust/src/partial/inflate.dart';
import 'package:flutter_test/flutter_test.dart';

/// "progressive " 500 times.
final Uint8List _compressed = base64Decode(
  'eJztxrENACAIALBXfI4YJwkk3O8Pzu3UrLsrus/ESnd3d3d3d3d3d3d3//oDFFF4XA==',
);

void main() {
  test('decompresses', () async {
    expect(latin1.decode(await inflate(_compressed, limit: 6000)), 'progressive ' * 500);
  });

  test('stops at the limit', () async {
    await expectLater(inflate(_compressed, limit: 5000), throwsFormatException);
  });

  test('fails for damaged data', () async {
    final Uint8List damaged = Uint8List.fromList(<int>[1, 2, 3, 4]);
    await expectLater(inflate(damaged, limit: 6000), throwsA(anything));
  });
}
