import CryptoKit
import Foundation

typealias DownloadProgress = @Sendable (Int64, Int64, String) -> Void

struct NetworkSource: Decodable {
    let uri: String
    let headers: [String: String]
    let cache: Bool
}

func sameOrigin(_ from: URL, _ to: URL) -> Bool {
    func port(_ url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80) }
    return from.scheme?.lowercased() == to.scheme?.lowercased()
        && from.host?.lowercased() == to.host?.lowercased() && port(from) == port(to)
}

private final class Transfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let progress: DownloadProgress
    private let limit: Int64 = 1 << 30
    private let lock = NSLock()
    private var trusted = true
    private var continuation: CheckedContinuation<(URL, HTTPURLResponse), Error>?
    private var lastUpdate = DispatchTime.now().uptimeNanoseconds
    private var tooLarge = false
    private var downloaded: Result<URL, Error>?

    init(progress: @escaping DownloadProgress) { self.progress = progress }

    func run(_ request: URLRequest) async throws -> (URL, HTTPURLResponse) {
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = session.downloadTask(with: request)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { callback in
                lock.withLock { continuation = callback }
                if Task.isCancelled { task.cancel() } else { task.resume() }
            }
        } onCancel: {
            if self.lock.withLock({ self.continuation != nil }) { task.cancel() }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let from = response.url, let to = request.url,
              to.scheme?.lowercased() == "https" ||
                (from.scheme?.lowercased() == "http" && to.scheme?.lowercased() == "http") else {
            return completionHandler(nil)
        }
        trusted = trusted && sameOrigin(from, to)
        var next = URLRequest(url: to, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if trusted { next.allHTTPHeaderFields = task.originalRequest?.allHTTPHeaderFields }
        completionHandler(next)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytes: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite total: Int64) {
        if max(total, totalBytesWritten) > limit {
            tooLarge = true
            downloadTask.cancel()
        } else {
            let now = DispatchTime.now().uptimeNanoseconds
            if now - lastUpdate >= 80_000_000 || totalBytesWritten == bytes {
                progress(totalBytesWritten, total, "downloading")
                lastUpdate = now
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        downloaded = Result {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: location, to: file)
            return file
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let callback = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        if let http = task.response as? HTTPURLResponse, error == nil, !tooLarge, let downloaded {
            if http.statusCode == 304 && !trusted {
                if let file = try? downloaded.get() { try? FileManager.default.removeItem(at: file) }
                callback?.resume(throwing: PdfFailure("network", "Cross-origin validation"))
            } else {
                callback?.resume(with: downloaded.map { ($0, http) })
            }
        } else {
            if let file = try? downloaded?.get() { try? FileManager.default.removeItem(at: file) }
            let failure = tooLarge ? PdfFailure("tooLarge", "PDF exceeds 1 GiB") :
                error ?? PdfFailure("network", "Missing response")
            callback?.resume(throwing: failure)
        }
    }
}

private struct Validators: Codable {
    var etag: String?
    var modified: String?
}

private struct DiskCache {
    private static let lock = NSLock()
    private static let budget = 128 * 1024 * 1024
    private let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("fpv-downloads", isDirectory: true)
    private let key: String
    private var file: URL { folder.appendingPathComponent(key + ".pdf") }
    private var index: URL { folder.appendingPathComponent(key + ".json") }

    init(_ identity: String) {
        key = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func validate(_ request: inout URLRequest) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard FileManager.default.fileExists(atPath: file.path), let data = try? Data(contentsOf: index),
              let saved = try? JSONDecoder().decode(Validators.self, from: data) else { return }
        request.setValue(saved.etag, forHTTPHeaderField: "If-None-Match")
        request.setValue(saved.modified, forHTTPHeaderField: "If-Modified-Since")
    }

    func read<T>(_ status: String, progress: DownloadProgress, open: (URL, Bool) throws -> T) throws -> T? {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let fm = FileManager.default
        guard fm.fileExists(atPath: index.path),
              let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
        let result = try open(file, false)
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        progress(Int64(size), Int64(size), status)
        return result
    }

    func store(_ temp: URL, length: Int, response: HTTPURLResponse) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let fm = FileManager.default
        let policy = response.value(forHTTPHeaderField: "Cache-Control")?.lowercased()
        guard length <= Self.budget, policy?.contains("no-store") != true else {
            try? fm.removeItem(at: index)
            try? fm.removeItem(at: file)
            return
        }
        let validators = Validators(etag: response.value(forHTTPHeaderField: "ETag"),
                                    modified: response.value(forHTTPHeaderField: "Last-Modified"))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if fm.fileExists(atPath: file.path) {
            _ = try fm.replaceItemAt(file, withItemAt: temp, options: .usingNewMetadataOnly)
        } else {
            try fm.moveItem(at: temp, to: file)
        }
        do {
            try JSONEncoder().encode(validators).write(to: index, options: .atomic)
        } catch {
            try? fm.removeItem(at: index)
            try? fm.removeItem(at: file)
            throw error
        }
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let entries = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
            .filter { $0.pathExtension == "pdf" && $0.lastPathComponent != file.lastPathComponent }
            .map { ($0, try $0.resourceValues(forKeys: keys)) }
            .sorted { ($0.1.contentModificationDate ?? .distantPast) > ($1.1.contentModificationDate ?? .distantPast) }
        var total = length
        for (i, entry) in entries.enumerated() {
            total += entry.1.fileSize ?? 0
            if i >= 15 || total > Self.budget {
                try? fm.removeItem(at: entry.0.deletingPathExtension().appendingPathExtension("json"))
                try? fm.removeItem(at: entry.0)
            }
        }
    }
}

func downloadPDF<T>(_ source: NetworkSource, identity: String, progress: @escaping DownloadProgress,
                    open: (URL, Bool) throws -> T) async throws -> T {
    guard let url = URL(string: source.uri), ["http", "https"].contains(url.scheme?.lowercased()) else {
        throw PdfFailure("argument", "Invalid network source")
    }
    let cache = source.cache ? DiskCache(identity) : nil
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
    for (name, value) in source.headers { request.setValue(value, forHTTPHeaderField: name) }
    cache?.validate(&request)
    let file: URL
    let http: HTTPURLResponse
    do {
        (file, http) = try await Transfer(progress: progress).run(request)
    } catch let failure as PdfFailure {
        throw failure
    } catch {
        try Task.checkCancellation()
        if let old = try cache?.read("offline", progress: progress, open: open) { return old }
        throw PdfFailure("network", "Could not download PDF")
    }
    defer { try? FileManager.default.removeItem(at: file) }
    try Task.checkCancellation()
    if http.statusCode == 304, let old = try cache?.read("validated", progress: progress, open: open) { return old }
    guard http.statusCode == 200 else { throw PdfFailure("network", "HTTP \(http.statusCode)") }
    let length = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    let result = try open(file, cache == nil)
    try Task.checkCancellation()
    try? cache?.store(file, length: length, response: http)
    progress(Int64(length), Int64(length), "downloaded")
    return result
}
