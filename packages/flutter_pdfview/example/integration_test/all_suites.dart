import 'package:flutter_test/flutter_test.dart';

import 'annotation_test.dart' as annotation;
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

void main() {
  group('annotation', annotation.main);
  group('password', password.main);
  group('layout', layout.main);
  group('outline', outline.main);
  group('page places on iOS', page_places_ios.main);
  group('page tap', page_tap.main);
  group('page text', page_text.main);
  group('paging', paging.main);
  group('pdf document', pdf_document.main);
  group('progressive', progressive.main);
  group('sources', sources.main);
  group('text layer', text_layer.main);
  group('zoom', zoom.main);
}
