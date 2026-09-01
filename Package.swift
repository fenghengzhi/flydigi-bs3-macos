// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "BS3Controller",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "BS3Core", targets: ["BS3Core"]),
        .executable(name: "BS3Controller", targets: ["BS3Controller"]),
        .executable(name: "BS3LoginHelper", targets: ["BS3LoginHelper"]),
        .executable(name: "bs3ctl", targets: ["bs3ctl"]),
    ],
    targets: [
        .target(
            name: "BS3Core",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(
            name: "BS3Controller",
            dependencies: ["BS3Core"],
            linkerSettings: [.linkedFramework("ServiceManagement")]
        ),
        .executableTarget(name: "BS3LoginHelper"),
        .executableTarget(
            name: "bs3ctl",
            dependencies: ["BS3Core"]
        ),
        .executableTarget(
            name: "BS3CoreTests",
            dependencies: ["BS3Core"]
        ),
    ]
)
