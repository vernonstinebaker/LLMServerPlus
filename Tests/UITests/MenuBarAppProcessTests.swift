import Foundation
import Testing

@Suite("Menu Bar App Process Tests")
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
            "DYLD_LIBRARY_PATH": frameworks,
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
}
