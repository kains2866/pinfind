// swift-tools-version:5.10
import PackageDescription
import Foundation
let sparkle = ProcessInfo.processInfo.environment["PINFIND_SPARKLE"] == "1"
let updateTargets: [Target] = sparkle ? [.binaryTarget(
    name: "Sparkle",
    url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip",
    checksum: "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15"
)] : []
let runtimeLibrary = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Vendor/llama/lib").path
let package = Package(
    name: "Pinfind", platforms: [.macOS(.v14)],
    products: [.executable(name: "Pinfind", targets: ["Pinfind"]),
               .executable(name: "pinfind-semantic-worker", targets: ["SemanticWorker"]),
               .executable(name: "pinfind-cli", targets: ["pinfind-cli"])],
    targets: updateTargets + [
        .systemLibrary(name: "CLlama"),
        .target(name: "PinfindSemanticCore"),
        .target(name: "LlamaRuntime", dependencies: ["CLlama", "PinfindSemanticCore"], linkerSettings: [.unsafeFlags(["-L", runtimeLibrary])]),
        .executableTarget(name: "SemanticWorker", dependencies: ["LlamaRuntime", "PinfindSemanticCore"]),
        .target(name: "CPinfind", publicHeadersPath: "include"),
        .target(name: "PinfindCore", dependencies: ["CPinfind"]),
        .target(name: "PinfindApp", dependencies: sparkle ? ["PinfindCore", "Sparkle"] : ["PinfindCore"],
                resources: [.copy("Resources/Icons"), .copy("Resources/Guide"), .copy("Resources/TopicIcons")],
                swiftSettings: sparkle ? [.define("PINFIND_SPARKLE")] : [],
                linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "PinfindContent", dependencies: ["PinfindApp", "PinfindCore", "PinfindSemanticCore"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Pinfind", dependencies: ["PinfindApp", "PinfindContent"],
                          linkerSettings: sparkle ? [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])] : []),
        .executableTarget(name: "pinfind-cli", dependencies: ["PinfindCore"]),
        .testTarget(name: "PinfindCoreTests", dependencies: ["PinfindCore", "CPinfind"]),
        .testTarget(name: "PinfindUITests", dependencies: ["PinfindApp", "PinfindCore"],
                    swiftSettings: sparkle ? [.define("PINFIND_SPARKLE")] : []),
        .testTarget(name: "PinfindContentTests", dependencies: ["PinfindContent", "PinfindCore", "PinfindSemanticCore"], resources: [.copy("Fixtures")])
    ], swiftLanguageVersions: [.v5]
)
