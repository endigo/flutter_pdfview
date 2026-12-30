import 'package:flutter_test/flutter_test.dart';

import 'annotation_test.dart' as annotation;
import 'landscape_test.dart' as landscape;
import 'layout_test.dart' as layout;
import 'outline_test.dart' as outline;
import 'page_places_ios_test.dart' as page_places_ios;
import 'page_tap_test.dart' as page_tap;
import 'page_text_test.dart' as page_text;
import 'paging_test.dart' as paging;
import 'password_test.dart' as password;
import 'pdf_document_test.dart' as pdf_document;
import 'progressive_test.dart' as progressive;
import 'sources_test.dart' as sources;
import 'text_layer_test.dart' as text_layer;
import 'zoom_test.dart' as zoom;

typedef _Suite = ({String name, void Function() run, String balanced, String rust});

const List<_Suite> _suites = <_Suite>[
  (name: 'annotation', run: annotation.main, balanced: '1/2', rust: 'rust-2'),
  (name: 'password', run: password.main, balanced: '1/2', rust: 'rust-2'),
  (name: 'layout', run: layout.main, balanced: '1/2', rust: 'rust-1'),
  (name: 'outline', run: outline.main, balanced: '1/2', rust: 'rust-2'),
  (name: 'page places on iOS', run: page_places_ios.main, balanced: '2/2', rust: 'rust-1'),
  (name: 'page tap', run: page_tap.main, balanced: '1/2', rust: 'rust-2'),
  (name: 'page text', run: page_text.main, balanced: '1/2', rust: 'rust-2'),
  (name: 'paging', run: paging.main, balanced: '1/2', rust: 'rust-2'),
  (name: 'pdf document', run: pdf_document.main, balanced: '1/2', rust: 'rust-2'),
  (name: 'progressive', run: progressive.main, balanced: '1/2', rust: 'rust-2'),
  (name: 'sources', run: sources.main, balanced: '1/2', rust: 'rust-2'),
  (name: 'text layer', run: text_layer.main, balanced: '1/2', rust: 'rust-2'),
  (name: 'zoom', run: zoom.main, balanced: '2/2', rust: 'rust-2'),
  // Last: a busy iOS can ignore the request to turn back to portrait.
  (name: 'landscape', run: landscape.main, balanced: '1/2', rust: 'rust-1'),
];

const Set<String> _validShards = <String>{'', '1/2', '2/2', 'rust-1', 'rust-2'};

void main() => runSuites(const String.fromEnvironment('PDFVIEW_SHARD'));

void runSuites(String shard) {
  if (!_validShards.contains(shard)) {
    throw ArgumentError.value(shard, 'PDFVIEW_SHARD', 'Expected one of $_validShards');
  }
  for (final _Suite suite in _suites) {
    if (shard.isEmpty || suite.balanced == shard || suite.rust == shard) {
      group(suite.name, suite.run);
    }
  }
}
