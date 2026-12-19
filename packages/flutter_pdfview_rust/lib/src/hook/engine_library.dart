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

/// The Rust target to build for, or null where the package adds nothing.
///
/// Android and iOS use their own viewers in `flutter_pdfview`, and the web
/// uses the WebAssembly module.
String? rustTarget(OS os, Architecture architecture) => switch ((os, architecture)) {
  (OS.macOS, Architecture.arm64) => 'aarch64-apple-darwin',
  (OS.macOS, Architecture.x64) => 'x86_64-apple-darwin',
  (OS.windows, Architecture.x64) => 'x86_64-pc-windows-msvc',
  (OS.linux, Architecture.x64) => 'x86_64-unknown-linux-gnu',
  (OS.linux, Architecture.arm64) => 'aarch64-unknown-linux-gnu',
  _ => null,
};

/// The file name of the library for [target] in a release.
String prebuiltFileName(String target, OS os) =>
    '$_crate-$target.${os.dylibFileName('').split('.').last}';

/// Adds the engine library for the target platform to [output].
Future<void> buildEngineLibrary(BuildInput input, BuildOutputBuilder output) async {
  if (!input.config.buildCodeAssets) {
    return;
  }
  final CodeConfig code = input.config.code;
  final OS os = code.targetOS;
  final String? target = rustTarget(os, code.targetArchitecture);
  if (target == null) {
    if (os == OS.macOS || os == OS.windows || os == OS.linux) {
      throw UnsupportedError(
        'flutter_pdfview_rust does not support ${code.targetArchitecture} on $os yet.',
      );
    }
    return;
  }

  final Object? fromSource = input.userDefines['build_from_source'];
  if (fromSource is! bool?) {
    throw const FormatException(
      'hooks.user_defines.flutter_pdfview_rust.build_from_source must be true or false.',
    );
  }
  final File library = fromSource ?? isRepositoryCheckout(input.packageRoot)
      ? await _cargoBuild(input, output, target)
      : await downloadPrebuilt(
          manifest: File.fromUri(input.packageRoot.resolve('prebuilt.json')),
          target: target,
          os: os,
          cache: Directory.fromUri(input.outputDirectoryShared.resolve('prebuilt/')),
          output: output,
        );
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: kEngineAssetName,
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

Future<File> _cargoBuild(BuildInput input, BuildOutputBuilder output, String target) async {
  final Uri rust = input.packageRoot.resolve('rust/');
  output.dependencies.addAll(<Uri>[
    rust.resolve('Cargo.toml'),
    rust.resolve('Cargo.lock'),
    await for (final FileSystemEntity entity in Directory.fromUri(
      rust.resolve('src/'),
    ).list(recursive: true))
      if (entity is File) entity.uri,
  ]);

  final CodeConfig code = input.config.code;
  final Directory targetDir = Directory.fromUri(input.outputDirectoryShared.resolve('cargo/'));
  final String cargo = _findCargo();
  final List<String> arguments = <String>[
    'build',
    '--release',
    '--locked',
    '--target=$target',
    '--target-dir=${targetDir.path}',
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
          // Flutter rewrites the install name to a longer one.
          'RUSTFLAGS': '-C link-arg=-Wl,-headerpad_max_install_names',
        },
      },
    );
  } on ProcessException catch (error) {
    throw StateError(
      'flutter_pdfview_rust builds its engine from source here and needs Rust. '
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
    targetDir.uri.resolve('$target/release/${code.targetOS.dylibFileName(_crate)}'),
  );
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
  String baseUrl = 'https://github.com/endigo/flutter_pdfview/releases/download',
}) async {
  output.dependencies.add(manifest.uri);
  const String fromSource =
      'To build the engine yourself instead, install Rust (https://rustup.rs) and add this to the '
      "pubspec.yaml of your app (or of your pub workspace's root):\n"
      '  hooks:\n'
      '    user_defines:\n'
      '      flutter_pdfview_rust:\n'
      '        build_from_source: true';

  final Map<String, Object?> json =
      jsonDecode(await manifest.readAsString()) as Map<String, Object?>;
  final Object? expected = (json['sha256']! as Map<String, Object?>)[target];
  if (expected is! String) {
    throw StateError('flutter_pdfview_rust has no prebuilt engine for $target. $fromSource');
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
      'Could not download the flutter_pdfview_rust engine from $url: $error\n'
      'Check the network connection and build again. $fromSource',
    );
  }
  final String actual = _sha256(bytes);
  if (actual != expected) {
    throw StateError(
      'The flutter_pdfview_rust engine downloaded from $url does not match its published '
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
