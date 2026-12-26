import Testing
import Foundation
import os
@testable import REDDY

@Suite("Coalesced work")
struct CoalescedWorkTests {
    @Test func aRequestReturnsAtOnceEvenWhileTheJobIsBusy() {
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let work = CoalescedWork(label: "test.coalesce.busy") { started.signal(); release.wait() }
        let t0 = Date()
        work.request()
        started.wait()
        for _ in 0..<50 { work.request() }          // the job is blocked; none of these may wait for it
        #expect(Date().timeIntervalSince(t0) < 1.0)
        release.signal(); release.signal()
        work.drain()
    }

    @Test func aBurstBecomesOneRunPlusOneFollowUp() {
        let runs = OSAllocatedUnfairLock(initialState: 0)
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let work = CoalescedWork(label: "test.coalesce.burst") {
            let n = runs.withLock { $0 += 1; return $0 }
            if n == 1 { started.signal(); release.wait() }
        }
        work.request()
        started.wait()
        for _ in 0..<100 { work.request() }
        release.signal()
        work.drain()
        #expect(runs.withLock { $0 } == 2)
    }

    @Test func theJobNeverRunsOnTheCallingThread() async {
        let onCaller = OSAllocatedUnfairLock(initialState: false)
        await MainActor.run {
            let work = CoalescedWork(label: "test.coalesce.thread") { if Thread.isMainThread { onCaller.withLock { $0 = true } } }
            work.request(); work.drain()
        }
        #expect(onCaller.withLock { $0 } == false)
    }

    @Test func aRequestAfterTheLastRunStartsANewOne() {
        let runs = OSAllocatedUnfairLock(initialState: 0)
        let work = CoalescedWork(label: "test.coalesce.again") { runs.withLock { $0 += 1 } }
        work.request(); work.drain()
        work.request(); work.drain()
        #expect(runs.withLock { $0 } == 2)
    }
}
