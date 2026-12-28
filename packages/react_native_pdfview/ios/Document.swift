import Foundation
import PdfEngineABI

struct PdfFailure: Error {
    let code: String
    let message: String

    init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }

    static func from(_ error: Error) -> Self {
        error as? Self ?? Self("internal", "PDF engine failure")
    }
}

@discardableResult
func checked(_ value: Int32) throws -> Int32 {
    switch value {
    case 0...: return value
    case -1: throw PdfFailure("invalid", "Invalid PDF")
    case -2: throw PdfFailure("passwordMissing", "A password is required")
    case -3: throw PdfFailure("passwordIncorrect", "Incorrect password")
    case -4: throw PdfFailure("unsupportedEncryption", "Unsupported encryption")
    case -5: throw PdfFailure("argument", "Invalid page or argument")
    case -6: throw PdfFailure("tooLarge", "PDF exceeds 1 GiB")
    case -7: throw PdfFailure("file", "Cannot read the file snapshot")
    default: throw PdfFailure("internal", "PDF engine failure")
    }
}

private final class Handle {
    private let id: Int32

    init(_ result: Int32) throws {
        id = try checked(result)
    }

    func withID<T>(_ body: (Int32) throws -> T) rethrows -> T {
        try withExtendedLifetime(self) { try body(id) }
    }

    deinit {
        let value = id
        DispatchQueue.global(qos: .utility).async { fpv_close(value) }
    }
}

final class PdfSource {
    let name: String
    private let snapshot: Task<Handle, Error>

    init(_ name: String, progress: @escaping DownloadProgress = { _, _, _ in }) {
        self.name = name
        snapshot = Task.detached(priority: .userInitiated) {
            guard fpv_abi_version() == 5 else { throw PdfFailure("internal", "Unexpected engine ABI") }
            return try await Self.read(name, progress: progress)
        }
    }

    func cancel() { snapshot.cancel() }

    func open(password: String?) async throws -> Document {
        let input = try await snapshot.value
        try Task.checkCancellation()
        let result = input.withID { id in
            if let password {
                let bytes = Array(password.utf8) + [0]
                return fpv_open_snapshot(id, bytes, bytes.count - 1)
            }
            return fpv_open_snapshot(id, nil, 0)
        }
        return try Document(handle: result)
    }

    private static func read(_ encoded: String, progress: @escaping DownloadProgress) async throws -> Handle {
        try Task.checkCancellation()
        struct Source: Decodable {
            let kind: String
            let uri: String
            let headers: [String: String]?
            let cache: Bool?
        }
        guard let input = try? JSONDecoder().decode(Source.self, from: Data(encoded.utf8)) else {
            throw PdfFailure("argument", "Invalid PDF source")
        }
        let source = input.uri
        if input.kind == "http" {
            let request = NetworkSource(uri: source, headers: input.headers ?? [:], cache: input.cache ?? false)
            return try await downloadPDF(request, identity: encoded, progress: progress, open: local)
        }
        guard input.kind == "raw" else { throw PdfFailure("argument", "Unknown PDF source") }
        let prefix = "data:application/pdf;base64,"
        if source.hasPrefix(prefix) {
            guard let data = Data(base64Encoded: String(source.dropFirst(prefix.count))) else {
                throw PdfFailure("argument", "Invalid base64 data")
            }
            try Task.checkCancellation()
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            try data.write(to: file)
            try Task.checkCancellation()
            return try local(file, temporary: true)
        }
        guard let url = URL(string: source), let scheme = url.scheme?.lowercased() else {
            return try local(URL(fileURLWithPath: source))
        }
        switch scheme {
        case "file":
            guard url.host == nil || url.host == "" || url.host == "localhost" else {
                throw PdfFailure("argument", "Expected a local file URL")
            }
            return try local(url)
        case "asset":
            return try local(bundledAsset(url))
        case "http", "https":
            return try await downloadPDF(NetworkSource(uri: source, headers: [:], cache: false),
                                         identity: source, progress: progress, open: local)
        default:
            throw PdfFailure("argument", "Unsupported source")
        }
    }

    private static func local(_ url: URL, temporary: Bool = false) throws -> Handle {
        let path = Array(url.path.utf8)
        return try Handle(fpv_snapshot_path(path, path.count, nil, 0, temporary ? FPV_TEMPORARY : 0))
    }
}

final class Document {
    private let handle: Handle
    let pages: [CGSize]

    fileprivate init(handle result: Int32) throws {
        let doc = try Handle(result)
        handle = doc
        pages = try doc.withID { id in
            let count = Int(try checked(fpv_page_count(id)))
            var values = [Float](repeating: 0, count: count * 2)
            try checked(fpv_page_sizes(id, &values, count * 2))
            return (0..<count).map { CGSize(width: CGFloat(values[2 * $0]), height: CGFloat(values[2 * $0 + 1])) }
        }
    }

    func query(_ kind: String, page: Int32, width: Int = 0) throws -> String {
        if kind == "plain" { return try text(page) }
        if kind == "image" || kind == "darkImage" {
            return try thumbnail(page: Int(page), width: width, dark: kind == "darkImage")
        }
        var bytes: UnsafeMutablePointer<UInt8>?
        var count = 0
        try handle.withID { id -> Void in
            switch kind {
            case "text": try checked(fpv_page_text(id, page, &bytes, &count))
            case "links": try checked(fpv_page_links(id, page, &bytes, &count))
            case "outline": try checked(fpv_outline(id, &bytes, &count))
            default: throw PdfFailure("argument", "Unknown document query")
            }
        }
        guard let bytes else { throw PdfFailure("internal", "Missing text result") }
        defer { fpv_free(bytes, count) }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
    }

    func text(_ page: Int32) throws -> String {
        struct TextPage: Decodable { let text: String }
        let data = Data(try query("text", page: page).utf8)
        return try JSONDecoder().decode(TextPage.self, from: data).text
    }

    func draw(_ tile: Tile, order: UInt32, dark: Bool, into pixels: UnsafeMutablePointer<UInt8>) throws {
        try handle.withID { id -> Void in
            try checked(fpv_render(id, Int32(tile.page), Float(tile.scale), Int32(tile.x), Int32(tile.y),
                                   Int32(tile.width), Int32(tile.height), dark ? FPV_RENDER_DARK : 0, order, pixels, tile.bytes))
        }
    }
}

@objc(FPVTextReader)
public final class TextReader: NSObject {
    @objc(read:page:password:operation:width:completion:)
    public static func read(_ name: String, page: Int32, password: String?,
                            operation: String, width: Int,
                            completion: @escaping (String?, String?, String?) -> Void) {
        Task.detached(priority: .userInitiated) {
            do {
                let document = try await PdfSource(name).open(password: password)
                completion(try document.query(operation, page: page, width: width), nil, nil)
            } catch {
                let failure = PdfFailure.from(error)
                completion(nil, failure.code, failure.message)
            }
        }
    }
}

func bundledAsset(_ url: URL, in bundle: Bundle = .main) throws -> URL {
    let missing = PdfFailure("file", "Missing bundled PDF")
    guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          parts.host?.isEmpty != false, parts.user == nil, parts.password == nil, parts.port == nil,
          parts.percentEncodedPath.hasPrefix("/") else { throw missing }
    let segments = try parts.percentEncodedPath.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map {
        guard let name = $0.removingPercentEncoding, !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { throw missing }
        return name
    }
    let directory = segments.dropLast().joined(separator: "/")
    guard let name = segments.last,
          let file = bundle.url(forResource: name, withExtension: nil, subdirectory: directory.isEmpty ? nil : directory)
    else { throw missing }
    let root = bundle.bundleURL.resolvingSymlinksInPath().standardizedFileURL
    let resolved = file.resolvingSymlinksInPath().standardizedFileURL
    guard resolved.path.hasPrefix(root.path + "/") else { throw missing }
    return resolved
}
