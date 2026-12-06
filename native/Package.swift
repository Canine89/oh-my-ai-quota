// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "QuotaMeter",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "QuotaMeter", targets: ["QuotaMeter"])
    ],
    targets: [
        .executableTarget(
            name: "QuotaMeter",
            path: "Sources/QuotaMeter",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("WebKit"),
                .linkedFramework("UserNotifications"),
                .linkedLibrary("sqlite3")
            ]
        )
    ]
)
