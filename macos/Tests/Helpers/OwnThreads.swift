import Foundation
import Testing

/// Runs each test on a thread of its own, for tests that wait for Apple's film, picture and
/// voice code. That code needs one of the few threads that Swift's tasks share. Tests normally
/// run on those too, so a few of them waiting at once on a Mac with few cores waited for good.
struct OwnThreads: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing work: @concurrent @Sendable () async throws -> Void) async throws {
        guard testCase != nil, #available(macOS 15, *) else { return try await work() }
        try await withTaskExecutorPreference(ThreadExecutor(), operation: work)
    }

    @available(macOS 15, *)
    private final class ThreadExecutor: TaskExecutor {
        func enqueue(_ job: consuming ExecutorJob) {
            let job = UnownedJob(job), executor = asUnownedTaskExecutor()
            Thread.detachNewThread { job.runSynchronously(on: executor) }
        }
    }
}

extension Trait where Self == OwnThreads {
    static var ownThreads: Self { OwnThreads() }
}

struct OwnThreadsTests {
    private var isShared: Bool { String(cString: __dispatch_queue_get_label(nil)).contains("cooperative") }

    @Test(.ownThreads) func aTestCanHaveAThreadOfItsOwn() { #expect(!isShared) }

    @Test func othersShare() { #expect(isShared) }
}
