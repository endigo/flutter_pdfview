package com.github.barteksc.pdfviewer

import com.shockwave.pdfium.PdfDocument
import com.shockwave.pdfium.PdfiumCore
import io.endigo.plugins.pdfviewflutter.pdfium.BookmarkTree

/**
 * The bookmarks of a document, one step at a time.
 *
 * PdfiumAndroid's own `getTableOfContents` calls itself for every sibling and
 * has no limit, so a long or looping outline overflows the stack. The native
 * methods it uses are private, hence the reflection; proguard-rules.pro keeps
 * their names.
 */
internal class PdfBookmarks private constructor(
    private val core: PdfiumCore,
    document: PdfDocument,
) : BookmarkTree {

    private val document = Access.documentPointer.getLong(document)

    override fun firstChild(parent: Long?) =
        Access.firstChild.invoke(core, document, parent) as Long?

    override fun nextSibling(bookmark: Long) =
        Access.nextSibling.invoke(core, document, bookmark) as Long?

    override fun title(bookmark: Long) = Access.title.invoke(core, bookmark) as String?

    override fun page(bookmark: Long) = Access.page.invoke(core, document, bookmark) as Long

    private object Access {
        private val long = Long::class.javaPrimitiveType
        val documentOfFile = field(PdfFile::class.java, "pdfDocument")
        val coreOfFile = field(PdfFile::class.java, "pdfiumCore")
        val documentPointer = field(PdfDocument::class.java, "mNativeDocPtr")
        val lock: Any = field(PdfiumCore::class.java, "lock").get(null)!!
        val firstChild = method("nativeGetFirstChildBookmark", long, Long::class.javaObjectType)
        val nextSibling = method("nativeGetSiblingBookmark", long, long)
        val title = method("nativeGetBookmarkTitle", long)
        val page = method("nativeGetBookmarkDestIndex", long, long)

        private fun field(owner: Class<*>, name: String) =
            owner.getDeclaredField(name).apply { isAccessible = true }

        private fun method(name: String, vararg types: Class<*>?) =
            PdfiumCore::class.java.getDeclaredMethod(name, *types).apply { isAccessible = true }
    }

    companion object {
        /** Whether this version of PdfiumAndroid has what is needed. */
        val areReadable: Boolean by lazy {
            try {
                Access.lock
                true
            } catch (_: LinkageError) {
                false
            }
        }

        /**
         * What [read] makes of the bookmarks of the document in [view], or null
         * without one. PDFium must not be used for anything else meanwhile.
         *
         * Runs on the thread of [view], which is also the one that closes the
         * document; another thread could not tell that it is still open.
         */
        fun <T> read(view: PDFView, read: (BookmarkTree) -> T): T? {
            val file = view.pdfFile ?: return null
            return synchronized(Access.lock) {
                val document = Access.documentOfFile.get(file) as PdfDocument? ?: return null
                read(PdfBookmarks(Access.coreOfFile.get(file) as PdfiumCore, document))
            }
        }
    }
}
