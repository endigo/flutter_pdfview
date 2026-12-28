// End-to-end coverage for password-protected documents, driving the real native
// viewers: PDFKit on iOS, and androidx.pdf (or the opt-in PDFium package) on Android.
//
//   cd example && flutter test integration_test/password_test.dart
//
// The fixture is encrypted with the standard security handler; see
// scripts/make_protected_pdf.py for its passwords.
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

import 'viewer_frames.dart';

const String userPassword = 'hunter2';
const String ownerPassword = '0wn3r-s3cret';
const int protectedPageCount = 2;

/// Whether this device's engine can open a document with a password. CI sets
/// it per emulator: androidx.pdf needs Android 15, or Android 11+ with the PDF
/// system update; elsewhere it reports an explanatory error instead.
const bool canOpenWithPassword = bool.fromEnvironment(
  'PDFVIEW_EXPECT_PASSWORD_OPEN',
  defaultValue: true,
);

/// Everything the widget reported back, so tests assert on callbacks, not pixels.
class Reported {
  final List<PDFPasswordFailure> passwordFailures = <PDFPasswordFailure>[];
  final List<String> errors = <String>[];
  int? renderedPages;
  int? loadedPages;
  PDFViewController? controller;

  bool get didRender => renderedPages != null;

  void clear() {
    passwordFailures.clear();
    errors.clear();
    renderedPages = null;
    loadedPages = null;
  }
}

Future<File> copyAsset(String asset, String fileName) async {
  final Directory dir = await getApplicationDocumentsDirectory();
  final File file = File('${dir.path}/$fileName');
  final ByteData data = await rootBundle.load(asset);
  await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
  return file;
}

/// Pumps until [condition] holds, giving the native viewer real time to load.
/// Returns whether it ever held, so a failure names the expectation.
Future<bool> waitFor(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = viewerTimeout,
}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (condition()) {
      return true;
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
  return condition();
}

/// Keeps pumping for [duration] so late callbacks can still arrive.
Future<void> settleFor(
  WidgetTester tester, [
  Duration duration = const Duration(seconds: 3),
]) async {
  final DateTime deadline = DateTime.now().add(duration);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Runs a platform-channel call in real async time so a native reply that
/// needs a real event-loop turn cannot stall inside the fake-async test zone.
Future<T> onPlatform<T>(WidgetTester tester, Future<T> Function() call) async {
  late T value;
  await tester.runAsync(() async {
    value = await call();
  });
  return value;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late String protectedPath;
  late String plainPath;
  late Uint8List protectedBytes;

  setUpAll(() async {
    final File protectedFile = await copyAsset('assets/demo-protected.pdf', 'demo-protected.pdf');
    protectedPath = protectedFile.path;
    protectedBytes = await protectedFile.readAsBytes();
    plainPath = (await copyAsset('assets/demo.pdf', 'demo-plain.pdf')).path;
  });

  /// Mounts a [PDFView] and returns the callbacks it reported. Passing [into]
  /// re-mounts with a different password, the declarative half of the API.
  Future<Reported> pumpViewer(
    WidgetTester tester, {
    String? filePath,
    Uint8List? pdfData,
    String? password,
    Reported? into,
  }) async {
    final Reported reported = into ?? Reported();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PDFView(
            filePath: filePath,
            pdfData: pdfData,
            password: password,
            onViewCreated: (PDFViewController controller) {
              reported.controller = controller;
            },
            onPasswordRequired: (PDFPasswordFailure failure) {
              reported.passwordFailures.add(failure);
            },
            onError: (dynamic error) {
              reported.errors.add(error.toString());
            },
            onRender: (int? pages) {
              reported.renderedPages = pages;
            },
            onLoadComplete: (int? pages) {
              reported.loadedPages = pages;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    return reported;
  }

  /// Tears the platform view down between tests so native resources are freed.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 500));
  }

  group('locked document', () {
    testWidgets('reports a missing password when none is supplied', (WidgetTester tester) async {
      final Reported reported = await pumpViewer(tester, filePath: protectedPath);

      expect(
        await waitFor(tester, () => reported.passwordFailures.isNotEmpty),
        isTrue,
        reason: 'an encrypted document must ask for a password instead of staying blank',
      );
      expect(reported.passwordFailures.first, PDFPasswordFailure.missing);
      // onError still fires, so viewers written before this callback work.
      expect(
        await waitFor(tester, () => reported.errors.isNotEmpty),
        isTrue,
        reason: 'onError must keep firing alongside onPasswordRequired',
      );
      expect(reported.didRender, isFalse);

      final PDFViewController controller = reported.controller!;
      if (await onPlatform(tester, controller.isPagePositionSupported)) {
        const PdfPagePosition corner = PdfPagePosition(pageIndex: 0, position: Offset.zero);
        expect(await onPlatform(tester, () => controller.pageToView(corner)), isNull);
        final Offset middle = tester.getSize(find.byType(PDFView)).center(Offset.zero);
        expect(await onPlatform(tester, () => controller.viewToPage(middle)), isNull);
      }

      await unmount(tester);
    });

    testWidgets('reports an incorrect password when a wrong one is supplied', (
      WidgetTester tester,
    ) async {
      final Reported reported = await pumpViewer(
        tester,
        filePath: protectedPath,
        password: 'not-the-password',
      );

      expect(await waitFor(tester, () => reported.passwordFailures.isNotEmpty), isTrue);
      expect(reported.passwordFailures.first, PDFPasswordFailure.incorrect);
      expect(reported.didRender, isFalse);

      await unmount(tester);
    }, skip: !canOpenWithPassword);

    testWidgets('renders when the user password is supplied up front', (WidgetTester tester) async {
      final Reported reported = await pumpViewer(
        tester,
        filePath: protectedPath,
        password: userPassword,
      );

      expect(
        await waitFor(tester, () => reported.didRender),
        isTrue,
        reason: 'the correct password must open the document',
      );
      expect(reported.renderedPages, protectedPageCount);
      expect(await waitFor(tester, () => reported.loadedPages != null), isTrue);
      expect(reported.passwordFailures, isEmpty);
      expect(await onPlatform(tester, reported.controller!.getPageCount), protectedPageCount);

      await unmount(tester);
    }, skip: !canOpenWithPassword);

    testWidgets('accepts the owner password too', (WidgetTester tester) async {
      final Reported reported = await pumpViewer(
        tester,
        filePath: protectedPath,
        password: ownerPassword,
      );

      expect(await waitFor(tester, () => reported.didRender), isTrue);
      expect(reported.renderedPages, protectedPageCount);
      expect(reported.passwordFailures, isEmpty);

      await unmount(tester);
    }, skip: !canOpenWithPassword);

    testWidgets('opens an encrypted document loaded from bytes', (WidgetTester tester) async {
      final Reported reported = await pumpViewer(
        tester,
        pdfData: protectedBytes,
        password: userPassword,
      );

      expect(
        await waitFor(tester, () => reported.didRender),
        isTrue,
        reason: 'pdfData must honour the password like filePath does',
      );
      expect(reported.renderedPages, protectedPageCount);

      await unmount(tester);
    }, skip: !canOpenWithPassword);
  });

  testWidgets('explains that this device cannot open protected documents', (
    WidgetTester tester,
  ) async {
    final Reported reported = await pumpViewer(
      tester,
      filePath: protectedPath,
      password: userPassword,
    );

    expect(
      await waitFor(tester, () => reported.errors.any((String e) => e.contains('Android 15'))),
      isTrue,
      reason: 'the error must say what the device is missing',
    );
    // Another password cannot help, so the app is not asked for one.
    expect(reported.passwordFailures, isEmpty);
    expect(reported.didRender, isFalse);

    await unmount(tester);
  }, skip: canOpenWithPassword);

  group('unlocking after the prompt', () {
    testWidgets('controller.unlock opens the document without remounting', (
      WidgetTester tester,
    ) async {
      final Reported reported = await pumpViewer(tester, filePath: protectedPath);
      expect(await waitFor(tester, () => reported.passwordFailures.isNotEmpty), isTrue);

      final PDFViewController controller = reported.controller!;
      reported.clear();

      // The user types the right password into the app's own prompt.
      late bool unlocked;
      await tester.runAsync(() async {
        unlocked = await controller.unlock(userPassword);
      });

      expect(unlocked, isTrue, reason: 'unlock must report that the document opened');
      expect(await waitFor(tester, () => reported.didRender), isTrue);
      expect(reported.renderedPages, protectedPageCount);
      expect(reported.passwordFailures, isEmpty);
      expect(await onPlatform(tester, controller.getPageCount), protectedPageCount);
      expect(
        identical(controller, reported.controller),
        isTrue,
        reason: 'the platform view must survive the unlock',
      );

      await unmount(tester);
    }, skip: !canOpenWithPassword);

    testWidgets('a wrong unlock is rejected and can be retried', (WidgetTester tester) async {
      final Reported reported = await pumpViewer(tester, filePath: protectedPath);
      expect(await waitFor(tester, () => reported.passwordFailures.isNotEmpty), isTrue);

      final PDFViewController controller = reported.controller!;
      reported.clear();

      late bool firstAttempt;
      await tester.runAsync(() async {
        firstAttempt = await controller.unlock('still-wrong');
      });
      expect(firstAttempt, isFalse);
      expect(await waitFor(tester, () => reported.passwordFailures.isNotEmpty), isTrue);
      expect(reported.passwordFailures.last, PDFPasswordFailure.incorrect);
      expect(reported.didRender, isFalse);

      reported.clear();
      late bool secondAttempt;
      await tester.runAsync(() async {
        secondAttempt = await controller.unlock(userPassword);
      });

      expect(secondAttempt, isTrue, reason: 'a failed attempt must not poison later ones');
      expect(await waitFor(tester, () => reported.didRender), isTrue);
      expect(reported.renderedPages, protectedPageCount);

      await unmount(tester);
    }, skip: !canOpenWithPassword);

    testWidgets('rebuilding with the password opens the document in place', (
      WidgetTester tester,
    ) async {
      final Reported reported = await pumpViewer(tester, filePath: protectedPath);
      expect(await waitFor(tester, () => reported.passwordFailures.isNotEmpty), isTrue);

      final PDFViewController controller = reported.controller!;
      reported.clear();

      await pumpViewer(tester, filePath: protectedPath, password: userPassword, into: reported);

      expect(
        await waitFor(tester, () => reported.didRender),
        isTrue,
        reason: 'a rebuild with the new password must reopen the document',
      );
      expect(reported.renderedPages, protectedPageCount);
      expect(
        identical(controller, reported.controller),
        isTrue,
        reason: 'only the password changed, so the platform view must be reused',
      );

      await unmount(tester);
    }, skip: !canOpenWithPassword);

    testWidgets('navigation works on a document opened by unlock', (WidgetTester tester) async {
      final Reported reported = await pumpViewer(tester, filePath: protectedPath);
      expect(await waitFor(tester, () => reported.passwordFailures.isNotEmpty), isTrue);

      final PDFViewController controller = reported.controller!;
      await tester.runAsync(() async {
        expect(await controller.unlock(userPassword), isTrue);
      });
      expect(await waitFor(tester, () => reported.didRender), isTrue);

      await tester.runAsync(() async {
        expect(await controller.setPage(1), isTrue);
      });
      await settleFor(tester, const Duration(seconds: 1));
      expect(await onPlatform(tester, controller.getCurrentPage), 1);

      await unmount(tester);
    }, skip: !canOpenWithPassword);
  });

  group('documents that are not encrypted', () {
    testWidgets('never ask for a password', (WidgetTester tester) async {
      final Reported reported = await pumpViewer(tester, filePath: plainPath);

      expect(await waitFor(tester, () => reported.didRender), isTrue);
      await settleFor(tester);
      expect(reported.passwordFailures, isEmpty);
      expect(reported.errors, isEmpty);

      await unmount(tester);
    });

    testWidgets('still reload when unlock is called on them', (WidgetTester tester) async {
      final Reported reported = await pumpViewer(tester, filePath: plainPath);
      expect(await waitFor(tester, () => reported.didRender), isTrue);
      final int? pages = reported.renderedPages;
      final PDFViewController controller = reported.controller!;
      reported.clear();

      await tester.runAsync(() async {
        expect(await controller.unlock('ignored'), isTrue);
      });

      expect(await waitFor(tester, () => reported.didRender), isTrue);
      expect(reported.renderedPages, pages);
      expect(reported.passwordFailures, isEmpty);

      await unmount(tester);
    });
  });
}
