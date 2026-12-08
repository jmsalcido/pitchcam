// swift-tools-version:6.0
import PackageDescription
import Foundation

// Embed Info.plist (camera/mic usage strings) into the CLI binary.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "pitchcam",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "pitchcam",
            path: "Sources/pitchcam",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "\(root)/Support/Info.plist",
                ])
            ]
        )
    ]
)
