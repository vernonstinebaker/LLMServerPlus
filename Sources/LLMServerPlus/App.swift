import Foundation
import LLMServerCLI

@main
enum Entry {
    static func main() async {
        await CLICommandRunner.run()
    }
}
