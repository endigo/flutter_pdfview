---
title: Migrating from 1.x
description: What changes when you move an app from flutter_pdfview 1.x to 2.x.
---

1. **Flutter, Dart and Android requirements.** 2.x requires Flutter 3.44.0, Dart 3.12.0,
   AGP 8.9.1, `compileSdk 36`, `compileSdkExtension 19` and `minSdkVersion 28`
   ([Platform setup](/start/installation/#platform-setup)). To support
   Android 7.0+, add [`flutter_pdfview_android_rust`](/platforms/android/) instead. The 1.x engine is
   [deprecated](/platforms/android/#moving-from-the-pdfium-package), and only needed for Android 5 and 6.
2. **Pages follow your theme.** `colorMode` defaults to `PdfColorMode.system`, so a dark app
   theme now shows dark pages. Pass `colorMode: PdfColorMode.light` for the 1.x look.
   `system` reads the `Theme` from `package:material_ui`. An app still on
   `package:flutter/material.dart` gets the platform brightness instead, so pass `light` or
   `dark` from your own theme there ([Color mode](/guides/appearance/#color-mode)). Replace
   `nightMode: true` with `colorMode: PdfColorMode.dark` and remove any `nightMode: false`.
3. **iOS applies settings changed on rebuild**: `enableSwipe`, `pageFling`, `colorMode`,
   `backgroundColor`, `password`, zoom limits, `pageAlignment` and `preventLinkNavigation`.
   1.x ignored them on iOS.
4. **Android's default engine scrolls vertically only.** `swipeHorizontal`, `pageFling` and
   `pageSnap` need an [opt-in engine](/platforms/android/), as do the PDFium quality settings.
5. **iOS 13** is the minimum.
6. **`fitEachPage` was removed.** Delete the argument and any reads of the property.
7. **Optional:** replace copy-the-asset-to-a-file code with `PdfSource.asset(...)`, and
   hand-rolled downloads with [`PdfSource.network(...)`](/guides/downloads/).

The [CHANGELOG](https://github.com/endigo/flutter_pdfview/blob/main/packages/flutter_pdfview/CHANGELOG.md) lists every change.
