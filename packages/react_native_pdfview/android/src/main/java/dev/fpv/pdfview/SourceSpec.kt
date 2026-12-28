package dev.fpv.pdfview

import java.net.URI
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

internal fun assetPath(name: String): String {
    val uri = URI.create(name)
    require(uri.rawAuthority == null && uri.rawPath?.startsWith('/') == true)
    require(!uri.rawPath.contains("%2f", ignoreCase = true))
    val path = uri.path.drop(1)
    require('\\' !in path && '\u0000' !in path)
    require(path.split('/').none { it.isEmpty() || it == "." || it == ".." })
    return path
}
