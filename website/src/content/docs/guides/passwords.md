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
PDFView(
  source: source,
  password: _password,
  onPasswordRequired: (PDFPasswordFailure failure) async {
    final String? entered = await showPasswordDialog(
      context,
      retry: failure == PDFPasswordFailure.incorrect,
    );
    if (entered != null) {
      // Either rebuild with the new password ...
      setState(() => _password = entered);
      // ... or hand it straight to the controller:
      // await controller.unlock(entered);
    }
  },
)
```

Both routes reopen the document inside the existing view, so a wrong password can be retried
as often as needed. `onError` still fires alongside `onPasswordRequired`, so viewers written
before this callback existed keep working.

:::caution[Android 9 and 10]
The default Android engine opens protected files on Android 15, or Android 11+ with the PDF
system update. On other devices `onError` explains why it cannot open them. The
[Rust and PDFium engines](/platforms/android/) open them everywhere.
:::
