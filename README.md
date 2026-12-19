# OpenRUM iOS SDK

Native Swift SDK for monitoring iOS 15+ applications with self-hosted [OpenRUM](https://github.com/open-rum/openrum).

## Features

- **Zero third-party dependencies** — pure Apple system frameworks (`Foundation`, `UIKit`, `SwiftUI`, `Network`, `MetricKit`, `QuartzCore`, `zlib`).
- **Crash & Hang reliability** — chained `NSUncaughtExceptionHandler`, async-signal-safe POSIX signal capture (`SIGABRT`, `SIGSEGV`, `SIGBUS`, `SIGILL`, `SIGTRAP`, `SIGFPE`), `MetricKit` crash/hang diagnostics, and main-thread App Hang watchdog.
- **Offline-safe atomic queue** — bounded disk queue (`10 MB` / `100` files) that delivers crash envelopes first, pauses offline, and honors `Retry-After` and storage-pressure backpressure.
- **Automatic API & Mobile Vitals** — `URLProtocol` API instrumentation with W3C `traceparent` propagation, `sysctl`-based cold/warm startup measurement, and ProMotion-aware `CADisplayLink` frame rate vitals.
- **App Store ready** — bundled `PrivacyInfo.xcprivacy` manifest with `NSPrivacyTracking = false`.

## Installation

### Swift Package Manager

Add `https://github.com/open-rum/openrum-ios.git` in Xcode (**File → Add Package Dependencies…**) or in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/open-rum/openrum-ios.git", from: "0.1.0")
]
```

### Quick Start

```swift
import OpenRUM

OpenRUM.start { options in
    options.dsn = "https://YOUR_PUBLIC_KEY@rum.example.com/ingest/v1/envelope"
    options.environment = "production"
    options.tracePropagationTargets = ["api.example.com"]
}
```

Full documentation: <https://openrum.dev/docs/sdk/ios/>
