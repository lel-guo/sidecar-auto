// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SidecarAuto",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "SidecarCoreKit", targets: ["SidecarCoreKit"]),
        .executable(name: "sidecar-auto", targets: ["sidecar-auto"])
    ],
    targets: [
        .target(
            name: "SidecarCoreKit",
            linkerSettings: [
                .linkedFramework("Cocoa"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "sidecar-auto",
            dependencies: ["SidecarCoreKit"]
        ),
        .executableTarget(
            name: "SidecarCoreKitTests",
            dependencies: ["SidecarCoreKit"],
            path: "Tests/SidecarCoreKitTests"
        )
    ]
)
