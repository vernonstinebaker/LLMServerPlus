import Foundation
import Testing

struct MenuBarAppProcessTests {
    @Test("menu bar app launches under Xcode build when enabled")
    func launchesXcodeBuiltApp() async throws {
        guard ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_APP_UI_TESTS"] == "1" else {
            return
        }

        let executable = try #require(ProcessInfo.processInfo.environment["LLMSERVERPLUS_XCODE_BINARY"])
        let frameworks = try #require(ProcessInfo.processInfo.environment["LLMSERVERPLUS_XCODE_FRAMEWORKS"])

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.environment = ProcessInfo.processInfo.environment.merging([
            "DYLD_FRAMEWORK_PATH": frameworks,
            "DYLD_LIBRARY_PATH": frameworks
        ]) { _, new in new }
        process.standardOutput = Pipe()
        process.standardError = Pipe()

        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }

        try await Task.sleep(for: .seconds(2))
        #expect(process.isRunning)
    }

    @Test("bundled llmserverplus binary starts, serves health, and shuts down")
    func bundledBinarySmokeTest() async throws {
        guard ProcessInfo.processInfo.environment["LLMSERVERPLUS_ENABLE_APP_UI_TESTS"] == "1" else {
            return
        }

        let appBinary = try #require(ProcessInfo.processInfo.environment["LLMSERVERPLUS_XCODE_BINARY"])
        let frameworks = try #require(ProcessInfo.processInfo.environment["LLMSERVERPLUS_XCODE_FRAMEWORKS"])

        let macOSDir = URL(fileURLWithPath: appBinary)
            .deletingLastPathComponent()
        let llmserverplusURL = macOSDir.appendingPathComponent("llmserverplus")
        guard FileManager.default.fileExists(atPath: llmserverplusURL.path) else {
            Issue.record("bundled llmserverplus not found at \(llmserverplusURL.path)")
            return
        }

        let port = 18100 + Int.random(in: 0 ... 999)
        let process = Process()
        process.executableURL = llmserverplusURL
        process.arguments = ["serve", "--port", "\(port)"]
        process.environment = ProcessInfo.processInfo.environment.merging([
            "DYLD_FRAMEWORK_PATH": frameworks,
            "DYLD_LIBRARY_PATH": frameworks,
            "LLMSERVERPLUS_CONFIG_DIR": NSTemporaryDirectory() + "llm-test-\(UUID().uuidString)"
        ]) { _, new in new }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        try process.run()
        defer {
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
            }
        }

        var healthy = false
        var attempts = 0
        while attempts < 50, process.isRunning {
            let url = try #require(URL(string: "http://127.0.0.1:\(port)/health"))
            var request = URLRequest(url: url)
            request.timeoutInterval = 1
            if
                let (_, response) = try? await URLSession.shared.data(for: request),
                (response as? HTTPURLResponse)?.statusCode == 200
            {
                healthy = true
                break
            }
            try? await Task.sleep(for: .milliseconds(200))
            attempts += 1
        }
        #expect(healthy)

        let shutdownURL = try #require(URL(string: "http://127.0.0.1:\(port)/v1/shutdown"))
        var shutdownRequest = URLRequest(url: shutdownURL, timeoutInterval: 3)
        shutdownRequest.httpMethod = "POST"
        _ = try? await URLSession.shared.data(for: shutdownRequest)

        var exitAttempts = 0
        while exitAttempts < 30, process.isRunning {
            try? await Task.sleep(for: .milliseconds(100))
            exitAttempts += 1
        }
        #expect(!process.isRunning)
    }
}
