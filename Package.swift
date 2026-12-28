// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NexaDownloader",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "NexaDownloader", targets: ["NexaDownloaderApp"]),
        .executable(name: "NexaDownloaderHost", targets: ["NativeMessagingHost"]),
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "NexaDownloaderApp",
            path: "Sources/NexaDownloaderApp",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "NativeMessagingHost",
            path: "Sources/NativeMessagingHost"
        ),
    ]
)
