import 'package:flutter_pdfview_rust/hook.dart';
import 'package:hooks/hooks.dart';

void main(List<String> args) async {
  await build(args, buildAndroidEngineLibrary);
}
