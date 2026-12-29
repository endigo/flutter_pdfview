@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_pdfview_platform_interface/flutter_pdfview_platform_interface.dart'
    show PdfFont, PdfFonts, PdfOutlineEntry, PdfScript, kPdfSepiaPaper;
import 'package:flutter_pdfview_rust/src/document/document_fonts.dart';
import 'package:flutter_pdfview_rust/src/engine/engine.dart';
import 'package:flutter_pdfview_rust/src/engine/engine_factory.dart';
import 'package:flutter_pdfview_rust/src/engine/outline_codec.dart';
import 'package:flutter_pdfview_rust/src/engine/web/abi_codec.dart';
import 'package:flutter_pdfview_rust/src/engine/web/web_pdf_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

// Small real fixtures copied from packages/flutter_pdfview/example/assets/ so
// this browser test is self-contained without exposing test PDFs as package
// assets.
final Uint8List _demoTextPdf = base64Decode(
  'JVBERi0xLjQKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2Jq'
  'CjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFs0IDAgUiA2IDAgUiA4IDAgUl0gL0NvdW50'
  'IDMgPj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL0ZvbnQgL1N1YnR5cGUgL1R5cGUxIC9CYXNl'
  'Rm9udCAvSGVsdmV0aWNhID4+CmVuZG9iago0IDAgb2JqCjw8IC9UeXBlIC9QYWdlIC9QYXJlbnQg'
  'MiAwIFIgL01lZGlhQm94IFswIDAgNjEyIDc5Ml0gL1Jlc291cmNlcyA8PCAvRm9udCA8PCAvRjEg'
  'MyAwIFIgPj4gPj4gL0NvbnRlbnRzIDUgMCBSID4+CmVuZG9iago1IDAgb2JqCjw8IC9MZW5ndGgg'
  'NTggPj4Kc3RyZWFtCkJUCi9GMSAyNCBUZgo3MiA3MjAgVGQKMjggVEwKKEFscGhhIHNlYXJjaGFi'
  'bGUgQmV0YSkgVGoKRVQKZW5kc3RyZWFtCmVuZG9iago2IDAgb2JqCjw8IC9UeXBlIC9QYWdlIC9Q'
  'YXJlbnQgMiAwIFIgL01lZGlhQm94IFswIDAgNjEyIDc5Ml0gL1Jlc291cmNlcyA8PCAvRm9udCA8'
  'PCAvRjEgMyAwIFIgPj4gPj4gL0NvbnRlbnRzIDcgMCBSID4+CmVuZG9iago3IDAgb2JqCjw8IC9M'
  'ZW5ndGggNDggPj4Kc3RyZWFtCkJUCi9GMSAyNCBUZgo3MiA3MjAgVGQKMjggVEwKKEdhbW1hIERl'
  'bHRhKSBUagpFVAplbmRzdHJlYW0KZW5kb2JqCjggMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVu'
  'dCAyIDAgUiAvTWVkaWFCb3ggWzAgMCA2MTIgNzkyXSAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9G'
  'MSAzIDAgUiA+PiA+PiAvQ29udGVudHMgOSAwIFIgPj4KZW5kb2JqCjkgMCBvYmoKPDwgL0xlbmd0'
  'aCA4MCA+PgpzdHJlYW0KQlQKL0YxIDI0IFRmCjcyIDcyMCBUZAoyOCBUTAooc2VhcmNoYWJsZSBF'
  'cHNpbG9uKSBUagpUKgooc2VhcmNoYWJsZSBhZ2FpbikgVGoKRVQKZW5kc3RyZWFtCmVuZG9iagp4'
  'cmVmCjAgMTAKMDAwMDAwMDAwMCA2NTUzNSBmIAowMDAwMDAwMDA5IDAwMDAwIG4gCjAwMDAwMDAw'
  'NTggMDAwMDAgbiAKMDAwMDAwMDEyNyAwMDAwMCBuIAowMDAwMDAwMTk3IDAwMDAwIG4gCjAwMDAw'
  'MDAzMjMgMDAwMDAgbiAKMDAwMDAwMDQzMSAwMDAwMCBuIAowMDAwMDAwNTU3IDAwMDAwIG4gCjAw'
  'MDAwMDA2NTUgMDAwMDAgbiAKMDAwMDAwMDc4MSAwMDAwMCBuIAp0cmFpbGVyCjw8IC9TaXplIDEw'
  'IC9Sb290IDEgMCBSID4+CnN0YXJ0eHJlZgo5MTEKJSVFT0YK',
);

final Uint8List _demoProtectedPdf = base64Decode(
  'JVBERi0xLjQKJeLjz9MKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4K'
  'ZW5kb2JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFszIDAgUiA2IDAgUl0gL0NvdW50'
  'IDIgPj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFC'
  'b3ggWzAgMCA2MTIgNzkyXSAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9GMSA1IDAgUiA+PiA+PiAv'
  'Q29udGVudHMgNCAwIFIgPj4KZW5kb2JqCjQgMCBvYmoKPDwgL0xlbmd0aCA0OCA+PgpzdHJlYW0K'
  '4CsHLd69KW4g0jptSpUCBBFD4+DgOCdDWmYsI2Xx48LP5/y1eaY6QYjAr1Io0FWHCmVuZHN0cmVh'
  'bQplbmRvYmoKNSAwIG9iago8PCAvVHlwZSAvRm9udCAvU3VidHlwZSAvVHlwZTEgL0Jhc2VGb250'
  'IC9IZWx2ZXRpY2EgPj4KZW5kb2JqCjYgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAg'
  'UiAvTWVkaWFCb3ggWzAgMCA2MTIgNzkyXSAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9GMSA1IDAg'
  'UiA+PiA+PiAvQ29udGVudHMgNyAwIFIgPj4KZW5kb2JqCjcgMCBvYmoKPDwgL0xlbmd0aCA0OCA+'
  'PgpzdHJlYW0KC2H6wC3i2Cc0urrbx8MHj79jFJKozlIQo+VxkZ0Hmo7Ja7mlPYQ3pwEGUzAENnZv'
  'CmVuZHN0cmVhbQplbmRvYmoKOCAwIG9iago8PCAvRmlsdGVyIC9TdGFuZGFyZCAvViAxIC9SIDIg'
  'L08gKD4LXCl8AP7t1hieC3njrKkmB6i+n+c8YtN23iq7eADzrikgL1UgKMEhaOU1I83DtU92/ZPY'
  'nurn7214P0jSnRs69YzfNQcsKSAvUCAtMSA+PgplbmRvYmoKeHJlZgowIDkKMDAwMDAwMDAwMCA2'
  'NTUzNSBmIAowMDAwMDAwMDE1IDAwMDAwIG4gCjAwMDAwMDAwNjQgMDAwMDAgbiAKMDAwMDAwMDEy'
  'NyAwMDAwMCBuIAowMDAwMDAwMjUzIDAwMDAwIG4gCjAwMDAwMDAzNTEgMDAwMDAgbiAKMDAwMDAw'
  'MDQyMSAwMDAwMCBuIAowMDAwMDAwNTQ3IDAwMDAwIG4gCjAwMDAwMDA2NDUgMDAwMDAgbiAKdHJh'
  'aWxlcgo8PCAvU2l6ZSA5IC9Sb290IDEgMCBSIC9FbmNyeXB0IDggMCBSIC9JRCBbKGz0+aKx4E18'
  'ij9bLhnQxnQpKGz0+aKx4E18ij9bLhnQxnQpXSA+PgpzdGFydHhyZWYKNzc3CiUlRU9GCg==',
);

final Uint8List _corruptedPdf = base64Decode(
  'JVBERi0xLjQKJSBJbnRlbnRpb25hbGx5IGNvcnJ1cHRlZCBmaXh0dXJlCjEgMCBvYmogPDwgL0Jy'
  'b2tlbgolJUVPRgo=',
);

final Uint8List _demoLandscapePdf = base64Decode(
  'JVBERi0xLjQKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2Jq'
  'CjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFs1IDAgUiA3IDAgUiA5IDAgUl0gL0NvdW50'
  'IDMgPj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL0ZvbnQgL1N1YnR5cGUgL1R5cGUxIC9CYXNl'
  'Rm9udCAvSGVsdmV0aWNhID4+CmVuZG9iago0IDAgb2JqCjw8IC9UeXBlIC9Gb250IC9TdWJ0eXBl'
  'IC9UeXBlMSAvQmFzZUZvbnQgL0hlbHZldGljYS1Cb2xkID4+CmVuZG9iago1IDAgb2JqCjw8IC9U'
  'eXBlIC9QYWdlIC9QYXJlbnQgMiAwIFIgL01lZGlhQm94IFswIDAgODQyIDU5NV0gL1Jlc291cmNl'
  'cyA8PCAvRm9udCA8PCAvRjEgMyAwIFIgL0YyIDQgMCBSID4+ID4+IC9Db250ZW50cyA2IDAgUiA+'
  'PgplbmRvYmoKNiAwIG9iago8PCAvTGVuZ3RoIDEwMjYgPj4Kc3RyZWFtCjAuODUgMC44NyAwLjkw'
  'IFJHIDEuNSB3IDM2IDM2IDc3MCA1MjMgcmUgUwowLjkzIDAuOTQgMC45NiBSRyAwLjUgdwoxMzYg'
  'MzYgbSAxMzYgNDY1IGwgUwoyMzYgMzYgbSAyMzYgNDY1IGwgUwozMzYgMzYgbSAzMzYgNDY1IGwg'
  'Uwo0MzYgMzYgbSA0MzYgNDY1IGwgUwo1MzYgMzYgbSA1MzYgNDY1IGwgUwo2MzYgMzYgbSA2MzYg'
  'NDY1IGwgUwo3MzYgMzYgbSA3MzYgNDY1IGwgUwozNiAxMzYgbSA4MDYgMTM2IGwgUwozNiAyMzYg'
  'bSA4MDYgMjM2IGwgUwozNiAzMzYgbSA4MDYgMzM2IGwgUwozNiA0MzYgbSA4MDYgNDM2IGwgUwow'
  'LjEzIDAuMzUgMC42NSByZyAzNiA0NjUgNzcwIDk0IHJlIGYKMSAxIDEgcmcgQlQgL0YyIDI4IFRm'
  'IDYwIDUxOCBUZCAoTGFuZHNjYXBlIFBhZ2UgMSBvZiAzKSBUaiBFVAowLjkwIDAuOTQgMS4wMCBy'
  'ZyBCVCAvRjEgMTQgVGYgNjAgNDg4IFRkIChBNCBMYW5kc2NhcGUgXCg4NDIgeCA1OTUgcHRcKSAt'
  'IGNvbXBhcmUgRml0UG9saWN5LldJRFRILCBIRUlHSFQsIGFuZCBCT1RIKSBUaiBFVAowLjE1IDAu'
  'MTcgMC4yMCByZyBCVCAvRjEgMTUgVGYgNjAgNDE1IFRkIDMyIFRMCihXaWRlIGRvY3VtZW50cyBi'
  'ZWhhdmUgZGlmZmVyZW50bHkgYWNyb3NzIGZpdCBwb2xpY2llcyBvbiBwaG9uZXM6KSBUagpUKgoo'
  'ICAtIEZpdFBvbGljeS5XSURUSCAgc2NhbGVzIHRoZSBmdWxsIHdpZHRoIGludG8gdmlldyB3aXRo'
  'IHZlcnRpY2FsIGZyZWUgc3BhY2UuKSBUagpUKgooICAtIEZpdFBvbGljeS5IRUlHSFQgZmlsbHMg'
  'dGhlIHNjcmVlbiBoZWlnaHQgYW5kIGxldHMgeW91IHBhbiBob3Jpem9udGFsbHkuKSBUagpUKgoo'
  'ICAtIEZpdFBvbGljeS5CT1RIICAgZml0cyB0aGUgZW50aXJlIGxhbmRzY2FwZSBwYWdlIGluc2lk'
  'ZSB0aGUgdmlld3BvcnQuKSBUagpFVAowLjQ1IDAuNDggMC41MiByZyBCVCAvRjEgMTAgVGYgNDgg'
  'NTIgVGQgKEJvdHRvbS1MZWZ0IDM2LDM2KSBUaiBFVAowLjQ1IDAuNDggMC41MiByZyBCVCAvRjEg'
  'MTAgVGYgNjk1IDUyIFRkIChCb3R0b20tUmlnaHQgODA2LDM2KSBUaiBFVAplbmRzdHJlYW0KZW5k'
  'b2JqCjcgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFCb3ggWzAgMCA4'
  'NDIgNTk1XSAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9GMSAzIDAgUiAvRjIgNCAwIFIgPj4gPj4g'
  'L0NvbnRlbnRzIDggMCBSID4+CmVuZG9iago4IDAgb2JqCjw8IC9MZW5ndGggODk0ID4+CnN0cmVh'
  'bQowLjg1IDAuODcgMC45MCBSRyAxLjUgdyAzNiAzNiA3NzAgNTIzIHJlIFMKMC45MyAwLjk0IDAu'
  'OTYgUkcgMC41IHcKMTM2IDM2IG0gMTM2IDQ2NSBsIFMKMjM2IDM2IG0gMjM2IDQ2NSBsIFMKMzM2'
  'IDM2IG0gMzM2IDQ2NSBsIFMKNDM2IDM2IG0gNDM2IDQ2NSBsIFMKNTM2IDM2IG0gNTM2IDQ2NSBs'
  'IFMKNjM2IDM2IG0gNjM2IDQ2NSBsIFMKNzM2IDM2IG0gNzM2IDQ2NSBsIFMKMzYgMTM2IG0gODA2'
  'IDEzNiBsIFMKMzYgMjM2IG0gODA2IDIzNiBsIFMKMzYgMzM2IG0gODA2IDMzNiBsIFMKMzYgNDM2'
  'IG0gODA2IDQzNiBsIFMKMC4xMSAwLjQ4IDAuNDIgcmcgMzYgNDY1IDc3MCA5NCByZSBmCjEgMSAx'
  'IHJnIEJUIC9GMiAyOCBUZiA2MCA1MTggVGQgKExhbmRzY2FwZSBQYWdlIDIgb2YgMykgVGogRVQK'
  'MC45MCAwLjk0IDEuMDAgcmcgQlQgL0YxIDE0IFRmIDYwIDQ4OCBUZCAoWm9vbSwgcGFuLCBhbmQg'
  'cm90YXRpb24gY2hlY2spIFRqIEVUCjAuMTUgMC4xNyAwLjIwIHJnIEJUIC9GMSAxNSBUZiA2MCA0'
  'MTUgVGQgMzIgVEwKKFRyeSBwaW5jaGluZyB0byB6b29tIGluLCBkb3VibGUtdGFwcGluZyB0byB0'
  'b2dnbGUgZml0LCBvciByb3RhdGluZyB0aGUgZGV2aWNlLikgVGoKVCoKKFRoZSBib3JkZXIgYW5k'
  'IGNvcm5lciBtYXJrZXJzIGJlbG93IGhlbHAgdmVyaWZ5IGNyb3BwaW5nIGFuZCBwYWdlIGFsaWdu'
  'bWVudC4pIFRqClQqCihHcmlkIHNwYWNpbmc6IDEwMCBwdCBob3Jpem9udGFsIGFuZCB2ZXJ0aWNh'
  'bCBpbmNyZW1lbnRzLikgVGoKRVQKMC40NSAwLjQ4IDAuNTIgcmcgQlQgL0YxIDEwIFRmIDQ4IDUy'
  'IFRkIChCb3R0b20tTGVmdCAzNiwzNikgVGogRVQKMC40NSAwLjQ4IDAuNTIgcmcgQlQgL0YxIDEw'
  'IFRmIDY5NSA1MiBUZCAoQm90dG9tLVJpZ2h0IDgwNiwzNikgVGogRVQKZW5kc3RyZWFtCmVuZG9i'
  'ago5IDAgb2JqCjw8IC9UeXBlIC9QYWdlIC9QYXJlbnQgMiAwIFIgL01lZGlhQm94IFswIDAgODQy'
  'IDU5NV0gL1Jlc291cmNlcyA8PCAvRm9udCA8PCAvRjEgMyAwIFIgL0YyIDQgMCBSID4+ID4+IC9D'
  'b250ZW50cyAxMCAwIFIgPj4KZW5kb2JqCjEwIDAgb2JqCjw8IC9MZW5ndGggODQ4ID4+CnN0cmVh'
  'bQowLjg1IDAuODcgMC45MCBSRyAxLjUgdyAzNiAzNiA3NzAgNTIzIHJlIFMKMC45MyAwLjk0IDAu'
  'OTYgUkcgMC41IHcKMTM2IDM2IG0gMTM2IDQ2NSBsIFMKMjM2IDM2IG0gMjM2IDQ2NSBsIFMKMzM2'
  'IDM2IG0gMzM2IDQ2NSBsIFMKNDM2IDM2IG0gNDM2IDQ2NSBsIFMKNTM2IDM2IG0gNTM2IDQ2NSBs'
  'IFMKNjM2IDM2IG0gNjM2IDQ2NSBsIFMKNzM2IDM2IG0gNzM2IDQ2NSBsIFMKMzYgMTM2IG0gODA2'
  'IDEzNiBsIFMKMzYgMjM2IG0gODA2IDIzNiBsIFMKMzYgMzM2IG0gODA2IDMzNiBsIFMKMzYgNDM2'
  'IG0gODA2IDQzNiBsIFMKMC40NSAwLjI0IDAuNTYgcmcgMzYgNDY1IDc3MCA5NCByZSBmCjEgMSAx'
  'IHJnIEJUIC9GMiAyOCBUZiA2MCA1MTggVGQgKExhbmRzY2FwZSBQYWdlIDMgb2YgMykgVGogRVQK'
  'MC45MCAwLjk0IDEuMDAgcmcgQlQgL0YxIDE0IFRmIDYwIDQ4OCBUZCAoVGhlbWUgYW5kIGNvbG9y'
  'IG1vZGUgY2hlY2spIFRqIEVUCjAuMTUgMC4xNyAwLjIwIHJnIEJUIC9GMSAxNSBUZiA2MCA0MTUg'
  'VGQgMzIgVEwKKFN3aXRjaCBiZXR3ZWVuIExpZ2h0LCBEYXJrLCBhbmQgU3lzdGVtIHBhZ2UgY29s'
  'b3JzIGZyb20gdGhlIHRvb2xiYXIuKSBUagpUKgooRGFyayBtb2RlIHByZXNlcnZlcyBodWVzIHVz'
  'aW5nIGEgbHVtaW5hbmNlLWludmVydGluZyBjb2xvciBtYXRyaXguKSBUagpUKgooRW5kIG9mIGxh'
  'bmRzY2FwZSBzYW1wbGUgZG9jdW1lbnQuKSBUagpFVAowLjQ1IDAuNDggMC41MiByZyBCVCAvRjEg'
  'MTAgVGYgNDggNTIgVGQgKEJvdHRvbS1MZWZ0IDM2LDM2KSBUaiBFVAowLjQ1IDAuNDggMC41MiBy'
  'ZyBCVCAvRjEgMTAgVGYgNjk1IDUyIFRkIChCb3R0b20tUmlnaHQgODA2LDM2KSBUaiBFVAplbmRz'
  'dHJlYW0KZW5kb2JqCnhyZWYKMCAxMQowMDAwMDAwMDAwIDY1NTM1IGYgCjAwMDAwMDAwMDkgMDAw'
  'MDAgbiAKMDAwMDAwMDA1OCAwMDAwMCBuIAowMDAwMDAwMTI3IDAwMDAwIG4gCjAwMDAwMDAxOTcg'
  'MDAwMDAgbiAKMDAwMDAwMDI3MiAwMDAwMCBuIAowMDAwMDAwNDA4IDAwMDAwIG4gCjAwMDAwMDE0'
  'ODYgMDAwMDAgbiAKMDAwMDAwMTYyMiAwMDAwMCBuIAowMDAwMDAyNTY3IDAwMDAwIG4gCjAwMDAw'
  'MDI3MDQgMDAwMDAgbiAKdHJhaWxlcgo8PCAvU2l6ZSAxMSAvUm9vdCAxIDAgUiA+PgpzdGFydHhy'
  'ZWYKMzYwNAolJUVPRgo=',
);

// Minimal valid 303-byte WebAssembly module implementing the fpv_* ABI whose
// fpv_render executes `unreachable`, triggering a real WebAssembly.RuntimeError.
final Uint8List _trappingWasm = base64Decode(
  'AGFzbQEAAAABMAdgAAF/YAF/AX9gAn9/AGAEf39/fwF/YAF/AGADf39/AX9gCn9/fX9/f39/f38BfwMP'
  'DgABAgMEAQUGAwMEBQEBBQMBAAEH+AEQBm1lbW9yeQIAD2Zwdl9hYmlfdmVyc2lvbgAACWZwdl9hbGxv'
  'YwABCGZwdl9mcmVlAAIPZnB2X29wZW5fYnVmZmVyAAMJZnB2X2Nsb3NlAAQOZnB2X3BhZ2VfY291bnQA'
  'BQ5mcHZfcGFnZV9zaXplcwAGCmZwdl9yZW5kZXIABw1mcHZfcGFnZV90ZXh0AAgOZnB2X3BhZ2VfbGlu'
  'a3MACQtmcHZfb3V0bGluZQAGD2Zwdl9vZmZlcl9mb250cwAKDGZwdl9hZGRfZm9udAALEWZwdl9taXNz'
  'aW5nX2ZvbnRzAAwRZnB2X3JlZnJlc2hfZm9udHMADQpBDgQAQQULBQBBwAALAgALBABBAQsCAAsEAEEB'
  'CwQAQQILAwAACwQAQXsLBABBewsCAAsEAEEBCwQAQQALBABBAAs=',
);

Matcher _isEngineError(PdfEngineError error) =>
    isA<PdfEngineException>().having((e) => e.error, 'error', error);

String _workerScript(String source) {
  final blob = web.Blob(<JSAny>[source.toJS].toJS, web.BlobPropertyBag(type: 'text/javascript'));
  final url = web.URL.createObjectURL(blob);
  addTearDown(() => web.URL.revokeObjectURL(url));
  return url;
}

void main() {
  group('WebPdfEngine', () {
    late WebPdfEngine engine;

    setUp(() {
      engine = WebPdfEngine();
    });

    tearDown(() {
      engine.dispose();
    });

    test('opens real PDFs, reads page sizes, and renders known pixels', () async {
      final doc = await engine.open(_demoLandscapePdf);
      addTearDown(doc.close);

      expect(doc.pageSizes, hasLength(3));
      expect(doc.pageSizes.first, const Size(842, 595));

      // Page 0 has a white margin at (5, 5) and a solid blue banner (0.13, 0.35, 0.65)
      // covering x in [36, 806], y in [36, 130] in top-down point coordinates.
      final marginPixels = await doc
          .render(const PdfRenderRequest(pageIndex: 0, scale: 1.0, x: 4, y: 4, width: 4, height: 4))
          .pixels;
      expect(marginPixels, isNotNull);
      expect(marginPixels!.length, 4 * 4 * 4);
      expect(marginPixels[0], 255);
      expect(marginPixels[1], 255);
      expect(marginPixels[2], 255);
      expect(marginPixels[3], 255);

      await (doc as PdfRenderCache).trimMemory();
      final bannerPixels = await doc
          .render(
            const PdfRenderRequest(pageIndex: 0, scale: 1.0, x: 42, y: 42, width: 4, height: 4),
          )
          .pixels;
      expect(bannerPixels, isNotNull);
      expect(bannerPixels!.length, 4 * 4 * 4);
      expect(bannerPixels[0], inInclusiveRange(25, 45));
      expect(bannerPixels[1], inInclusiveRange(80, 100));
      expect(bannerPixels[2], inInclusiveRange(155, 175));
      expect(bannerPixels[3], 255);

      final tinted = await doc
          .render(
            const PdfRenderRequest(
              pageIndex: 0,
              scale: 1.0,
              x: 4,
              y: 4,
              width: 1,
              height: 1,
              tint: kPdfSepiaPaper,
            ),
          )
          .pixels;
      expect(tinted, <int>[0xf4, 0xec, 0xd8, 0xff]);

      // Text and links endpoints round-trip cleanly.
      final text = await doc.pageText(0);
      expect(text.boxes.length, text.text.length);
      final links = await doc.pageLinks(0);
      expect(links, isA<List<PdfPageLink>>());
    });

    test('only an exclusive upload releases its transferred pixels', () async {
      final doc = await engine.open(_demoLandscapePdf);
      addTearDown(doc.close);
      const request = PdfRenderRequest(pageIndex: 0, scale: 1, width: 4, height: 4);
      final upload = doc.render(request) as PdfUploadTask;
      final view = (await upload.takePixels())!;
      expect(view, hasLength(64));
      expect(() => upload.pixels, throwsStateError);
      upload.releasePixels();
      upload.releasePixels();
      expect(view.buffer.toJS.toDart.lengthInBytes, 0);

      final ordinary = doc.render(request) as PdfUploadTask;
      final pixels = await ordinary.pixels;
      expect(ordinary.takePixels, throwsStateError);
      ordinary.releasePixels();
      expect(pixels, hasLength(64));
      expect(await ordinary.pixels, same(pixels));
    });

    test('a private buffer survives overlapping password attempts without a second copy', () async {
      final bytes = Uint8List.fromList(_demoProtectedPdf).toJS.toDart;
      final snapshot = engine.snapshotBytes(bytes);
      final missing = expectLater(
        snapshot.open(),
        throwsA(_isEngineError(PdfEngineError.passwordMissing)),
      );
      final wrong = expectLater(
        snapshot.open(password: 'wrong'),
        throwsA(_isEngineError(PdfEngineError.passwordIncorrect)),
      );
      final opened = snapshot.open(password: 'hunter2');
      await Future.wait([missing, wrong]);
      final doc = await opened;
      addTearDown(doc.close);
      expect(bytes.buffer.toJS.toDart.lengthInBytes, 0);
      await snapshot.close();
      expect(doc.pageSizes, hasLength(2));
      expect(
        await doc
            .render(const PdfRenderRequest(pageIndex: 0, scale: 1, width: 4, height: 4))
            .pixels,
        hasLength(64),
      );
    });

    test('a private subview never transfers the surrounding bytes', () async {
      final bytes = Uint8List.fromList([9, ..._demoTextPdf, 8]).toJS.toDart;
      final snapshot = engine.snapshotBytes(Uint8List.sublistView(bytes, 1, bytes.length - 1));
      final doc = await snapshot.open();
      addTearDown(doc.close);
      await snapshot.close();
      expect(bytes, [9, ..._demoTextPdf, 8]);
    });

    test('handles password-protected PDF without detaching caller bytes', () async {
      final bytes = Uint8List.fromList(_demoProtectedPdf);

      await expectLater(
        engine.open(bytes),
        throwsA(_isEngineError(PdfEngineError.passwordMissing)),
      );
      // Caller buffer must stay intact for password retries.
      expect(bytes.length, _demoProtectedPdf.length);

      await expectLater(
        engine.open(bytes, password: ''),
        throwsA(_isEngineError(PdfEngineError.passwordIncorrect)),
      );
      await expectLater(
        engine.open(bytes, password: 'wrong'),
        throwsA(_isEngineError(PdfEngineError.passwordIncorrect)),
      );

      final doc = await engine.open(bytes, password: 'hunter2');
      addTearDown(doc.close);
      expect(doc.pageSizes, hasLength(2));
      expect(doc.pageSizes.first, const Size(612, 792));

      final pixels = await doc
          .render(const PdfRenderRequest(pageIndex: 0, scale: 0.5, width: 32, height: 32))
          .pixels;
      expect(pixels, isNotNull);
      expect(pixels!.length, 32 * 32 * 4);
    });

    test('rejects corrupted PDF, empty bytes, and invalid arguments cleanly', () async {
      await expectLater(
        engine.open(_corruptedPdf),
        throwsA(_isEngineError(PdfEngineError.invalid)),
      );
      await expectLater(engine.open(Uint8List(0)), throwsA(_isEngineError(PdfEngineError.invalid)));

      final doc = await engine.open(_demoTextPdf);
      addTearDown(doc.close);
      expect(doc.pageSizes, hasLength(3));

      await expectLater(
        doc.render(const PdfRenderRequest(pageIndex: 99, scale: 1.0, width: 16, height: 16)).pixels,
        throwsA(_isEngineError(PdfEngineError.invalidArgument)),
      );
      await expectLater(
        doc.render(const PdfRenderRequest(pageIndex: 0, scale: 0, width: 16, height: 16)).pixels,
        throwsA(_isEngineError(PdfEngineError.invalidArgument)),
      );
      await expectLater(
        doc.render(const PdfRenderRequest(pageIndex: 0, scale: 1.0, width: 0, height: 16)).pixels,
        throwsA(_isEngineError(PdfEngineError.invalidArgument)),
      );
      await expectLater(doc.pageText(-1), throwsA(_isEngineError(PdfEngineError.invalidArgument)));
      await expectLater(doc.pageLinks(99), throwsA(_isEngineError(PdfEngineError.invalidArgument)));
    });

    test('oversized input leaves other documents usable', () async {
      final doc = await engine.open(_demoTextPdf);
      addTearDown(doc.close);
      final oversized = JSUint8Array.withLength(512 * 1024 * 1024 + 1);
      await expectLater(
        engine.open(oversized.toDart),
        throwsA(_isEngineError(PdfEngineError.invalidArgument)),
      );
      expect((await doc.pageText(0)).text, contains('Alpha'));
    });

    test('a failed output copy leaves both documents and queued renders usable', () async {
      const script = '/packages/flutter_pdfview_rust/src/engine/web/assets/pdf_worker.js';
      final response = await web.window.fetch(script.toJS).toDart;
      expect(response.ok, isTrue);
      final source = (await response.text().toDart).toDart;
      final url = _workerScript('''
$source
const slice = Uint8Array.prototype.slice;
Uint8Array.prototype.slice = function(start, end) {
  if (end - start === 64 * 1024 * 1024) throw new RangeError('output allocation failed');
  return slice.call(this, start, end);
};
''');
      final shared = WebPdfEngine(workerUrl: url);
      addTearDown(shared.dispose);
      final first = await shared.open(_demoTextPdf);
      addTearDown(first.close);
      final second = await shared.open(_demoLandscapePdf);
      addTearDown(second.close);
      // Off-page output exercises the full buffer without rasterizing a large scene.
      const large = PdfRenderRequest(pageIndex: 0, scale: 1, x: 900, width: 4096, height: 4096);
      const small = PdfRenderRequest(pageIndex: 0, scale: 1, width: 4, height: 4);
      await Future.wait<void>([
        expectLater(
          first.render(large).pixels,
          throwsA(
            isA<PdfEngineException>()
                .having((e) => e.error, 'error', PdfEngineError.internal)
                .having((e) => e.message, 'message', contains('render output')),
          ),
        ),
        expectLater(second.render(small).pixels, completion(hasLength(64))),
      ]);
      expect((await first.pageText(0)).text, contains('Alpha'));
      expect(await first.render(small).pixels, hasLength(64));
    });

    test('visible pages and memory pressure overtake queued search and preparation', () async {
      final doc = await engine.open(_demoTextPdf);
      addTearDown(doc.close);
      PdfRenderTask draw({bool background = false}) => doc.render(
        PdfRenderRequest(pageIndex: 0, scale: 1, width: 16, height: 16, background: background),
      );
      final first = draw();
      final idle = draw(background: true);
      final search = doc.pageText(0);
      final promoted = draw(background: true);
      final trim = (doc as PdfRenderCache).trimMemory();
      promoted.promote();
      final visible = draw();
      final order = <String>[];
      await Future.wait([
        first.pixels.then((_) => order.add('first')),
        idle.pixels.then((_) => order.add('idle')),
        search.then((_) => order.add('search')),
        promoted.pixels.then((_) => order.add('promoted')),
        trim.then((_) => order.add('trim')),
        visible.pixels.then((_) => order.add('visible')),
      ]);
      expect(order, ['first', 'trim', 'promoted', 'visible', 'search', 'idle']);
    });

    test('drops cancelled queued renders and handles close during render', () async {
      final doc = await engine.open(_demoLandscapePdf);

      // Start one render on the worker so subsequent renders sit in the queue.
      final first = doc.render(
        const PdfRenderRequest(pageIndex: 0, scale: 1.0, width: 256, height: 256),
      );
      final cancelled = doc.render(
        const PdfRenderRequest(pageIndex: 1, scale: 1.0, width: 256, height: 256),
      );
      cancelled.cancel();
      cancelled.cancel(); // idempotent

      expect(await cancelled.pixels, isNull);
      final firstPixels = await first.pixels;
      expect(firstPixels, isNotNull);
      expect(firstPixels!.length, 256 * 256 * 4);

      // Close while a render is in flight; close is idempotent and subsequent
      // calls fail with invalidArgument.
      final inFlight = doc.render(
        const PdfRenderRequest(pageIndex: 2, scale: 1.0, width: 128, height: 128),
      );
      final closeFuture = doc.close();
      await doc.close();
      await closeFuture;
      await inFlight.pixels;

      await expectLater(
        doc.render(const PdfRenderRequest(pageIndex: 0, scale: 1.0, width: 16, height: 16)).pixels,
        throwsA(_isEngineError(PdfEngineError.invalidArgument)),
      );
      await expectLater(doc.pageText(0), throwsA(_isEngineError(PdfEngineError.invalidArgument)));
      await expectLater(doc.pageLinks(0), throwsA(_isEngineError(PdfEngineError.invalidArgument)));
    });

    for (final version in <int?>[null, 999]) {
      test('rejects a cached worker reporting protocol $version before open', () async {
        final url = _workerScript('''
self.onmessage = ({data}) => {
  const reply = {id: data.id, ok: true};
  if (data.type === 'init') {
    ${version == null ? '' : 'reply.protocolVersion = $version;'}
  } else {
    reply.doc = 1;
    reply.pageSizes = new Float32Array([100, 100]).buffer;
  }
  self.postMessage(reply);
};
''');
        final stale = WebPdfEngine(workerUrl: url, wasmUrlProvider: () => 'unused.wasm');
        addTearDown(stale.dispose);
        await expectLater(
          stale.open(_demoTextPdf),
          throwsA(
            isA<PdfEngineException>()
                .having((e) => e.error, 'error', PdfEngineError.unavailable)
                .having(
                  (e) => e.message,
                  'message',
                  allOf(
                    contains('protocol version mismatch'),
                    contains('pdf_worker.js'),
                    contains(version?.toString() ?? 'no version'),
                  ),
                ),
          ),
        );
      });
    }

    test('reports a clear unavailable error when the wasm binary is missing', () async {
      final missingEngine = WebPdfEngine(wasmUrlProvider: () => 'does_not_exist_engine.wasm');
      addTearDown(missingEngine.dispose);

      await expectLater(
        missingEngine.open(_demoTextPdf),
        throwsA(
          isA<PdfEngineException>()
              .having((e) => e.error, 'error', PdfEngineError.unavailable)
              .having((e) => e.message, 'message', contains('build_wasm.sh')),
        ),
      );
    });

    test('recovers from a WebAssembly trap by restarting the worker', () async {
      final blob = web.Blob(
        <JSAny>[_trappingWasm.toJS].toJS,
        web.BlobPropertyBag(type: 'application/wasm'),
      );
      final trapUrl = web.URL.createObjectURL(blob);
      addTearDown(() => web.URL.revokeObjectURL(trapUrl));

      var attempts = 0;
      final trapEngine = WebPdfEngine(
        wasmUrlProvider: () {
          attempts++;
          // First worker loads the trapping wasm; restarted worker falls back
          // to the real flutter_pdfview_engine.wasm.
          return attempts == 1 ? trapUrl : null;
        },
      );
      addTearDown(trapEngine.dispose);

      final doomedDoc = await trapEngine.open(_demoTextPdf);

      // Trigger the real WebAssembly.RuntimeError (`unreachable`) in fpv_render.
      await expectLater(
        doomedDoc
            .render(const PdfRenderRequest(pageIndex: 0, scale: 1.0, width: 16, height: 16))
            .pixels,
        throwsA(_isEngineError(PdfEngineError.internal)),
      );

      // Documents from the dead worker fail cleanly and close without throwing.
      await expectLater(doomedDoc.pageText(0), throwsA(_isEngineError(PdfEngineError.internal)));
      await doomedDoc.close();

      // A new open spawns a fresh worker running the real engine and renders.
      final recoveredDoc = await trapEngine.open(_demoLandscapePdf);
      addTearDown(recoveredDoc.close);
      expect(recoveredDoc.pageSizes, hasLength(3));
      final pixels = await recoveredDoc
          .render(
            const PdfRenderRequest(pageIndex: 0, scale: 1.0, x: 42, y: 42, width: 4, height: 4),
          )
          .pixels;
      expect(pixels, isNotNull);
      expect(pixels![2], inInclusiveRange(155, 175));
    });

    test('a worker that stops while it holds a document leaves the engine usable', () async {
      final trap = Uint8List.fromList(_trappingWasm);
      const openResult = 350;
      expect(trap.sublist(openResult, openResult + 2), [0x41, 1], reason: 'i32.const 1');
      trap.setAll(openResult, [0x00, 0x01]);
      final blob = web.Blob(<JSAny>[trap.toJS].toJS, web.BlobPropertyBag(type: 'application/wasm'));
      final trapUrl = web.URL.createObjectURL(blob);
      addTearDown(() => web.URL.revokeObjectURL(trapUrl));
      var attempts = 0;
      final trapEngine = WebPdfEngine(wasmUrlProvider: () => ++attempts == 1 ? trapUrl : null);
      addTearDown(trapEngine.dispose);

      final snapshot = trapEngine.snapshotBytes(Uint8List.fromList(_demoProtectedPdf).toJS.toDart);
      final failed = throwsA(_isEngineError(PdfEngineError.internal));
      await Future.wait([
        expectLater(snapshot.open(password: 'wrong'), failed),
        expectLater(snapshot.open(password: 'hunter2'), failed),
      ]);
      await snapshot.close();
      final other = await trapEngine.open(_demoTextPdf);
      addTearDown(other.close);
      expect(other.pageSizes, isNotEmpty);
    });

    test('decodes an outline', () {
      expect(
        decodeOutlineJson(
          '[{"title":"A","children":[{"title":"B","page":2,"target":[1,2.5]}]},'
          '{"title":"C","uri":"https://example.com"}]',
        ),
        const <PdfOutlineEntry>[
          PdfOutlineEntry(
            title: 'A',
            children: <PdfOutlineEntry>[
              PdfOutlineEntry(title: 'B', pageIndex: 2, target: Offset(1, 2.5)),
            ],
          ),
          PdfOutlineEntry(title: 'C', uri: 'https://example.com'),
        ],
      );
    });

    test('decodes populated pageText and pageLinks JSON per C ABI', () {
      final text = decodePageTextJson('{"text":"Hi","boxes":[1,2,3,4,5.5,6.5,7.5,8.5]}');
      expect(text.text, 'Hi');
      expect(text.boxes, const <Rect>[
        Rect.fromLTRB(1, 2, 3, 4),
        Rect.fromLTRB(5.5, 6.5, 7.5, 8.5),
      ]);

      final links = decodePageLinksJson(
        '[{"rect":[10,20,30,40],"uri":"https://example.com"},'
        '{"rect":[1,2,3,4],"page":2,"target":[12.5,34.5]}]',
      );
      expect(links, hasLength(2));
      expect(links[0].rect, const Rect.fromLTRB(10, 20, 30, 40));
      expect(links[0].uri, 'https://example.com');
      expect(links[0].pageIndex, isNull);
      expect(links[1].pageIndex, 2);
      expect(links[1].target, const Offset(12.5, 34.5));
    });

    test('resolves asset URLs against non-root base href and absolute assetBase', () {
      const relative =
          'assets/packages/flutter_pdfview_rust/src/engine/web/assets/flutter_pdfview_engine.wasm';
      expect(
        WebPdfEngine.resolveAgainstBase(relative, baseUri: 'https://example.com/nested/app/'),
        'https://example.com/nested/app/$relative',
      );
      const absolute = 'https://cdn.example.com/v1/$relative';
      expect(
        WebPdfEngine.resolveAgainstBase(absolute, baseUri: 'https://example.com/nested/app/'),
        absolute,
      );
    });
  });

  test('reads the text of a real document', () async {
    final document = await createPdfEngine().open(_demoTextPdf);
    final page = await document.pageText(0);
    expect(page.text, 'Alpha searchable Beta');
    expect(page.boxes, hasLength(page.text.length));
    expect(await document.pageLinks(0), isEmpty);
    expect(await document.outline(), isEmpty);
    await document.close();
  });

  test('keeps bytes that JavaScript owns, as assets and downloads are', () async {
    final bytes = Uint8List.fromList(_demoProtectedPdf).toJS.toDart;
    final engine = createPdfEngine();
    await expectLater(engine.open(bytes), throwsA(isA<PdfEngineException>()));
    expect(bytes, _demoProtectedPdf);
    final document = await engine.open(bytes, password: 'hunter2');
    expect(document.pageSizes, hasLength(2));
    await document.close();
  });

  test('draws with a font that arrives after the document', () async {
    addTearDown(PdfFonts.reset);
    final font = Completer<Uint8List>();
    PdfFonts.register(PdfFont(() => font.future, scripts: {PdfScript.korean}));
    Future<int> darkness(PdfEngineDocument document) async {
      const request = PdfRenderRequest(pageIndex: 0, scale: 1, width: 100, height: 100);
      final pixels = (await document.render(request).pixels)!;
      return [for (var i = 0; i < pixels.length; i += 4) pixels[i]].where((v) => v < 128).length;
    }

    final document = await createPdfEngine().open(_koreanPdf);
    expect(await darkness(document), 0);
    final drawnAgain = Completer<void>();
    DocumentFonts(document, onChanged: drawnAgain.complete);
    font.complete(base64Decode(_squaresFont));
    await drawnAgain.future;
    expect(await darkness(document), greaterThan(1500));
    await document.close();
  });

  test('a font that cannot be used harms nothing', () async {
    addTearDown(PdfFonts.reset);
    PdfFonts.register(PdfFont(() async => Uint8List(9), scripts: {PdfScript.thai}));
    final document = await createPdfEngine().open(_demoTextPdf) as PdfFontDocument;
    expect(document.missingFonts, 0);
    final invalid = throwsA(
      isA<PdfEngineException>().having((e) => e.error, 'error', PdfEngineError.invalid),
    );
    await expectLater(document.addFont(Uint8List(9), PdfScript.thai.bit), invalid);
    await expectLater(document.addFont(Uint8List(0), PdfScript.thai.bit), invalid);
    await document.refreshFonts();
    expect((await document.pageText(0)).text, 'Alpha searchable Beta');
    await document.close();
  });
}

/// Draws a few characters as squares, such as 한 and 글.
const String _squaresFont =
    'AAEAAAAHAEAAAgAwY21hcAAAAAAAAAB8AAAATGdseWYAAAAAAAAAyAAAAHhoZWFkAAAAAAAAAUAA'
    'AAA2aGhlYQAAAAAAAAF4AAAAJGhtdHgAAAAAAAABnAAAABhsb2NhAAAAAAAAAbQAAAAcbWF4cAAA'
    'AAAAAAHQAAAAIAAAAAEAAwAKAAAADAAMAAAAAABAAAAAAAAAAAQAAA4BAAAOAgAAAAEAAE4tAABO'
    'LQAAAAMAAK4AAACuAAAAAAQAANVcAADVXAAAAAUAAQAAAAADIAMgAAMAADERIREDIAMg/OAAAQAA'
    'AAADIAMgAAMAADERIREDIAMg/OAAAQAAAAADIAMgAAMAADERIREDIAMg/OAAAQAAAAADIAMgAAMA'
    'ADERIREDIAMg/OAAAQAAAAADIAMgAAMAADERIREDIAMg/OAAAQAAAAEAAAAAAABfDzz1AAAD6AAA'
    'AAAAAAAAAAAAAAAAAAAAAAAAAyADIAAAAAgAAgABAAAAAAABAAADIP84AAADhAAAAAAAAAABAAAA'
    'AAAAAAAAAAAAAAAABgPoAAADhAAAA4QAAAOEAAADhAAAA4QAAAAAAAAAAAAAAAAAGAAAADAAAABI'
    'AAAAYAAAAHgAAQAAAAb/////AAAAAAABAAAAAAAAAAAAAAAAAAAAAA==';

/// The word 한글 in a font that is not embedded.
final Uint8List _koreanPdf = latin1.encode('''
%PDF-1.7
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Contents 4 0 R
/Resources << /Font << /F 5 0 R >> >> >> endobj
4 0 obj << /Length 36 >> stream
BT /F 40 Tf 5 40 Td <D55CAE00> Tj ET
endstream endobj
5 0 obj << /Type /Font /Subtype /Type0 /BaseFont /Batang /Encoding /UniKS-UTF16-H
/DescendantFonts [6 0 R] >> endobj
6 0 obj << /Type /Font /Subtype /CIDFontType0 /BaseFont /Batang
/CIDSystemInfo << /Registry (Adobe) /Ordering (Korea1) /Supplement 1 >>
/FontDescriptor << /Type /FontDescriptor /FontName /Batang /Flags 6 >> >> endobj
trailer << /Root 1 0 R >>
%%EOF
''');
