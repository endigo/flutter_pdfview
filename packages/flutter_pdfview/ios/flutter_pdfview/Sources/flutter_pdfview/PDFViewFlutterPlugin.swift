import Flutter

/// Entry point registered by Flutter's generated plugin registrant.
///
/// The Objective-C name is pinned to `FLTPDFViewFlutterPlugin` because that is
/// the `pluginClass` declared in `pubspec.yaml`; `GeneratedPluginRegistrant`
/// looks the class up under exactly that name.
@objc(FLTPDFViewFlutterPlugin)
public final class PDFViewFlutterPlugin: NSObject, FlutterPlugin {
    private let documents: FPVDocumentChannel

    private init(documents: FPVDocumentChannel) {
        self.documents = documents
    }

    public static func register(with registrar: FlutterPluginRegistrar) {
        let bundlePath = { (asset: String) in
            Bundle.main.path(forResource: registrar.lookupKey(forAsset: asset), ofType: nil)
        }
        let pdfViewFactory = PDFViewFactory(
            messenger: registrar.messenger(),
            assetKeyLookup: { registrar.lookupKey(forAsset: $0) }
        )
        registrar.register(pdfViewFactory, withId: "plugins.endigo.io/pdfview")
        // Published so that the engine tells it when it detaches.
        registrar.publish(PDFViewFlutterPlugin(
            documents: FPVDocumentChannel(messenger: registrar.messenger(), bundlePath: bundlePath)
        ))
    }

    public func detachFromEngine(for _: FlutterPluginRegistrar) {
        documents.detach()
    }
}
