/// Provides the engine's native library to `hook/build.dart`.
///
/// Runs on the developer's machine while an app is built, never in the app.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';

const String _crate = 'flutter_pdfview_engine';

/// Name of the library that holds the `@Native` bindings.
const String kEngineAssetName = 'src/engine/ffi/bindings.dart';

/// Key under which the hook of this package tells those of the packages for
/// phones where the engine is.
const String _packageRootKey = 'package_root';

/// The Rust target to build for, or null where there is no engine library.
String? rustTarget(OS os, Architecture architecture, {bool simulator = false}) =>
    switch ((os, architecture)) {
      (OS.iOS, Architecture.arm64) => simulator ? 'aarch64-apple-ios-sim' : 'aarch64-apple-ios',
      (OS.iOS, Architecture.x64) => 'x86_64-apple-ios',
      (OS.macOS, Architecture.arm64) => 'aarch64-apple-darwin',
      (OS.macOS, Architecture.x64) => 'x86_64-apple-darwin',
      (OS.windows, Architecture.x64) => 'x86_64-pc-windows-msvc',
      (OS.windows, Architecture.arm64) => 'aarch64-pc-windows-msvc',
      (OS.linux, Architecture.x64) => 'x86_64-unknown-linux-gnu',
      (OS.linux, Architecture.arm64) => 'aarch64-unknown-linux-gnu',
      (OS.android, Architecture.arm64) => 'aarch64-linux-android',
      (OS.android, Architecture.arm) => 'armv7-linux-androideabi',
      (OS.android, Architecture.x64) => 'x86_64-linux-android',
      _ => null,
    };

/// The file name of the library for [target] in a release.
String prebuiltFileName(String target, OS os) =>
    '$_crate-$target.${os.dylibFileName('').split('.').last}';

/// Adds the engine library for a desktop platform to [output].
///
/// Phones get nothing: Android and iOS apps use the viewers in
/// `flutter_pdfview`, unless `flutter_pdfview_android_rust` or
/// `flutter_pdfview_ios_rust` adds the library.
Future<void> buildEngineLibrary(BuildInput input, BuildOutputBuilder output) async {
  if (!input.config.buildCodeAssets) {
    return;
  }
  final OS os = input.config.code.targetOS;
  if (os == OS.android || os == OS.iOS) {
    output.metadata[_packageRootKey] = input.packageRoot.toFilePath();
  } else if (os == OS.macOS || os == OS.windows || os == OS.linux) {
    await _addLibrary(input, output, enginePackage: input.packageRoot, asset: kEngineAssetName);
  }
}

/// Adds the engine library for Android to [output], on behalf of
/// `flutter_pdfview_android_rust`.
Future<void> buildAndroidEngineLibrary(BuildInput input, BuildOutputBuilder output) =>
    _buildPhoneEngineLibrary(input, output, OS.android);

/// Adds the engine library for iOS to [output], on behalf of
/// `flutter_pdfview_ios_rust`.
Future<void> buildIosEngineLibrary(BuildInput input, BuildOutputBuilder output) =>
    _buildPhoneEngineLibrary(input, output, OS.iOS);

Future<void> _buildPhoneEngineLibrary(BuildInput input, BuildOutputBuilder output, OS os) async {
  if (!input.config.buildCodeAssets || input.config.code.targetOS != os) {
    return;
  }
  final Object? root = input.metadata['flutter_pdfview_rust'][_packageRootKey];
  if (root is! String) {
    throw StateError('${input.packageName} needs the build hook of flutter_pdfview_rust.');
  }
  await _addLibrary(input, output, enginePackage: Uri.directory(root), asset: 'engine');
}

Future<void> _addLibrary(
  BuildInput input,
  BuildOutputBuilder output, {
  required Uri enginePackage,
  required String asset,
}) async {
  final CodeConfig code = input.config.code;
  final OS os = code.targetOS;
  final String? target = rustTarget(
    os,
    code.targetArchitecture,
    simulator: os == OS.iOS && code.iOS.targetSdk == IOSSdk.iPhoneSimulator,
  );
  if (target == null) {
    throw UnsupportedError(
      '${input.packageName} does not support ${code.targetArchitecture} on $os yet.',
    );
  }

  final Object? fromSource = input.userDefines['build_from_source'];
  if (fromSource is! bool?) {
    throw FormatException(
      'hooks.user_defines.${input.packageName}.build_from_source must be true or false.',
    );
  }
  final File library = fromSource ?? isRepositoryCheckout(enginePackage)
      ? await _cargoBuild(input, output, target, enginePackage.resolve('rust/'))
      : await downloadPrebuilt(
          package: input.packageName,
          manifest: File.fromUri(enginePackage.resolve('prebuilt.json')),
          target: target,
          os: os,
          cache: Directory.fromUri(input.outputDirectoryShared.resolve('prebuilt/')),
          output: output,
        );
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: asset,
      linkMode: DynamicLoadingBundled(),
      file: library.uri,
    ),
  );
}

/// Whether [packageRoot] is inside the flutter_pdfview repository, where the
/// engine must match the sources next to it.
bool isRepositoryCheckout(Uri packageRoot) {
  final File workspace = File.fromUri(packageRoot.resolve('../../pubspec.yaml'));
  return workspace.existsSync() &&
      workspace.readAsStringSync().contains('name: flutter_pdfview_workspace');
}

Future<File> _cargoBuild(
  BuildInput input,
  BuildOutputBuilder output,
  String target,
  Uri rust,
) async {
  output.dependencies.addAll(<Uri>[
    rust.resolve('Cargo.toml'),
    rust.resolve('Cargo.lock'),
    for (final String directory in <String>['src/', 'vendor/'])
      await for (final FileSystemEntity entity in Directory.fromUri(
        rust.resolve(directory),
      ).list(recursive: true))
        if (entity is File) entity.uri,
  ]);

  final CodeConfig code = input.config.code;
  final Directory targetDir = Directory.fromUri(input.outputDirectoryShared.resolve('cargo/'));
  final String cargo = _findCargo();
  final List<String> arguments = <String>[
    'rustc',
    '--lib',
    '--crate-type=cdylib',
    '--profile=native',
    '--locked',
    '--target=$target',
    '--target-dir=${targetDir.path}',
    '--',
    '-C',
    'llvm-args=--inline-threshold=50',
    if (target == 'aarch64-linux-android') ...<String>[
      // Outlining small instruction sequences costs more in calls and unwind records.
      '-Cllvm-args=--enable-machine-outliner=always',
      '-Cllvm-args=--outliner-benefit-threshold=192',
    ],
  ];
  final ProcessResult result;
  try {
    result = await Process.run(
      cargo,
      arguments,
      workingDirectory: Directory.fromUri(rust).path,
      environment: <String, String>{
        if (code.targetOS == OS.macOS) ...<String, String>{
          'MACOSX_DEPLOYMENT_TARGET':
              '${code.macOS.deploymentVersion.major}.${code.macOS.deploymentVersion.minor}',
        },
        if (code.targetOS == OS.iOS) ...<String, String>{
          'IPHONEOS_DEPLOYMENT_TARGET':
              '${code.iOS.deploymentVersion.major}.${code.iOS.deploymentVersion.minor}',
        },
        // Flutter rewrites the install name to a longer one.
        if (code.targetOS == OS.macOS || code.targetOS == OS.iOS)
          'RUSTFLAGS': '-C link-arg=-Wl,-headerpad_max_install_names -Cforce-unwind-tables=no',
        if (code.targetOS == OS.linux)
          'RUSTFLAGS': '-Cforce-unwind-tables=no ${Platform.environment['RUSTFLAGS'] ?? ''}'
              .trimRight(),
        if (code.targetOS == OS.android) ...androidCargoEnvironment(code, target),
      },
    );
  } on ProcessException catch (error) {
    throw StateError(
      '${input.packageName} builds its engine from source here and needs Rust. '
      'Install it from https://rustup.rs and build again. ($error)',
    );
  }
  if (result.exitCode != 0) {
    throw StateError(
      'Building the flutter_pdfview_rust engine failed. If the target is missing, run '
      '"rustup target add $target".\n${result.stderr}',
    );
  }
  return File.fromUri(
    targetDir.uri.resolve('$target/native/${code.targetOS.dylibFileName(_crate)}'),
  );
}

/// What cargo needs to link with the Android NDK.
Map<String, String> androidCargoEnvironment(CodeConfig code, String target) {
  final Uri? clang = code.cCompiler?.compiler;
  if (clang == null) {
    throw StateError(
      'Building the PDF engine for Android needs the Android NDK. Install it with the SDK Manager '
      'of Android Studio and build again.',
    );
  }
  final String clangTarget = target.replaceFirst('armv7-', 'armv7a-');
  return <String, String>{
    'CARGO_TARGET_${target.toUpperCase().replaceAll('-', '_')}_LINKER': clang.toFilePath(),
    'RUSTFLAGS': <String>[
      '-C link-arg=--target=$clangTarget${code.android.targetNdkApi}',
      // Android 15 devices may have memory pages of 16 KB.
      '-C link-arg=-Wl,-z,max-page-size=16384,--pack-dyn-relocs=android,--icf=all',
      // Keep the tables needed for panic unwinding, without forcing them on every function.
      if (target == 'aarch64-linux-android') '-Cforce-unwind-tables=no',
    ].join(' '),
  };
}

/// IDEs start builds without the shell's PATH, so look where rustup installs.
String _findCargo() {
  final String name = Platform.isWindows ? 'cargo.exe' : 'cargo';
  final String? home = Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  final String installed = '$home/.cargo/bin/$name';
  return home != null && File(installed).existsSync() ? installed : name;
}

/// Downloads the library that [manifest] lists for [target] into [cache].
///
/// The file must match the checksum published with this package; anything else
/// stops the build, because the library ends up inside the app.
Future<File> downloadPrebuilt({
  required File manifest,
  required String target,
  required OS os,
  required Directory cache,
  required BuildOutputBuilder output,
  String package = 'flutter_pdfview_rust',
  String baseUrl = 'https://github.com/endigo/flutter_pdfview/releases/download',
}) async {
  output.dependencies.add(manifest.uri);
  final String fromSource =
      'To build the engine yourself instead, install Rust (https://rustup.rs) and add this to the '
      "pubspec.yaml of your app (or of your pub workspace's root):\n"
      '  hooks:\n'
      '    user_defines:\n'
      '      $package:\n'
      '        build_from_source: true';

  final Map<String, Object?> json =
      jsonDecode(await manifest.readAsString()) as Map<String, Object?>;
  final Object? expected = (json['sha256']! as Map<String, Object?>)[target];
  if (expected is! String) {
    throw StateError('$package has no prebuilt engine for $target. $fromSource');
  }

  final File library = File.fromUri(cache.uri.resolve('$expected/${os.dylibFileName(_crate)}'));
  if (library.existsSync() && _sha256(await library.readAsBytes()) == expected) {
    return library;
  }

  final Uri url = Uri.parse('$baseUrl/${json['release']}/${prebuiltFileName(target, os)}');
  final List<int> bytes;
  try {
    bytes = await _get(url);
  } on IOException catch (error) {
    throw StateError(
      'Could not download the $package engine from $url: $error\n'
      'Check the network connection and build again. $fromSource',
    );
  }
  final String actual = _sha256(bytes);
  if (actual != expected) {
    throw StateError(
      'The $package engine downloaded from $url does not match its published '
      'checksum, so it was not used.\n  expected $expected\n  received $actual\n$fromSource',
    );
  }
  // Renamed into place, so that an interrupted or parallel build never leaves
  // half a library behind.
  await library.parent.create(recursive: true);
  final File partial = File('${library.path}.$pid');
  await partial.writeAsBytes(bytes, flush: true);
  return partial.rename(library.path);
}

String _sha256(List<int> bytes) => sha256.convert(bytes).toString();

Future<List<int>> _get(Uri url) async {
  final HttpClient client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  try {
    final HttpClientResponse response = await (await client.getUrl(url)).close();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('HTTP ${response.statusCode}', uri: url);
    }
    final BytesBuilder bytes = BytesBuilder(copy: false);
    await response.timeout(const Duration(minutes: 2)).forEach(bytes.add);
    return bytes.takeBytes();
  } on TimeoutException {
    throw HttpException('The download stalled', uri: url);
  } finally {
    client.close(force: true);
  }
}
