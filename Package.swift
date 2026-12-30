// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Gallery",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Gallery", targets: ["GalleryApp"])],
    targets: [
        .target(name: "GalleryCore"),
        .target(name: "GalleryNative", publicHeadersPath: "include", cSettings: [.unsafeFlags(["-fobjc-arc"])], linkerSettings: [
            .linkedFramework("AppKit"), .linkedFramework("ApplicationServices")
        ]),
        // Limit specialization of SwiftUI view trees in the shipped executable.
        // Keep the bitmap, matching and import algorithms in GalleryCore at -O.
        .executableTarget(name: "GalleryApp", dependencies: ["GalleryCore", "GalleryNative"],
            swiftSettings: [.unsafeFlags(["-Osize"], .when(configuration: .release))],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-dead_strip"], .when(configuration: .release))]),
        .executableTarget(name: "GalleryChecks", dependencies: ["GalleryCore"], path: "Tests/GalleryCoreTests")
    ]
)
