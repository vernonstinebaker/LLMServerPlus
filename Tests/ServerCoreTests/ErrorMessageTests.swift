import Foundation
@testable import ServerCore
import Testing

struct ErrorMessageTests {
    private struct LocalizedOnly: LocalizedError {
        var errorDescription: String? {
            "Unsupported model type: muse_glimmer"
        }
    }

    private struct CustomOnly: Error, CustomStringConvertible {
        var description: String {
            "Model not found: foo/bar"
        }
    }

    private struct BothLocalizedAndCustom: LocalizedError, CustomStringConvertible {
        var errorDescription: String? {
            "localized wins"
        }

        var description: String {
            "custom should not win"
        }
    }

    private struct PlainError: Error {}

    @Test
    func localizedErrorReturnsErrorDescription() {
        #expect(errorMessage(LocalizedOnly()) == "Unsupported model type: muse_glimmer")
    }

    @Test
    func customStringConvertibleReturnsDescription() {
        #expect(errorMessage(CustomOnly()) == "Model not found: foo/bar")
    }

    @Test
    func localizedErrorTakesPrecedenceOverCustomStringConvertible() {
        #expect(errorMessage(BothLocalizedAndCustom()) == "localized wins")
    }

    @Test
    func emptyLocalizedDescriptionFallsBackToCustomDescription() {
        struct EmptyLocalized: LocalizedError, CustomStringConvertible {
            var errorDescription: String? {
                ""
            }

            var description: String {
                "fallback description"
            }
        }
        #expect(errorMessage(EmptyLocalized()) == "fallback description")
    }

    @Test
    func plainErrorFallsBackToDescribing() {
        #expect(errorMessage(PlainError()).isEmpty == false)
    }
}
