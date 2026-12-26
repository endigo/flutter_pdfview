import Flutter
import PDFKit

/// Why a document cannot be opened or drawn. The names are the error codes of
/// the `pdf_documents` channel.
enum FPVDocumentError: String {
    case notFound
    case invalid
    case passwordMissing
    case passwordIncorrect
    case invalidArgument
    case `internal`
}

struct FPVDocumentFailure: Error {
    let error: FPVDocumentError
    let message: String

    static let closed = FPVDocumentFailure(error: .invalidArgument, message: "The document is closed.")

    var flutterError: FlutterError {
        FlutterError(code: error.rawValue, message: message, details: nil)
    }
}

/// The PDF named by `filePath`, `assetPath` or `pdfData`, as both the viewer and
/// the `pdf_documents` channel receive them.
enum FPVDocumentSource {
    case file(URL)
    case data(Data)

    /// A file path wins over an asset, and both over bytes. `bundlePath` finds a
    /// Flutter asset in the app bundle, which opens it in place: no copy, and the
    /// bytes never pass through Dart.
    static func from(
        arguments args: [String: Any]?,
        bundlePath: (String) -> String?
    ) -> Result<FPVDocumentSource, FPVDocumentFailure> {
        if let filePath = args?["filePath"] as? String {
            return .success(.file(fileURL(fromFilePath: filePath)))
        }
        if let asset = args?["assetPath"] as? String {
            guard let path = bundlePath(asset) else {
                return .failure(FPVDocumentFailure(
                    error: .notFound,
                    message: "Asset not found: \(asset). Is it listed under flutter/assets in pubspec.yaml?"
                ))
            }
            return .success(.file(URL(fileURLWithPath: path)))
        }
        if let pdfData = args?["pdfData"] as? FlutterStandardTypedData {
            guard !pdfData.data.isEmpty else {
                return .failure(FPVDocumentFailure(error: .invalid, message: "pdfData is empty."))
            }
            return .success(.data(pdfData.data))
        }
        return .failure(FPVDocumentFailure(
            error: .invalidArgument,
            message: "No filePath, assetPath or pdfData provided."
        ))
    }

    /// Reads the document. Safe on any thread, and it may take a while.
    func open() -> Result<FPVPDFDocument, FPVDocumentFailure> {
        let document: FPVPDFDocument?
        switch self {
        case let .file(url):
            // Missing or unreadable files used to leave a blank viewer with no
            // onError until the app was backgrounded (#190).
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            if !exists || isDirectory.boolValue {
                return .failure(FPVDocumentFailure(error: .notFound, message: "File not found at \(url.path)."))
            }
            if !FileManager.default.isReadableFile(atPath: url.path) {
                return .failure(FPVDocumentFailure(
                    error: .notFound, message: "File is not readable at \(url.path)."
                ))
            }
            document = FPVPDFDocument(url: url)
        case let .data(data):
            document = FPVPDFDocument(data: data)
        }
        guard let document else {
            return .failure(FPVDocumentFailure(error: .invalid, message: "File not in PDF format or corrupted."))
        }
        return .success(document)
    }

    /// Resolves a plain path or a `file:` / `file://` URI to a file URL (#266).
    ///
    /// `URL(string:)` returns nil for unescaped characters (spaces, etc.). Falling
    /// back to `URL(fileURLWithPath:)` on the full `file://...` string would treat
    /// the scheme as part of the filesystem path and fail to open the document.
    static func fileURL(fromFilePath filePath: String) -> URL {
        guard filePath.hasPrefix("file:") else {
            return URL(fileURLWithPath: filePath)
        }

        if let url = URL(string: filePath), url.isFileURL, !url.path.isEmpty {
            return url
        }

        var path = filePath
        if path.hasPrefix("file://") {
            path = String(path.dropFirst(7))
        } else {
            path = String(path.dropFirst(5))
        }

        // file://localhost/Users/... → /Users/...
        if path.hasPrefix("localhost/") {
            path = String(path.dropFirst(9))
        } else if !path.isEmpty, !path.hasPrefix("/") {
            // file://hostname/path → /path
            if let slash = path.firstIndex(of: "/") {
                path = String(path[slash...])
            }
        }

        if let decoded = path.removingPercentEncoding {
            path = decoded
        }
        return URL(fileURLWithPath: path)
    }
}
