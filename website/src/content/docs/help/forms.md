---
title: Form fields
description: How AcroForm fields are drawn by each engine, and how to fix PDFs whose fields do not show.
---

flutter_pdfview is a **viewer**, not a form editor: form fields are drawn, but values cannot be
entered or saved.

| Platform | Engine | Form field painting |
|:---------|:-------|:---------------------------------|
| Android  | Android's PDF renderer (default), or PDFium in `flutter_pdfview_android_pdfium` | Widget appearance streams (`/AP`) are painted. Neither regenerates appearances from `/V` and `/DA` the way Adobe Reader does. |
| iOS      | PDFKit | The system renderer, usually more tolerant of incomplete appearances. |
| Web, desktop, `flutter_pdfview_android_rust`, `flutter_pdfview_ios_rust` | Our Rust engine, on hayro | Appearance streams are painted, and missing ones are drawn for text fields, lists, check boxes, radio buttons and push buttons. Signature fields without one stay empty. |

## Fields that do not show on Android

`flutter_pdfview_android_rust` draws most fields whose `/AP` is missing, but not signatures, so try
that engine first.

With the other engines, if a form field's `/AP` entry is missing, empty or **broken**, Android can leave out that field
even when Adobe Reader shows it. A common cause, seen with PDFBox, incremental saves and digital
signing, is an object-number collision: the field's `/AP` reference is later reused for an XRef
stream. The value is still in the file, but the appearance object is no longer valid
([#303](https://github.com/endigo/flutter_pdfview/issues/303)).

Fix it where the PDF is made, for example in Apache PDFBox:

1. After setting values, generate valid appearance streams. Do not leave fields without a usable
   `/AP`.
2. Prefer a full rewrite save. After incremental updates, especially signing, check that each
   field's `/AP` still resolves to a Form XObject.
3. Flatten fields when they need not be interactive (`PDAcroForm.flatten()`), so values become
   normal page content.
4. Optionally set `/NeedAppearances true` on the AcroForm dictionary. Some viewers honor it;
   PDFium generally still needs a real appearance stream.

The plugin does not repair the file itself: that needs a PDF writing library, which is out of scope
for a viewer.
