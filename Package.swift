// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "jmux",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.18.0")
    ],
    targets: [
        .executableTarget(
            name: "jmux",
            dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")],
            path: "Sources/jmux"
        ),
        .executableTarget(
            name: "jmuxd",
            dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")],
            path: "Sources/jmuxd"
        ),
        // Touches and keys for the simulator pane, through Xcode's SimulatorKit (loaded at run time).
        .executableTarget(
            name: "jmux-simhid",
            path: "Sources/jmux-simhid",
            linkerSettings: [.linkedFramework("Foundation"), .linkedFramework("CoreGraphics")]
        ),
        // Reads and drives Mac apps through the Accessibility API, for `jmux mac`.
        .executableTarget(
            name: "jmux-ax",
            path: "Sources/jmux-ax",
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("ApplicationServices")]
        )
    ]
)
