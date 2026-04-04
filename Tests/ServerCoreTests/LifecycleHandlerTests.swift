import Foundation
import LLMServerModels
@testable import ServerCore
import Testing

struct LifecycleHandlerTests {
    @Test("shutdown returns 200 with shutting_down status")
    func shutdownReturns200() async {
        let spy = CallSpy()
        let handler = LifecycleHandler(
            shutdown: { await spy.record() },
            reload: { c in c }
        )
        let (status, body) = await handler.handleShutdown()
        #expect(status.code == 200)
        #expect(body.contains("shutting_down"))
        let wasCalled = await spy.called
        #expect(wasCalled)
    }

    @Test("reload returns 200 with reloaded status")
    func reloadReturns200() async {
        let spy = CallSpy()
        let handler = LifecycleHandler(
            shutdown: {},
            reload: { config in await spy.record()
                return config
            }
        )
        let config = ServerConfig()
        let (status, body) = await handler.handleReload(currentConfig: config)
        #expect(status.code == 200)
        #expect(body.contains("reloaded"))
        let wasCalled = await spy.called
        #expect(wasCalled)
    }

    @Test("shutdown body is valid JSON with status field")
    func shutdownBodyIsJSON() async {
        let handler = LifecycleHandler(shutdown: {}, reload: { c in c })
        let (_, body) = await handler.handleShutdown()
        guard
            let data = body.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else
        {
            Issue.record("body is not valid JSON: \(body)")
            return
        }
        #expect(obj["status"] as? String == "shutting_down")
    }

    @Test("reload body is valid JSON with status field")
    func reloadBodyIsJSON() async {
        let handler = LifecycleHandler(shutdown: {}, reload: { c in c })
        let config = ServerConfig()
        let (_, body) = await handler.handleReload(currentConfig: config)
        guard
            let data = body.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else
        {
            Issue.record("body is not valid JSON: \(body)")
            return
        }
        #expect(obj["status"] as? String == "reloaded")
    }
}

private actor CallSpy {
    private(set) var called = false
    func record() {
        called = true
    }
}
