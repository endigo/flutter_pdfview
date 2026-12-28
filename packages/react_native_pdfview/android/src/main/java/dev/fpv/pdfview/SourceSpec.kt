package dev.fpv.pdfview

import java.net.URLDecoder
import org.json.JSONObject

private val scheme = Regex("^[a-zA-Z][a-zA-Z0-9+.-]*:")

internal class SourceSpec(val encoded: String) {
    private val data = JSONObject(encoded)
    val name = data.getString("uri")
    val protocol = scheme.find(name)?.value?.dropLast(1)?.lowercase()
    val network = protocol == "http" || protocol == "https"
    val options = when (data.optString("kind")) {
        "raw" -> null
        "http" if network -> data
        else -> throw PdfFailure("argument", "Invalid PDF source")
    }
}

private val escapes = Regex("(?:%[0-9a-fA-F]{2})+")

internal fun assetPath(name: String): String {
    val path = name.substringAfter(':').removePrefix("//").substringBefore('?').substringBefore('#')
    require(path.startsWith('/'))
    return path.drop(1).split('/').joinToString("/") { segment ->
        val decoded = escapes.replace(segment) { URLDecoder.decode(it.value, "UTF-8") }
        require(decoded.isNotEmpty() && decoded != "." && decoded != "..")
        require('/' !in decoded && '\\' !in decoded && '\u0000' !in decoded)
        decoded
    }
}
