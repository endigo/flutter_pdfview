import Flutter

/// Serves `plugins.endigo.io/pdf_documents`: documents opened without a viewer,
/// to draw regions of their pages and read their text. Called on the main thread.
final class FPVDocumentChannel {
    private let channel: FlutterMethodChannel
    private let bundlePath: (String) -> String?
    private var documents: [Int: FPVOpenDocument] = [:]
    private var nextDocumentId = 1
    private var isDetached = false

    init(messenger: FlutterBinaryMessenger, bundlePath: @escaping (String) -> String?) {
        channel = FlutterMethodChannel(name: "plugins.endigo.io/pdf_documents", binaryMessenger: messenger)
        self.bundlePath = bundlePath
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result: result)
        }
    }

    /// Closes every document. The engine is going away, so nothing is answered.
    func detach() {
        isDetached = true
        channel.setMethodCallHandler(nil)
        let open = documents.values
        documents = [:]
        open.forEach { $0.close {} }
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        let reply: FlutterResult = { [weak self] value in
            guard let self, !self.isDetached else { return }
            result(value)
        }
        switch call.method {
        case "isSupported":
            result(true)
        case "open":
            open(args, reply: reply)
        case "render":
            render(args, reply: reply)
        case "pageText":
            pageText(args, reply: reply)
        case "cancel":
            if let renderId = Self.integer(args["renderId"]) {
                document(args)?.cancel(renderId: renderId)
            }
            result(nil)
        case "close":
            close(args, reply: reply)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func open(_ args: [String: Any], reply: @escaping FlutterResult) {
        let source: FPVDocumentSource
        switch FPVDocumentSource.from(arguments: args, bundlePath: bundlePath) {
        case let .success(named):
            source = named
        case let .failure(failure):
            reply(failure.flutterError)
            return
        }
        FPVOpenDocument.open(source, password: args["password"] as? String) { [weak self] opened in
            switch opened {
            case let .success(document):
                guard let self, !self.isDetached else {
                    document.close {}
                    return
                }
                let id = self.nextDocumentId
                self.nextDocumentId += 1
                self.documents[id] = document
                reply(["id": id, "pageSizes": document.pageSizesData, "hasText": true])
            case let .failure(failure):
                reply(failure.flutterError)
            }
        }
    }

    private func render(_ args: [String: Any], reply: @escaping FlutterResult) {
        guard let document = document(args), let renderId = Self.integer(args["renderId"]) else {
            reply(FPVDocumentFailure.closed.flutterError)
            return
        }
        switch FPVRenderRequest.from(args, pageCount: document.pageSizes.count) {
        case let .success(request):
            document.render(request, renderId: renderId) { drawn in
                switch drawn {
                case let .success(pixels):
                    reply(pixels.map { FlutterStandardTypedData(bytes: $0) })
                case let .failure(failure):
                    reply(failure.flutterError)
                }
            }
        case let .failure(failure):
            reply(failure.flutterError)
        }
    }

    private func pageText(_ args: [String: Any], reply: @escaping FlutterResult) {
        guard let document = document(args) else {
            reply(FPVDocumentFailure.closed.flutterError)
            return
        }
        guard let pageIndex = Self.integer(args["pageIndex"]), document.pageSizes.indices.contains(pageIndex) else {
            reply(FPVDocumentFailure(
                error: .invalidArgument,
                message: "pageIndex must be in 0..<\(document.pageSizes.count)."
            ).flutterError)
            return
        }
        document.readText(ofPage: pageIndex) { read in
            switch read {
            case let .success(text):
                reply(text.map)
            case let .failure(failure):
                reply(failure.flutterError)
            }
        }
    }

    private func close(_ args: [String: Any], reply: @escaping FlutterResult) {
        guard let id = Self.integer(args["id"]), let document = documents.removeValue(forKey: id) else {
            reply(nil)
            return
        }
        document.close { reply(nil) }
    }

    private func document(_ args: [String: Any]) -> FPVOpenDocument? {
        Self.integer(args["id"]).flatMap { documents[$0] }
    }

    private static func integer(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue
    }
}
