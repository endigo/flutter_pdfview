import 'package:flutter_test/flutter_test.dart';

import 'layout_test.dart' as layout;
import 'paging_test.dart' as paging;
import 'password_test.dart' as password;
import 'sources_test.dart' as sources;
import 'text_layer_test.dart' as text_layer;

void main() {
  group('password', password.main);
  group('layout', layout.main);
  group('paging', paging.main);
  group('sources', sources.main);
  group('text layer', text_layer.main);
}
