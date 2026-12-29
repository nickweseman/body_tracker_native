// swift-tools-version: 6.0
import PackageDescription

// Apple platforms ship an SQLite3 module; Linux (where the tests run) needs one described.
#if os(Linux)
let sqlite: [Target] = [.systemLibrary(name: "CSQLite", providers: [.apt(["libsqlite3-dev"])])]
let sqliteDependency: [Target.Dependency] = ["CSQLite"]
#else
let sqlite: [Target] = []
let sqliteDependency: [Target.Dependency] = []
#endif

let package = Package(
    name: "BodyCore",
    platforms: [.iOS(.v18), .watchOS(.v11), .macOS(.v15)],
    products: [.library(name: "BodyCore", targets: ["BodyCore"])],
    targets: sqlite + [
        .target(name: "BodyCore", dependencies: sqliteDependency),
        .testTarget(name: "BodyCoreTests", dependencies: ["BodyCore"], resources: [.copy("Fixtures")]),
    ]
)
