# FieldVisitTracker — Assignment summary

FieldVisitTracker records shop visits on an iPhone and keeps them available when the network is unavailable. Today's Visits shows each visit's outcome, time and synchronization status.

## Features and design

- Add a shop name, outcome and notes with required-name validation.
- Store visits in SwiftData before requesting synchronization. The persistent store survives app relaunches.
- Observe network path changes with NWPathMonitor. The coordinator requests synchronization when the path becomes available and restarts monitoring when the app becomes active.
- A single SyncManager worker submits visits through URLSession. The visit UUID is the idempotency key, and a matching receipt is required before marking a visit Synced.
- Transient failures retain the visit and persist a retry date. Exponential delays start at 2 seconds and cap at 300 seconds. Permanent failures remain Failed locally.

The app uses SwiftUI, SwiftData, Swift concurrency, the Network framework and XCTest. MVVM keeps presentation separate from persistence and synchronization. AppDependencies supplies shared services, and immutable snapshots cross actor boundaries.

## Verification

The Xcode simulator build and the Swift package XCTest suite are described in [README.md](README.md). The package tests cover disk persistence, reconnect behavior, duplicate prevention, cancellation, retry scheduling, API responses and observable UI state. The package does not run SwiftUI rendering or the live iOS network monitor.

The final Xcode simulator build succeeded. The macOS Swift package ran 30 XCTest cases with zero failures. The reconnect regression test verified automatic state updates and synchronization using a mock network monitor. Live connectivity and screen rendering still require manual verification.

## Codex usage disclosure

Codex assisted with the final code review, build and test execution, and preparation of the repository documentation. The app's implementation and any other AI assistance should be disclosed according to the assignment's rules.

## Suggested submission message

Hello,

Please find my FieldVisitTracker assignment. The native iOS app records visits locally, synchronizes them when connectivity returns and retries transient failures. It uses SwiftUI, SwiftData and Swift concurrency with MVVM. The README includes setup and test instructions, and this document includes the demonstration checklist and verification summary.

Thank you.

## Limitations and future work

The API is an in-process mock and its server-side records disappear when the process exits. A production service would need durable idempotency records. iOS may suspend the app in the background, and synchronization resumes when it becomes active. Permanent failures have no manual retry action. Future work could include a real API, UI tests and accessibility audits.

## Screen recording checklist

1. Launch the app in an iPhone simulator or on a device and show Today's Visits.
2. Open Add Visit, demonstrate required-name validation, then enter a shop name, outcome and notes and save.
3. Show the saved row and its status. Relaunch the app to demonstrate persistence.
4. On a physical device, disable connectivity and wait for Offline. Add another visit and show its Pending status.
5. Restore connectivity and show Online, followed by Syncing and Synced without refreshing. The mock may finish too quickly to capture Syncing.
6. Show the final saved visits. If a simulator continues to report its host's network path, use a physical device for the connectivity demonstration.
