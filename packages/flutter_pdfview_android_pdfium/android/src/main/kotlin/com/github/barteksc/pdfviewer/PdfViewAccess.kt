package com.github.barteksc.pdfviewer

/*
 * What AndroidPdfViewer 3.2.8 keeps to its own package.
 */

/** Turns double-tap zoom on or off while a document is shown. */
internal fun PDFView.setDoubleTapEnabled(enabled: Boolean) = enableDoubletap(enabled)
