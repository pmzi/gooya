// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Gooya",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(name: "CTinyASR"),
        .target(name: "InputLink"),
        .executableTarget(name: "GooyaInput", dependencies: ["InputLink"]),
        .executableTarget(
            name: "Gooya",
            dependencies: ["CTinyASR", "InputLink"],
            linkerSettings: [.unsafeFlags(["-Lvendor/lib", "-ltinyasr"])]
        ),
    ]
)
