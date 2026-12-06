import Foundation

/// 동기 코드(백그라운드 큐)에서 async 작업을 기다린다. 시간이 지나면 작업을 취소하고 nil을 돌려준다.
/// 앱에서는 백그라운드 큐에서 부른다 (메인 스레드면 실행 루프를 돌리며 기다린다).
func blockingAwait<T: Sendable>(timeout: TimeInterval, _ op: @escaping @Sendable () async -> T) -> T? {
    let box = ResultBox<T>()
    let sem = DispatchSemaphore(value: 0)
    let task = Task.detached {
        let v = await op()
        box.value = v
        sem.signal()
    }
    let deadline = Date().addingTimeInterval(timeout)
    if Thread.isMainThread {
        // 검증용 CLI는 메인 스레드에서 부른다. 일부 프레임워크는 메인 큐로 결과를 돌려주므로 실행 루프를 돌려 준다.
        while sem.wait(timeout: .now()) == .timedOut {
            if Date() >= deadline { task.cancel(); return nil }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    } else if sem.wait(timeout: .now() + timeout) == .timedOut {
        task.cancel()
        return nil
    }
    return box.value
}

final class ResultBox<T>: @unchecked Sendable { var value: T? }
