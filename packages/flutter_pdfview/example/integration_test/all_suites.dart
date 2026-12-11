import 'package:flutter_test/flutter_test.dart';

import 'password_test.dart' as password;
import 'sources_test.dart' as sources;
import 'text_layer_test.dart' as text_layer;

void main() {
  group('password', password.main);
  group('sources', sources.main);
  group('text layer', text_layer.main);
}
