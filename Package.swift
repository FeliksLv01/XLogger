// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "XLogger",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "XLogger", targets: ["XLogger"])
    ],
    dependencies: [
        .package(url: "https://github.com/CocoaLumberjack/CocoaLumberjack.git", from: "3.8.5"),
        // ZipArchive 2.5 raised its minimum to iOS 15.5.
        .package(url: "https://github.com/ZipArchive/ZipArchive.git", .upToNextMinor(from: "2.4.3"))
    ],
    targets: [
        .binaryTarget(name: "mars", path: "XCFrameworks/mars.xcframework"),
        .target(
            name: "XLogger",
            dependencies: [
                "mars",
                .product(name: "CocoaLumberjack", package: "CocoaLumberjack"),
                .product(name: "ZipArchive", package: "ZipArchive")
            ],
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedLibrary("z"),
                .linkedFramework("SystemConfiguration")
            ]
        ),
        .testTarget(
            name: "XLoggerTests",
            dependencies: [
                "XLogger",
                .product(name: "CocoaLumberjack", package: "CocoaLumberjack"),
                .product(name: "ZipArchive", package: "ZipArchive")
            ]
        )
    ],
    cxxLanguageStandard: .cxx17
)
