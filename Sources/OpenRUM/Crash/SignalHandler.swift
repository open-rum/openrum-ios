import Darwin
import Foundation
import OpenRUMCore

/// Async-signal-safe POSIX crash marker capture.
/// Inside the signal handler we perform zero heap allocations and zero Swift runtime calls:
/// we only open a pre-allocated C path, write the signal number and backtrace symbols via
/// POSIX `write` / `backtrace_symbols_fd`, and re-raise the default signal.
/// On the next launch, `deliverPendingSignalCrash(to:)` converts the raw file into a standard
/// `error` Envelope (`mechanism = "ios.signal"`) and removes the marker.
final class SignalHandler {
    private static let trackedSignals: [Int32] = [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE]
    private static var crashFilePath: UnsafeMutablePointer<CChar>?
    private static var installed = false
    private static let lock = NSLock()

    static func install(cacheDirectory: URL) {
        lock.lock()
        defer { lock.unlock() }
        guard !installed else { return }

        let markerURL = cacheDirectory.appendingPathComponent("signal_crash.raw")
        let pathStr = markerURL.path
        crashFilePath = strdup(pathStr)
        installed = true

        var action = sigaction()
        action.__sigaction_u.__sa_handler = { sig in
            SignalHandler.handleSignal(sig)
        }
        sigemptyset(&action.sa_mask)
        action.sa_flags = SA_NODEFER

        for sig in trackedSignals {
            sigaction(sig, &action, nil)
        }
    }

    @discardableResult
    static func deliverPendingSignalCrash(cacheDirectory: URL, to client: OpenRUMClient) -> Bool {
        let markerURL = cacheDirectory.appendingPathComponent("signal_crash.raw")
        guard FileManager.default.fileExists(atPath: markerURL.path),
              let content = try? String(contentsOf: markerURL, encoding: .utf8)
        else {
            return false
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: markerURL.path)
        let crashDate = (attrs?[.modificationDate] as? Date) ?? Date()
        try? FileManager.default.removeItem(at: markerURL)

        let lines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let firstLine = lines.first, !firstLine.isEmpty else { return false }
        let signalName = firstLine.hasPrefix("SIGNAL:") ? String(firstLine.dropFirst(7)) : "UNKNOWN"
        let stack = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        client.captureError(
            name: signalName,
            message: "Fatal POSIX signal \(signalName)",
            stack: stack.isEmpty ? nil : stack,
            handled: false,
            mechanism: "ios.signal",
            timestamp: crashDate
        )
        return true
    }

    private static func handleSignal(_ sig: Int32) {
        if let path = crashFilePath {
            let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
            if fd >= 0 {
                let header: StaticString
                switch sig {
                case SIGABRT: header = "SIGNAL:SIGABRT\n"
                case SIGSEGV: header = "SIGNAL:SIGSEGV\n"
                case SIGBUS: header = "SIGNAL:SIGBUS\n"
                case SIGILL: header = "SIGNAL:SIGILL\n"
                case SIGTRAP: header = "SIGNAL:SIGTRAP\n"
                case SIGFPE: header = "SIGNAL:SIGFPE\n"
                default: header = "SIGNAL:UNKNOWN\n"
                }
                header.withUTF8Buffer { buf in
                    _ = write(fd, buf.baseAddress, buf.count)
                }
                var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 64)
                let count = backtrace(&frames, 64)
                if count > 0 {
                    backtrace_symbols_fd(&frames, count, fd)
                }
                close(fd)
            }
        }
        signal(sig, SIG_DFL)
        raise(sig)
    }
}
