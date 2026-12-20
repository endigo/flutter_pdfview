# PdfiumAndroid constructs com.shockwave.pdfium.PdfPasswordException(String)
# and com.shockwave.pdfium.util.Size(int, int) directly from native JNI code.
-keep class com.shockwave.** { *; }

# FlutterPDFView reads these private fields reflectively to apply PageAlignment.top.
-keepclassmembers class com.github.barteksc.pdfviewer.PDFView {
    private float currentXOffset;
    private float currentYOffset;
}

# PdfBookmarks reads these, and private members of com.shockwave.pdfium (kept above).
-keepclassmembers class com.github.barteksc.pdfviewer.PdfFile {
    private com.shockwave.pdfium.PdfDocument pdfDocument;
    private com.shockwave.pdfium.PdfiumCore pdfiumCore;
}
