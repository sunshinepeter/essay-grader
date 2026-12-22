// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "EssayGraderAdmin",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "EssayGraderAdmin", targets: ["EssayGraderAdmin"])
    ],
    targets: [
        .executableTarget(
            name: "EssayGraderAdmin",
            path: "Sources/EssayGraderAdmin"
        )
    ]
)
