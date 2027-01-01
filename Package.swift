// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "docker-wrapper",
    platforms: [.macOS(.v14)],
    products: [.library(name: "DockerClient", targets: ["DockerClient"])],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "1.0.3")],
    targets: [
        .target(name: "DockerClient", dependencies: [.product(name: "Subprocess", package: "swift-subprocess")]),
        .testTarget(name: "DockerClientTests", dependencies: ["DockerClient"]),
    ]
)
