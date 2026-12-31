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
    name: "FoxFind", platforms: [.macOS(.v14)],
    products: [.executable(name: "FoxFind", targets: ["FoxFind"]),
               .executable(name: "foxfind-semantic-worker", targets: ["SemanticWorker"]),
               .executable(name: "foxfind-cli", targets: ["foxfind-cli"])],
    targets: updateTargets + [
        .systemLibrary(name: "CLlama"),
        .target(name: "FoxFindSemanticCore"),
        .target(name: "LlamaRuntime", dependencies: ["CLlama", "FoxFindSemanticCore"], linkerSettings: [.unsafeFlags(["-L", runtimeLibrary])]),
        .executableTarget(name: "SemanticWorker", dependencies: ["LlamaRuntime", "FoxFindSemanticCore"]),
        .target(name: "CFoxFind", publicHeadersPath: "include"),
        .target(name: "FoxFindCore", dependencies: ["CFoxFind"]),
        .target(name: "FoxFindApp", dependencies: sparkle ? ["FoxFindCore", "Sparkle"] : ["FoxFindCore"],
                resources: [.copy("Resources/Icons"), .copy("Resources/Guide"), .copy("Resources/TopicIcons")],
                swiftSettings: sparkle ? [.define("PINFIND_SPARKLE")] : [],
                linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "FoxFindContent", dependencies: ["FoxFindApp", "FoxFindCore", "FoxFindSemanticCore"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "FoxFind", dependencies: ["FoxFindApp", "FoxFindContent"],
                          linkerSettings: sparkle ? [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])] : []),
        .executableTarget(name: "foxfind-cli", dependencies: ["FoxFindCore"]),
        .testTarget(name: "FoxFindCoreTests", dependencies: ["FoxFindCore", "CFoxFind"]),
        .testTarget(name: "FoxFindUITests", dependencies: ["FoxFindApp", "FoxFindCore"]),
        .testTarget(name: "FoxFindContentTests", dependencies: ["FoxFindContent", "FoxFindCore", "FoxFindSemanticCore"], resources: [.copy("Fixtures")])
    ], swiftLanguageVersions: [.v5]
)
