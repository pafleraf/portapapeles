// swift-tools-version:5.9
// Solo para las pruebas (`swift test`). La app se sigue compilando con compilar.sh.
import PackageDescription

let package = Package(
    name: "Portapapeles",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "PortapapelesCore",
            path: "Sources",
            exclude: ["main.swift"]
        ),
        .testTarget(
            name: "PortapapelesTests",
            dependencies: ["PortapapelesCore"],
            path: "Tests"
        ),
    ]
)
