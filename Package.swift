// swift-tools-version:6.2

import PackageDescription
import Foundation

#if arch(x86_64)
// Docker and Ubuntu release system uses `march=skylake`
let mArch = ProcessInfo.processInfo.environment["MARCH_SKYLAKE"] == "TRUE" ? ["-march=skylake"] : ["-march=native"]
#else
let mArch: [String] = []
#endif

/// Release flags for the library targets `OmFileIO` and `OmTime`. Cross-module optimisation lets `App` inline and
/// specialise their generic helpers (`asyncMap`, file system and time types) instead of calling unspecialised
/// generic code. Overflow and precondition checks stay on (no `-Ounchecked`): these targets also hold file and S3 code.
let cmoFlags: [PackageDescription.SwiftSetting] = [
    .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release))
]

let swiftFlags: [PackageDescription.SwiftSetting] = [
    .unsafeFlags(["-cross-module-optimization", "-Ounchecked"],
    .when(configuration: .release))
]

/// `no-omit-frame-pointer` is required for back-tracing https://github.com/swiftlang/swift/blob/main/docs/Backtracing.rst#frame-pointers
let cFlags = [PackageDescription.CSetting.unsafeFlags(["-O3", "-Wall", "-Werror", "-fno-math-errno", "-fno-trapping-math", "-freciprocal-math", "-ffp-contract=fast", "-fno-omit-frame-pointer"] + mArch)]

/// Conditional support for Apache Arrow Parquet files
let enableParquet = ProcessInfo.processInfo.environment["ENABLE_PARQUET"] == "TRUE"

let enableBenchmarks = ProcessInfo.processInfo.environment["ENABLE_BENCHMARKS"] == "1"

let package = Package(
    name: "OpenMeteoApi",
    platforms: [
        .macOS(.v26)
    ],
    dependencies: [
        .package(url: "https://github.com/vapor/vapor.git", from: "4.89.0"),
        .package(url: "https://github.com/open-meteo/swift-zarr.git", from: "0.2.1"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.1.1"),
        .package(url: "https://github.com/apple/swift-async-algorithms", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.3.1"),
        .package(url: "https://github.com/apple/swift-numerics", from: "1.0.0"),
        .package(url: "https://github.com/open-meteo/sdk.git", from: "1.31.1"),
        .package(url: "https://github.com/open-meteo/om-file-format.git", revision: "3ea30afc395c7de4023e856e365dff77429c8fb6"), // Because unsafe C flags are set, tagged releases cannot be used
        // .package(path: "../openmeteo-sdk-fork"),  // local forked version
        //.package(url: "https://github.com/open-meteo/sdk.git", branch: "add_ecmwf_long_window"),
        .package(url: "https://github.com/patrick-zippenfenig/curl-swift.git", from: "1.0.1"),
        //.package(url: "https://github.com/patrick-zippenfenig/SwiftParallelBzip2", from: "0.0.10"), -> code is embedded because linux release build crashes otherwise...
        //.package(url: "/Users/patrick/Documents/curl-swift", branch: "main"),
        .package(url: "https://github.com/patrick-zippenfenig/SwiftNetCDF.git", from: "1.2.0"),
        .package(url: "https://github.com/patrick-zippenfenig/SwiftTimeZoneLookup.git", from: "1.0.8"),
        .package(url: "https://github.com/patrick-zippenfenig/SwiftEccodes.git", from: "1.1.1"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.68.0"),
        .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.37.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.17.0"),
        .package(url: "https://github.com/apple/swift-collections.git", from: "1.7.5"),
        .package(url: "https://github.com/apple/swift-system.git", from: "1.8.1"),
        //.package(url: "https://github.com/SimplyDanny/SwiftLintPlugins", from: "0.59.1")
    ] + (enableParquet ? [
        .package(url: "https://github.com/patrick-zippenfenig/SwiftArrowParquet.git", from: "1.0.3")
    ] : []),
    targets: [
        .target(
            name: "ReducedLatLon",
            dependencies: [.product(name: "OmFileFormat", package: "om-file-format")],
            swiftSettings: swiftFlags
        ),
        .testTarget(
            name: "ReducedLatLonTests",
            dependencies: [
                .target(name: "ReducedLatLon"),
                .product(name: "OmFileFormat", package: "om-file-format")
            ]
        ),
        .target(
            name: "App",
            dependencies: [
                .target(name: "ReducedLatLon"),
                .product(name: "SwiftZarr", package: "swift-zarr"),
                .product(name: "Vapor", package: "vapor"),
                .product(name: "Atomics", package: "swift-atomics"),
                .product(name: "Collections", package: "swift-collections"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "OpenMeteoSdk", package: "sdk"),
                .product(name: "SwiftNetCDF", package: "SwiftNetCDF"),
                .product(name: "SwiftTimeZoneLookup", package: "SwiftTimeZoneLookup"),
                .product(name: "SwiftEccodes", package: "SwiftEccodes"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "_NIOFileSystem", package: "swift-nio"),
                .target(name: "Lbzip2"),
                "CHelper",
                //.product(name: "SwiftParallelBzip2", package: "SwiftParallelBzip2"),
                .product(name: "OmFileFormat", package: "om-file-format"),
                .product(name: "curl-swift", package: "curl-swift"),
                .product(name: "AsyncAlgorithms", package: "swift-async-algorithms"),
                "CZlib",
                "OmFileIO",
                "OmTime",
            ] + (enableParquet ? [
                .product(name: "SwiftArrowParquet", package: "SwiftArrowParquet")
            ] : []),
            cSettings: cFlags,
            swiftSettings: swiftFlags
                + (enableParquet ? [.define("ENABLE_PARQUET")] : [])
                + (enableBenchmarks ? [.define("FORECAST_BENCHMARK")] : []),
            plugins: [
                .plugin(name: "GitVersionPlugin")
            ]
            //plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")]
        ),
        .target(
            name: "OmFileIO",
            dependencies: [
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "Collections", package: "swift-collections"),
                .product(name: "SystemPackage", package: "swift-system"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOFoundationCompat", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOConcurrencyHelpers", package: "swift-nio"),
                .product(name: "_NIOFileSystem", package: "swift-nio"),
                .product(name: "OmFileFormat", package: "om-file-format"),
                .product(name: "Crypto", package: "swift-crypto"),
                "OmFileIOC",
                "OmTime"
            ],
            swiftSettings: cmoFlags + (enableBenchmarks ? [.define("FORECAST_BENCHMARK")] : [])
        ),
        .target(name: "OmTime", swiftSettings: cmoFlags),
        .target(name: "OmFileIOC"),
        .target(
            name: "Lbzip2"
        ),
        .systemLibrary(
            name: "CZlib",
            pkgConfig: "zlib",
            providers: [.brew(["zlib"]), .apt(["libz-dev"]), .yum(["zlib-devel"])]
        ),
        .target(
            name: "CHelper",
            cSettings: cFlags,
            swiftSettings: swiftFlags
        ),
        .executableTarget(
            name: "GitVersionGenerator",
            path: "Tools/GitVersionGenerator"
        ),
        .plugin(
            name: "GitVersionPlugin",
            capability: .buildTool(),
            dependencies: [
                "GitVersionGenerator"
            ]
        ),
        .executableTarget(
            name: "openmeteo-api",
            dependencies: [.target(name: "App")]
        ),
        .testTarget(
            name: "AppTests",
            dependencies: [
                .target(name: "ReducedLatLon"),
                .target(name: "App"),
                .product(name: "Numerics", package: "swift-numerics"),
                .product(name: "VaporTesting", package: "vapor")
            ]
        ),
        .testTarget(
            name: "OmFileIOTests",
            dependencies: [
                .target(name: "OmFileIO"),
                .product(name: "OmFileFormat", package: "om-file-format"),
                .product(name: "Vapor", package: "vapor")
            ]
        ),
        .testTarget(
            name: "OmTimeTests",
            dependencies: [
                .target(name: "OmTime")
            ]
        ),
    ]
)

// Keep the benchmark runner and its instrumentation out of production builds.
if enableBenchmarks {
    package.dependencies.append(.package(url: "https://github.com/ordo-one/benchmark.git", exact: "1.44.1"))
    package.targets.append(.executableTarget(
        name: "Forecast",
        dependencies: ["App", .product(name: "Benchmark", package: "benchmark")],
        path: "Benchmarks/Forecast",
        plugins: [.plugin(name: "BenchmarkPlugin", package: "benchmark")]
    ))
}
