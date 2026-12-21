---
title: Passwords
description: Open encrypted PDFs, prompt for a password and retry without rebuilding the viewer.
---

Pass the password up front with `password` when you already know it. When you do not,
`onPasswordRequired` tells you that the document is encrypted, either because no password was
supplied (`PDFPasswordFailure.missing`) or because the one you supplied did not open it
(`PDFPasswordFailure.incorrect`), so you can prompt the user and try again
([#274](https://github.com/endigo/flutter_pdfview/issues/274)):

```dart
PDFViewController? _controller;

PDFView(
  source: source,
  onViewCreated: (PDFViewController controller) => _controller = controller,
  onPasswordRequired: (PDFPasswordFailure failure) async {
    final String? entered = await showPasswordDialog(
      context,
      retry: failure == PDFPasswordFailure.incorrect,
    );
    if (entered != null) await _controller?.unlock(entered);
  },
)
```

`unlock` reopens the document inside the existing view and returns whether it opened. Each
wrong password calls `onPasswordRequired` again with `incorrect`, so the reader can retry as
often as needed, even with the same password twice. Rebuilding with a new `password` also
reopens the document in place, but only when the value changes. `onError` still fires alongside `onPasswordRequired`, so viewers written
before this callback existed keep working.

:::caution[Android 9 and 10]
The default Android engine opens protected files on Android 15, or Android 11+ with the PDF
system update. On other devices `onError` explains why it cannot open them. The
[Rust and PDFium engines](/platforms/android/) open them everywhere.
:::
