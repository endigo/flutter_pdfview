import 'package:flutter/foundation.dart';

/// Whether the app runs on Android or iOS, outside a browser.
bool get isPhone =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);
