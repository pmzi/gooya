// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Gooya",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(name: "CTinyASR"),
        .executableTarget(
            name: "Gooya",
            dependencies: ["CTinyASR"],
            linkerSettings: [.unsafeFlags(["-Lvendor/lib", "-ltinyasr"])]
        ),
    ]
)
