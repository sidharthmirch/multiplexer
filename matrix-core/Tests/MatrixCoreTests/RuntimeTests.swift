@testable import MatrixCore
import MatrixRustSDK
import XCTest

/// The sdk's runtime for the app (`MatrixAccount.multithreadedRuntime`).
final class RuntimeTests: XCTestCase {
    func testTheAppGetsTheMultithreadedRuntimeOnce() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("runtime-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        // a second account in one process must not set the platform up again.
        for _ in 0..<2 { _ = try MatrixAccount.builder(directory, role: .app(searchIndexKey: nil), sessionStorage: .memory()) }
        XCTAssertTrue(MatrixAccount.multithreadedRuntime)
        // why it is once per process: the sdk answers a second set-up with an error, not a crash.
        XCTAssertThrowsError(try initPlatform(config: TracingConfiguration(logLevel: .error, traceLogPacks: [], extraTargets: [],
                                                                           writeToStdoutOrSystem: false, writeToFiles: nil, sentryConfig: nil),
                                              useLightweightTokioRuntime: false))
    }
}
