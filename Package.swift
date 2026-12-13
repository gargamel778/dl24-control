// swift-tools-version:5.10
// DL24 Control: a macOS app for the ATORCH DL24P electronic load running BW150 firmware,
// over USB HID or over Wi-Fi through the ESPHome module (local tool, not published).
import PackageDescription

let package = Package(
    name: "DL24Control",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DL24Core", path: "Sources/DL24Core"),
        .executableTarget(
            name: "DL24Control",
            dependencies: ["DL24Core"],
            path: "Sources/DL24Control",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("Security")]
        ),
        .testTarget(name: "DL24CoreTests", dependencies: ["DL24Core"], path: "Tests/DL24CoreTests"),
    ]
)
