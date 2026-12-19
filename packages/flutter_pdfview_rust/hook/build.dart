import 'package:flutter_pdfview_rust/src/build/engine_library.dart';
import 'package:hooks/hooks.dart';

void main(List<String> args) async {
  await build(args, buildEngineLibrary);
}
