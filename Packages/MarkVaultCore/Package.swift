// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MarkVaultCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "MarkVaultCore", targets: ["MarkVaultCore"])],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.7.3")],
    targets: [
        .target(name: "MarkVaultCore", dependencies: [.product(name: "Markdown", package: "swift-markdown")]),
        .testTarget(name: "MarkVaultCoreTests", dependencies: ["MarkVaultCore"])
    ]
)
