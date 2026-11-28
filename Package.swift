// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ExamPreparation",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "ExamPreparation"),
        .testTarget(name: "ExamPreparationTests", dependencies: ["ExamPreparation"])
    ]
)
