// swift-tools-version: 6.0
import CryptoKit
import Foundation
import PackageDescription

let engine = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Engine")
let manifest = engine.appendingPathComponent("sha256.json")
guard FileManager.default.fileExists(atPath: manifest.path) else {
    fatalError("Missing FpvEngine. Run npm run prepare:ios in @endigo/react-native-pdfview before resolving packages.")
}
let checksums = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: manifest))
for slice in ["ios-arm64", "ios-arm64_x86_64-simulator"] {
    let file = engine.appendingPathComponent("FpvEngine.xcframework/\(slice)/FpvEngine.framework/FpvEngine")
    let digest = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    guard digest == checksums[slice] else { fatalError("Wrong SHA-256 for FpvEngine \(slice)") }
}

let package = Package(
    name: "RNPdfView",
    platforms: [.iOS("15.1")],
    products: [.library(name: "RNPdfView", targets: ["RNPdfView"])],
    // React Native resolves paths from ios/build/generated/autolinking/libs/RNPdfView.
    dependencies: [
        .package(name: "ReactNative", path: "../../../../xcframeworks"),
        .package(name: "React-GeneratedCode", path: "../../../ios"),
    ],
    targets: [
        .binaryTarget(name: "FpvEngine", path: "Engine/FpvEngine.xcframework"),
        .systemLibrary(name: "PdfEngineABI", path: "EngineABI"),
        .systemLibrary(name: "PdfReaderAPI", path: "ReaderAPI"),
        .target(
            name: "RNPdfReader",
            dependencies: ["PdfReaderAPI", "PdfEngineABI", "FpvEngine"],
            path: ".",
            exclude: ["Bridge", "ReaderAPI", "Engine", "EngineABI", "framework.cjs"],
            resources: [.copy("PrivacyInfo.xcprivacy")]
        ),
        .target(
            name: "RNPdfView",
            dependencies: [
                "RNPdfReader",
                "PdfReaderAPI",
                .product(name: "ReactHeaders", package: "ReactNative"),
                .product(name: "ReactNativeHeaders", package: "ReactNative"),
                .product(name: "ReactNativeDependenciesHeaders", package: "ReactNative"),
                .product(name: "ReactAppHeaders", package: "React-GeneratedCode"),
            ],
            path: "Bridge",
            publicHeadersPath: ".",
            cxxSettings: [
                .define("RCT_NEW_ARCH_ENABLED", to: "1"),
                .define("DEBUG", .when(configuration: .debug)),
                .define("NDEBUG", .when(configuration: .release)),
            ]
        ),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx20
)
