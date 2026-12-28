// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Goya",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(name: "CTinyASR"),
        .executableTarget(
            name: "Goya",
            dependencies: ["CTinyASR"],
            linkerSettings: [.unsafeFlags(["-Lvendor/lib", "-ltinyasr"])]
        ),
    ]
)
