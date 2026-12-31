import Foundation
@testable import Inference
import LLMServerModels
import Testing

struct PreambleCacheKeyTests {
    @Test("splits a leading text-only system message when there are at least two messages")
    func splitsLeadingSystemMessage() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("You are concise.")),
            .init(role: "user", content: .text("Hello"))
        ]
        let split = PreambleCacheKey.splitLeadingSystem(messages)
        #expect(split.instructions == "You are concise.")
        #expect(split.remaining.count == 1)
        #expect(split.remaining[0].role == "user")
        #expect(split.remaining[0].textContent == "Hello")
    }

    @Test("splits a leading text-only developer message when there are at least two messages")
    func splitsLeadingDeveloperMessage() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "developer", content: .text("Follow policy.")),
            .init(role: "user", content: .text("Hello"))
        ]
        let split = PreambleCacheKey.splitLeadingSystem(messages)
        #expect(split.instructions == "Follow policy.")
        #expect(split.remaining.count == 1)
        #expect(split.remaining[0].role == "user")
        #expect(split.remaining[0].textContent == "Hello")
    }

    @Test("does not split when there is no leading system message")
    func doesNotSplitWithoutLeadingSystem() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "user", content: .text("Hello")),
            .init(role: "system", content: .text("Late system"))
        ]
        let split = PreambleCacheKey.splitLeadingSystem(messages)
        #expect(split.instructions == nil)
        #expect(split.remaining.count == 2)
    }

    @Test("does not split a single system-only message")
    func doesNotSplitSingleSystemMessage() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("Only system"))
        ]
        let split = PreambleCacheKey.splitLeadingSystem(messages)
        #expect(split.instructions == nil)
        #expect(split.remaining.count == 1)
    }

    @Test("does not split a leading system message containing media")
    func doesNotSplitSystemMessageWithMedia() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(
                role: "system",
                content: .parts([
                    .init(type: "text", text: "Inspect image"),
                    .init(type: "image_url", imageUrl: .init(url: "https://example.com/a.png"))
                ])
            ),
            .init(role: "user", content: .text("Describe"))
        ]
        let split = PreambleCacheKey.splitLeadingSystem(messages)
        #expect(split.instructions == nil)
        #expect(split.remaining.count == 2)
    }

    @Test("keeps later system messages in remaining in order")
    func keepsLaterSystemMessagesInRemaining() {
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("Primary")),
            .init(role: "user", content: .text("Hi")),
            .init(role: "system", content: .text("Secondary")),
            .init(role: "user", content: .text("Again"))
        ]
        let split = PreambleCacheKey.splitLeadingSystem(messages)
        #expect(split.instructions == "Primary")
        #expect(split.remaining.map(\.role) == ["user", "system", "user"])
        #expect(split.remaining[1].textContent == "Secondary")
    }

    @Test("produces identical keys regardless of dictionary key order")
    func canonicalizesToolAndContextOrdering() {
        let toolA = OpenAIModels.ToolDefinition(function: .init(
            name: "read_file",
            description: "Read a file",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "b": .object(["type": .string("integer"), "description": .string("B")]),
                    "a": .object(["description": .string("A"), "type": .string("string")])
                ])
            ])
        ))
        let toolB = OpenAIModels.ToolDefinition(function: .init(
            name: "read_file",
            description: "Read a file",
            parameters: .object([
                "properties": .object([
                    "a": .object(["type": .string("string"), "description": .string("A")]),
                    "b": .object(["description": .string("B"), "type": .string("integer")])
                ]),
                "type": .string("object")
            ])
        ))
        let ctxA: [String: any Sendable] = ["reasoning_effort": "low", "enable_thinking": true]
        let ctxB: [String: any Sendable] = ["enable_thinking": true, "reasoning_effort": "low"]

        let keyA = PreambleCacheKey.make(
            modelName: "qwen4",
            instructions: "Sys",
            tools: [toolA],
            toolChoice: nil,
            additionalContext: ctxA
        )
        let keyB = PreambleCacheKey.make(
            modelName: "qwen4",
            instructions: "Sys",
            tools: [toolB],
            toolChoice: nil,
            additionalContext: ctxB
        )
        #expect(keyA == keyB)
    }

    @Test("distinguishes keys when model, instructions, tools, toolChoice, or thinking context differ")
    func distinguishesKeysOnAnySemanticChange() {
        let tool1 = OpenAIModels.ToolDefinition(function: .init(name: "t1", description: "one"))
        let tool2 = OpenAIModels.ToolDefinition(function: .init(name: "t2", description: "two"))

        let base = PreambleCacheKey.make(
            modelName: "qwen4",
            instructions: "Sys",
            tools: [tool1],
            toolChoice: .auto,
            additionalContext: ["enable_thinking": true]
        )
        let diffModel = PreambleCacheKey.make(
            modelName: "qwen3.8",
            instructions: "Sys",
            tools: [tool1],
            toolChoice: .auto,
            additionalContext: ["enable_thinking": true]
        )
        let diffInstructions = PreambleCacheKey.make(
            modelName: "qwen4",
            instructions: "Sys2",
            tools: [tool1],
            toolChoice: .auto,
            additionalContext: ["enable_thinking": true]
        )
        let diffTools = PreambleCacheKey.make(
            modelName: "qwen4",
            instructions: "Sys",
            tools: [tool2],
            toolChoice: .auto,
            additionalContext: ["enable_thinking": true]
        )
        let diffChoice = PreambleCacheKey.make(
            modelName: "qwen4",
            instructions: "Sys",
            tools: [tool1],
            toolChoice: ToolChoiceOption.none,
            additionalContext: ["enable_thinking": true]
        )
        let diffContext = PreambleCacheKey.make(
            modelName: "qwen4",
            instructions: "Sys",
            tools: [tool1],
            toolChoice: .auto,
            additionalContext: ["enable_thinking": false]
        )
        let diffEffort = PreambleCacheKey.make(
            modelName: "qwen4",
            instructions: "Sys",
            tools: [tool1],
            toolChoice: .auto,
            additionalContext: ["enable_thinking": true, "reasoning_effort": "high"]
        )

        #expect(base != diffModel)
        #expect(base != diffInstructions)
        #expect(base != diffTools)
        #expect(base != diffChoice)
        #expect(base != diffContext)
        #expect(base != diffEffort)
    }

    @Test("eligibility allows all models with a leading system or developer prompt")
    func eligibilityAcceptsEligibleRequests() {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "ping"))
        let userMsgs: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("Be terse")),
            .init(role: "user", content: .text("Hi"))
        ]
        let developerUserMsgs: [OpenAIModels.ChatMessage] = [
            .init(role: "developer", content: .text("Be terse")),
            .init(role: "user", content: .text("Hi"))
        ]
        let toolResultMsgs: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("Be terse")),
            .init(role: "user", content: .text("Call ping")),
            .init(
                role: "assistant",
                content: .text(""),
                toolCalls: [.init(id: "c1", type: "function", function: .init(name: "ping", arguments: "{}"))]
            ),
            .init(role: "tool", content: .text("pong"), name: "ping", toolCallId: "c1")
        ]

        #expect(PreambleCacheKey.isEligible(
            messages: userMsgs,
            tools: [],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(PreambleCacheKey.isEligible(
            messages: developerUserMsgs,
            tools: [],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(PreambleCacheKey.isEligible(
            messages: userMsgs,
            tools: [tool],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(PreambleCacheKey.isEligible(
            messages: toolResultMsgs,
            tools: [tool],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(PreambleCacheKey.isEligible(
            messages: userMsgs,
            tools: [],
            isQwen4: true,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
    }

    @Test("eligibility rejects media, draft, non-user tail, and missing system while allowing thinking budget")
    func eligibilityRejectsIneligibleRequests() {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "ping"))
        let userMsgs: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("Be terse")),
            .init(role: "user", content: .text("Hi"))
        ]
        let noSystemMsgs: [OpenAIModels.ChatMessage] = [
            .init(role: "user", content: .text("Hi"))
        ]
        let mediaMsgs: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("Be terse")),
            .init(
                role: "user",
                content: .parts([
                    .init(type: "text", text: "Look"),
                    .init(type: "image_url", imageUrl: .init(url: "https://example.com/a.png"))
                ])
            )
        ]
        let assistantTailMsgs: [OpenAIModels.ChatMessage] = [
            .init(role: "developer", content: .text("Be terse")),
            .init(role: "user", content: .text("Hi")),
            .init(role: "assistant", content: .text("Hello"))
        ]

        #expect(!PreambleCacheKey.isEligible(
            messages: noSystemMsgs,
            tools: [tool],
            isQwen4: true,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(!PreambleCacheKey.isEligible(
            messages: mediaMsgs,
            tools: [tool],
            isQwen4: true,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(!PreambleCacheKey.isEligible(
            messages: assistantTailMsgs,
            tools: [],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: false
        ))
        #expect(PreambleCacheKey.isEligible(
            messages: userMsgs,
            tools: [tool],
            isQwen4: true,
            thinkingBudgetTokens: 128,
            hasDraftStrategy: false
        ))
        #expect(!PreambleCacheKey.isEligible(
            messages: userMsgs,
            tools: [tool],
            isQwen4: true,
            thinkingBudgetTokens: nil,
            hasDraftStrategy: true
        ))
    }

    @Test("draftStrategy eligibility allows nil, autoregressive, and MTP while rejecting block diffusion")
    func eligibilityByDraftStrategy() {
        let tool = OpenAIModels.ToolDefinition(function: .init(name: "ping"))
        let messages: [OpenAIModels.ChatMessage] = [
            .init(role: "system", content: .text("Be terse")),
            .init(role: "user", content: .text("Hi"))
        ]

        #expect(PreambleCacheKey.isEligible(
            messages: messages, tools: [tool], isQwen4: false, thinkingBudgetTokens: nil, draftStrategy: nil
        ))
        #expect(PreambleCacheKey.isEligible(
            messages: messages,
            tools: [tool],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            draftStrategy: .autoregressive(numDraftTokens: 4)
        ))
        #expect(PreambleCacheKey.isEligible(
            messages: messages,
            tools: [tool],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            draftStrategy: .mtp(blockSize: 4)
        ))
        #expect(!PreambleCacheKey.isEligible(
            messages: messages,
            tools: [tool],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            draftStrategy: .dflash(blockSize: 4)
        ))
        #expect(!PreambleCacheKey.isEligible(
            messages: messages,
            tools: [tool],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            draftStrategy: .ddtree(branchingBudget: 16, blockSize: 4)
        ))
        #expect(!PreambleCacheKey.isEligible(
            messages: messages,
            tools: [tool],
            isQwen4: false,
            thinkingBudgetTokens: nil,
            draftStrategy: .dflash2(drafterPath: "/tmp/drafter", blockSize: 4)
        ))
    }
}
