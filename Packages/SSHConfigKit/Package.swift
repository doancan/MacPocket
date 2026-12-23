// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "SSHConfigKit",
    // The compiler then writes the localizable keys it sees next to its objects (scripts/check/localizations.sh).
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "SSHConfigKit", targets: ["SSHConfigKit"]),
    ],
    targets: [
        .target(name: "SSHConfigKit"),
        .testTarget(name: "SSHConfigKitTests", dependencies: ["SSHConfigKit"]),
    ]
)
