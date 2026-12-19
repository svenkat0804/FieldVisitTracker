// swift-tools-version: 5.9
import PackageDescription

// Runs the shared model and API tests on macOS without an iOS simulator.
let package = Package(
    name: "FieldVisitTrackerCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    targets: [
        .target(
            name: "FieldVisitTrackerCore",
            path: "FieldVisitTracker",
            exclude: [
                "AppDependencies.swift", "AppModelContainer.swift", "FieldVisitTrackerApp.swift",
                "Assets.xcassets", "Views"
            ],
            sources: ["Models", "Persistence", "Services/API", "Services/Sync", "Services/Network", "ViewModels"]
        ),
        .testTarget(
            name: "FieldVisitTrackerCoreTests",
            dependencies: ["FieldVisitTrackerCore"],
            path: "FieldVisitTrackerTests"
        )
    ]
)
