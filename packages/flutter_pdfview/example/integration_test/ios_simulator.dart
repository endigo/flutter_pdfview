import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'all_suites.dart';

// The standalone flutter_test reporter normally goes to Apple's unified log.
// Send it to simctl --console and wait for both the binding and the reporter.
void main() {
  runZonedGuarded(
    () {
      if (!Platform.isIOS || !kDebugMode) throw StateError('Expected a debug iOS app');
      final String shard = File('${Directory.systemTemp.path}/pdfview-shard').readAsStringSync();
      final IntegrationTestWidgetsFlutterBinding binding =
          IntegrationTestWidgetsFlutterBinding.ensureInitialized();
      // iOS enables semantics in viewDidAppear. Starting before then makes
      // the first test look as if it leaked the simulator's semantics handle.
      setUpAll(() async {
        final Stopwatch time = Stopwatch()..start();
        while (!binding.platformDispatcher.semanticsEnabled) {
          if (time.elapsed.inSeconds >= 30) fail('iOS never enabled semantics');
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      runSuites(shard);
    },
    (Object error, StackTrace trace) {
      stderr.writeln('Uncaught error: $error\n$trace');
      exit(1);
    },
    zoneSpecification: ZoneSpecification(
      print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
        stdout.writeln(line);
        if (line.endsWith(': All tests passed!')) {
          unawaited(_finish());
        } else if (line.endsWith(': Some tests failed.') || line.endsWith(': All tests skipped.')) {
          exit(1);
        }
      },
    ),
  );
}

Future<void> _finish() async {
  final bool passed = await IntegrationTestWidgetsFlutterBinding.instance.allTestsPassed.future;
  if (passed) {
    stdout.writeln('Integration binding passed: ${const String.fromEnvironment('PDFVIEW_ENGINE')}');
  }
  await stdout.flush();
  // simctl drops the output it has not read when the app ends.
  await Future<void>.delayed(const Duration(seconds: 3));
  exit(passed ? 0 : 1);
}
