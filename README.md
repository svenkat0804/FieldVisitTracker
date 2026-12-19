# FieldVisitTracker

FieldVisitTracker is a native iOS application for recording shop visits in the field. Visits are saved on the device first and synchronized when a network path is available.

## Features

- View visits created during the current local calendar day.
- Add a shop name, outcome and notes with input validation.
- See Pending, Syncing, Synced and Failed states, plus the connection state.
- Keep visits in SwiftData across launches and while offline.
- Retry transient failures with capped exponential backoff.
- Prevent overlapping sync workers and use the visit UUID as the API idempotency key.

## Technology

- Swift and SwiftUI
- SwiftData for local persistence
- MVVM and initializer-based dependency injection
- Swift concurrency, actors and async/await
- URLSession for API requests
- Network framework and NWPathMonitor for connectivity
- XCTest through Swift Package Manager

The project uses Apple frameworks and has no third-party dependencies.

See [SUBMISSION.md](SUBMISSION.md) for the assignment summary and recording checklist.

## Architecture

SwiftUI views render state and forward user actions to main-actor ViewModels. ViewModels use the VisitRepository and VisitSynchronizing abstractions.

    SwiftUI → ViewModels → VisitRepository → SwiftData
                         ↘ NetworkSyncCoordinator → SyncManager
                              ↑                       ├─ VisitAPIClient → mock API
                         NWPathMonitor                └─ VisitRepository

AppDependencies creates one shared container, repository, API client, sync manager and network coordinator. The repository is a SwiftData model actor. Immutable VisitSnapshot values cross actor boundaries without exposing live SwiftData models.

## Offline-first persistence

Saving inserts a Pending visit into the persistent SwiftData store before requesting synchronization. Failed requests leave the visit on disk. Status and retry metadata are saved separately through the repository. Today's list uses the device's local calendar boundaries.

## Network and synchronization

1. The network monitor starts on launch or when the app becomes active.
2. The coordinator waits for the initial path state. Offline visits remain local.
3. An online transition requests work from the sync manager. New saves also request work when online.
4. A single worker fetches eligible visits and submits them through URLSession.
5. A confirmed receipt marks the visit Synced. Updates refresh the list through an asynchronous stream.
6. Going offline or entering the background cancels monitoring-related sync work. Foregrounding starts monitoring again.

An available network path permits a request. The server response determines success.


## Retry policy

Transient network errors, HTTP 408, 429 and 5xx responses are retried. Delays start at 2 seconds and double up to 300 seconds. The failure count and next retry date are persisted. On launch or reconnection, eligible visits are processed and future retries are scheduled. Permanent failures remain Failed without an automatic retry date.

## Project structure

    FieldVisitTracker/
      AppDependencies.swift          Shared dependency composition
      AppModelContainer.swift        Persistent SwiftData configuration
      FieldVisitTrackerApp.swift     App entry and scene lifecycle
      Models/                        Visit, snapshots and enums
      Persistence/                   Repository protocol and SwiftData actor
      Services/
        API/                         URLSession client and local mock service
        Network/                     Path monitor and sync coordination
        Sync/                        Sync worker and retry policy
      ViewModels/                    Main-actor UI state and validation
      Views/                         SwiftUI screens and presentation
    FieldVisitTrackerTests/          XCTest unit and integration tests
    FieldVisitTracker.xcodeproj/      Xcode application project
    Package.swift                    Shared-source test package

## Requirements and setup

- Verified with Xcode 27.2.
- Minimum deployment target is iOS 17.
- Use an Xcode installation that supports the project format and has an iOS Simulator runtime installed.

1. Open FieldVisitTracker.xcodeproj in Xcode.
2. Select the FieldVisitTracker scheme and an iPhone simulator.
3. Build and run with Command-R.
4. Add a visit and observe its status. The local mock normally responds successfully after a short delay.

For an unsigned simulator build from the project directory

    xcodebuild -project FieldVisitTracker.xcodeproj -scheme FieldVisitTracker \
      -configuration Debug -destination 'generic/platform=iOS Simulator' \
      CODE_SIGNING_ALLOWED=NO build

For a physical device, select a signing team and an appropriate bundle identifier in Xcode.

## Tests

Run from the project directory with the Xcode command-line tools selected

    swift test

The Swift package compiles the shared model, repository, service and ViewModel source files for macOS XCTest. It does not run the SwiftUI screens or the live iOS network monitor. The suite includes API, retry, sync, connectivity and disk-backed integration checks. The Xcode app scheme currently has no separate XCTest target.

## Mock API

The app uses an ephemeral URLSession with a custom URLProtocol that routes the mock endpoint to an in-process service. The service can simulate delays, HTTP errors, network errors and a lost response. Requests include the visit UUID as an idempotency key. Repeated identical submissions return the existing receipt, and conflicting payloads are rejected.

Replace the injected VisitAPIProviding implementation and endpoint to connect a real service.

## Known limitations

- The mock service and its idempotency records live in memory and reset when the process exits. A real server must persist idempotency records.
- iOS may suspend the app in the background. Synchronization resumes when the app becomes active. No background task scheduling is included.
- Permanent failures have no manual retry action in the current UI.
- The test package uses a mock network monitor. Real connectivity changes and SwiftUI rendering require simulator or device checks.
- Swift 5 language mode is configured. Complete concurrency diagnostics report SwiftData/Foundation key-path warnings relevant to a future Swift 6 migration.

## Future improvements

- Connect a production API with durable server-side idempotency.
- Add iOS UI tests and accessibility audits on representative devices.
- Review Swift 6 migration diagnostics as SDK support evolves.
