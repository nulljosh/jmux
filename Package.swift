// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "vmux",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.18.0")
    ],
    targets: [
        .executableTarget(
            name: "vmux",
            dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")],
            path: "Sources/vmux"
        )
    ]
)
