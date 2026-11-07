import Foundation
@testable import Inference
import LLMServerModels
import Testing

/// Streams that end without natural usage (client disconnected mid-generation,
/// Phase 50 cancel-on-disconnect) lose prompt-token attribution in the request
/// log: usage only ever arrives at natural completion. The backend knows the
/// prompt token count at prepare time, so it wraps generation streams to
/// synthesize a terminal usage event when none arrived.
struct PromptAttributionTests {
    private func collect(
        _ events: [ModelRuntimeEvent],
        promptTokens: Int,
        finishWithError: (any Error)? = nil
    ) async throws -> [ModelRuntimeEvent] {
        let source = AsyncThrowingStream<ModelRuntimeEvent, Error> { continuation in
            for event in events {
                continuation.yield(event)
            }
            if let finishWithError {
                continuation.finish(throwing: finishWithError)
            } else {
                continuation.finish()
            }
        }
        let wrapped = MLXGenerationBackend.attributingPromptTokens(source, promptTokens: promptTokens)
        var out: [ModelRuntimeEvent] = []
        do {
            for try await event in wrapped {
                out.append(event)
            }
        } catch is CancellationError {
            // The wrapper must swallow cancellation and still emit the
            // synthetic usage event.
        } catch {
            // The wrapper emits the synthetic usage event *before*
            // rethrowing, so the events gathered so far include it.
        }
        return out
    }

    private func usageEvents(in events: [ModelRuntimeEvent]) -> [ModelRuntimeEvent] {
        events.filter {
            if case .usage = $0 {
                return true
            }
            return false
        }
    }

    @Test("a stream ending without usage gains a synthetic usage event")
    func synthesizesUsageOnNaturalEnd() async throws {
        let out = try await collect(
            [.tokens("a"), .tokens("b"), .tokens("c")],
            promptTokens: 123
        )
        let usage = usageEvents(in: out)
        #expect(usage.count == 1, "exactly one synthetic usage event")
        guard case let .usage(prompt, completion, cached, loop)? = usage.first else {
            Issue.record("missing usage event")
            return
        }
        #expect(prompt == 123)
        #expect(completion == 3, "synthetic completion counts emitted token events")
        #expect(cached == 0)
        #expect(!loop)
    }

    @Test("a naturally-terminated stream with usage is not augmented")
    func naturalUsagePassesThrough() async throws {
        let out = try await collect(
            [.tokens("a"), .usage(promptTokens: 40, completionTokens: 9, cachedTokens: 3, loopDetected: false)],
            promptTokens: 40
        )
        #expect(usageEvents(in: out).count == 1, "natural usage passes through, no synthetic added")
        guard case let .usage(prompt, completion, cached, _)? = usageEvents(in: out).first else {
            Issue.record("missing usage event")
            return
        }
        #expect(prompt == 40)
        #expect(completion == 9)
        #expect(cached == 3)
    }

    @Test("cancellation still emits the synthetic usage event")
    func cancellationStillAttributes() async throws {
        let out = try await collect(
            [.tokens("x"), .tokens("y")],
            promptTokens: 77,
            finishWithError: CancellationError()
        )
        let usage = usageEvents(in: out)
        #expect(usage.count == 1, "cancelled streams must not lose prompt attribution")
        guard case let .usage(prompt, completion, _, _)? = usage.first else {
            Issue.record("missing usage event")
            return
        }
        #expect(prompt == 77)
        #expect(completion == 2)
    }

    @Test("a mid-generation error emits synthetic usage before rethrowing")
    func errorStillAttributes() async throws {
        struct Boom: Error {}
        let out = try await collect(
            [.tokens("a"), .tokens("b")],
            promptTokens: 31,
            finishWithError: Boom()
        )
        let usage = usageEvents(in: out)
        #expect(usage.count == 1, "errored streams must not lose prompt attribution")
        guard case let .usage(prompt, completion, _, _)? = usage.first else {
            Issue.record("missing usage event")
            return
        }
        #expect(prompt == 31)
        #expect(completion == 2)
    }

    @Test("an empty stream still attributes the prompt count")
    func emptyStreamAttributes() async throws {
        let out = try await collect([], promptTokens: 5)
        let usage = usageEvents(in: out)
        #expect(usage.count == 1)
        guard case let .usage(prompt, completion, _, _)? = usage.first else {
            Issue.record("missing usage event")
            return
        }
        #expect(prompt == 5)
        #expect(completion == 0)
    }

    @Test("reasoning and stats events do not count toward synthetic completion tokens")
    func onlyTokenEventsCount() async throws {
        let out = try await collect(
            [
                .reasoning("think"),
                .generationStats(GenerationRuntimeStats(promptTokensPerSecond: 1)),
                .tokens("a")
            ],
            promptTokens: 10
        )
        guard case let .usage(_, completion, _, _)? = usageEvents(in: out).first else {
            Issue.record("missing usage event")
            return
        }
        #expect(completion == 1)
    }
}
