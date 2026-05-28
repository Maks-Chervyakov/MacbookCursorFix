// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MacbookCursorFix",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MacbookCursorFix", targets: ["MacbookCursorFix"]),
        .executable(name: "CursorMappingCoreChecks", targets: ["CursorMappingCoreChecks"]),
        .library(name: "CursorMappingCore", targets: ["CursorMappingCore"])
    ],
    targets: [
        .target(name: "CursorMappingCore"),
        .executableTarget(
            name: "MacbookCursorFix",
            dependencies: ["CursorMappingCore"]
        ),
        .executableTarget(
            name: "CursorMappingCoreChecks",
            dependencies: ["CursorMappingCore"],
            path: "Tests/CursorMappingCoreChecks"
        ),
        .testTarget(
            name: "CursorMappingCoreTests",
            dependencies: ["CursorMappingCore"],
            swiftSettings: [
                .unsafeFlags(["-F", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"])
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-F", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
                ])
            ]
        )
    ]
)
