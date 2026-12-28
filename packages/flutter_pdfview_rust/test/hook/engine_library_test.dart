@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_pdfview_rust/src/hook/engine_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks/hooks.dart';

void main() {
  const String target = 'x86_64-unknown-linux-gnu';
  final List<int> library = utf8.encode('a shared library');
  late Directory temp;
  late HttpServer server;
  late List<String> requests;
  late List<int> served;
  late int status;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('engine_library_test');
    requests = <String>[];
    served = library;
    status = HttpStatus.ok;
    // flutter_test replaces HttpClient with one that answers 400.
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((HttpRequest request) async {
      requests.add(request.uri.path);
      request.response.statusCode = status;
      request.response.add(served);
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await temp.delete(recursive: true);
  });

  Future<File> download({Map<String, String>? checksums}) async {
    final File manifest = File('${temp.path}/prebuilt.json');
    await manifest.writeAsString(
      jsonEncode(<String, Object>{
        'release': 'engine-v1',
        'sha256': checksums ?? <String, String>{target: sha256.convert(library).toString()},
      }),
    );
    return downloadPrebuilt(
      manifest: manifest,
      target: target,
      os: OS.linux,
      cache: Directory('${temp.path}/cache/'),
      output: BuildOutputBuilder(),
      baseUrl: 'http://127.0.0.1:${server.port}',
    );
  }

  Matcher failsWith(String text) =>
      throwsA(isA<StateError>().having((StateError e) => e.message, 'message', contains(text)));

  test('a verified library is downloaded once', () async {
    final File first = await download();
    expect(await first.readAsBytes(), library);
    expect(first.path, endsWith('libflutter_pdfview_engine.so'));
    expect((await download()).path, first.path);
    expect(requests, <String>['/engine-v1/flutter_pdfview_engine-$target.so']);
  });

  test('a library with the wrong checksum is refused and not kept', () async {
    served = utf8.encode('something else');
    await expectLater(download(), failsWith('does not match its published checksum'));
    expect(Directory('${temp.path}/cache').existsSync(), isFalse);
  });

  test('a cached library that was altered is downloaded again', () async {
    final File first = await download();
    await first.writeAsString('tampered');
    expect(await (await download()).readAsBytes(), library);
    expect(requests, hasLength(2));
  });

  test('a failed download says how to build from source', () async {
    status = HttpStatus.notFound;
    await expectLater(download(), failsWith('build_from_source: true'));
  });

  test('a target without a prebuilt library says so', () async {
    await expectLater(download(checksums: <String, String>{}), failsWith('no prebuilt engine'));
    expect(requests, isEmpty);
  });

  test('every desktop system has a library, Windows on Arm included', () {
    expect(rustTarget(OS.windows, Architecture.arm64), 'aarch64-pc-windows-msvc');
    expect(rustTarget(OS.windows, Architecture.x64), 'x86_64-pc-windows-msvc');
    expect(
      prebuiltFileName('aarch64-pc-windows-msvc', OS.windows),
      'flutter_pdfview_engine-aarch64-pc-windows-msvc.dll',
    );
    expect(rustTarget(OS.windows, Architecture.ia32), isNull);
  });

  test('iPhones and simulators have their own libraries', () {
    expect(rustTarget(OS.iOS, Architecture.arm64), 'aarch64-apple-ios');
    expect(rustTarget(OS.iOS, Architecture.arm64, simulator: true), 'aarch64-apple-ios-sim');
    expect(rustTarget(OS.iOS, Architecture.x64, simulator: true), 'x86_64-apple-ios');
    expect(
      prebuiltFileName('aarch64-apple-ios', OS.iOS),
      'flutter_pdfview_engine-aarch64-apple-ios.dylib',
    );
  });

  test('phones get no library', () async {
    for (final OS os in <OS>[OS.android, OS.iOS]) {
      await testCodeBuildHook(
        mainMethod: (List<String> args) => build(args, buildEngineLibrary),
        targetOS: os,
        targetArchitecture: Architecture.arm64,
        check: (_, BuildOutput output) => expect(output.assets.code, isEmpty),
      );
    }
  });

  test('the packages for phones need to know where the engine is', () async {
    for (final (OS os, Future<void> Function(BuildInput, BuildOutputBuilder) hook) in [
      (OS.android, buildAndroidEngineLibrary),
      (OS.iOS, buildIosEngineLibrary),
    ]) {
      await expectLater(
        testCodeBuildHook(
          mainMethod: (List<String> args) => build(args, hook),
          targetOS: os,
          targetArchitecture: Architecture.arm64,
          check: (_, _) {},
        ),
        throwsA(anything),
        reason: '$os',
      );
    }
  });

  test('the Android engine folds identical code and supports 16 KB pages', () async {
    Uri tool(String name) => (File('${temp.path}/$name')..createSync()).uri;
    await testCodeBuildHook(
      mainMethod: (List<String> args) => build(args, (BuildInput input, _) async {
        final Map<String, String> environment = androidCargoEnvironment(
          input.config.code,
          rustTarget(OS.android, Architecture.arm)!,
        );
        expect(
          environment['CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER'],
          File('${temp.path}/clang').uri.toFilePath(),
        );
        expect(
          environment['RUSTFLAGS'],
          allOf(
            contains('--target=armv7a-linux-androideabi24'),
            contains('max-page-size=16384'),
            contains('--pack-dyn-relocs=android,'),
            contains('--icf=all'),
            isNot(contains('force-unwind-tables')),
          ),
        );
        final arm64 = androidCargoEnvironment(
          input.config.code,
          rustTarget(OS.android, Architecture.arm64)!,
        );
        expect(arm64['RUSTFLAGS'], contains('-Cforce-unwind-tables=no'));
        expect(arm64['RUSTFLAGS'], isNot(contains('panic=abort')));
      }),
      targetOS: OS.android,
      targetArchitecture: Architecture.arm,
      targetAndroidNdkApi: 24,
      cCompiler: CCompilerConfig(archiver: tool('ar'), compiler: tool('clang'), linker: tool('ld')),
      check: (_, _) {},
    );
  });
}
