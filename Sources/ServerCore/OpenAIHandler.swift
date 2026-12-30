import Foundation
import Inference
import LLMServerModels
import NIOCore
import NIOHTTP1

public struct OpenAIHandler {
    public struct StreamUsage: Sendable {
        public let promptTokens: Int?
        public let completionTokens: Int?
        public let queueWaitMs: Double?
        /// True when the client went away before the response finished.
        public let cancelled: Bool
        public let rejectedToolCalls: Int?
        public let finishReason: String?

        public init(
            promptTokens: Int? = nil,
            completionTokens: Int? = nil,
            queueWaitMs: Double? = nil,
            cancelled: Bool = false,
            rejectedToolCalls: Int? = nil,
            finishReason: String? = nil
        ) {
            self.promptTokens = promptTokens
            self.completionTokens = completionTokens
            self.queueWaitMs = queueWaitMs
            self.cancelled = cancelled
            self.rejectedToolCalls = rejectedToolCalls
            self.finishReason = finishReason
        }
    }

    static let zeroUsage = StreamUsage()

    /// 499: the client closed the connection before the response was finished.
    static let clientClosedStatus = ChannelLiveness.clientClosedStatus

    let modelService: any ModelService
    private let localModelLister: @Sendable () async -> [ModelInfo]

    public init(
        modelService: any ModelService,
        localModelLister: (@Sendable () async -> [ModelInfo])? = nil
    ) {
        self.modelService = modelService
        self.localModelLister = localModelLister ?? { await modelService.listModels() }
    }

    public func handleModels() async -> String {
        let localModels = await localModelLister()
        let entries = localModels.map { model in
            OpenAIModels.ModelEntry(
                id: model.id,
                contextLength: model.contextLength,
                capabilities: model.capabilities
            )
        }
        let response = OpenAIModels.ModelsResponse(data: entries)
        guard let json = try? JSONCoding.encodeString(response) else {
            return errorJSON("Failed to encode models response")
        }
        return json
    }

    public func handleChatCompletionWithHeaders(
        body: Data?,
        priority: RequestPriority = .normal,
        context: NIOLoopBound<ChannelHandlerContext>? = nil,
        eventLoop: EventLoop? = nil,
        forwardedSessionID: String? = nil
    ) async -> (status: HTTPResponseStatus, json: String, headers: [(String, String)]) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"), [])
        }

        guard let decoded = try? JSONCoding.decode(OpenAIModels.ChatCompletionRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid request body"), [])
        }
        if let validationError = OpenAIChatRequestValidator.validate(decoded) {
            return (.badRequest, errorJSON(validationError), [])
        }
        let request = decoded.with(forwardedSessionID: forwardedSessionID)

        let bp = await modelService.backpressureHeaders()

        let service = modelService
        do {
            let response = try await ChannelLiveness.completeWithLiveness(
                context: context,
                eventLoop: eventLoop
            ) {
                try await service.completeChat(request: request, priority: priority)
            }
            guard let json = try? JSONCoding.encodeString(response) else {
                return (.internalServerError, errorJSON("Failed to encode response"), bp.headers)
            }
            return (.ok, json, bp.headers)
        } catch is CancellationError {
            return (Self.clientClosedStatus, errorJSON("Client closed the request"), bp.headers)
        } catch SchedulerError.queueFull {
            return (
                .tooManyRequests,
                errorJSON("Server queue is full. Retry after \(bp.retryAfterSeconds) seconds."),
                bp.withRetryAfter
            )
        } catch let error as RemoteCapabilityError {
            return (.badRequest, errorJSON(errorMessage(error)), bp.headers)
        } catch let error as SchedulerError where error.admissionStatus != nil {
            return (
                error.admissionStatus ?? .internalServerError,
                errorJSON(error.admissionMessage ?? error.localizedDescription),
                bp.headers
            )
        } catch let error as MLXServiceError where error.isModelNotFound {
            return (.notFound, errorJSON(errorMessage(error)), bp.headers)
        } catch {
            return (.internalServerError, errorJSON(errorMessage(error)), bp.headers)
        }
    }

    public func handleEmbeddings(
        body: Data?,
        priority: RequestPriority = .normal
    ) async -> (status: HTTPResponseStatus, json: String, headers: [(String, String)]) {
        guard let body else {
            return (.badRequest, errorJSON("Missing request body"), [])
        }

        guard let request = try? JSONCoding.decode(OpenAIModels.EmbeddingRequest.self, from: body) else {
            return (.badRequest, errorJSON("Invalid request body"), [])
        }

        let bp = await modelService.backpressureHeaders()

        do {
            let response = try await modelService.createEmbeddings(request: request, priority: priority)
            guard let json = try? JSONCoding.encodeString(response) else {
                return (.internalServerError, errorJSON("Failed to encode response"), bp.headers)
            }
            return (.ok, json, bp.headers)
        } catch SchedulerError.queueFull {
            return (
                .tooManyRequests,
                errorJSON("Server queue is full. Retry after \(bp.retryAfterSeconds) seconds."),
                bp.withRetryAfter
            )
        } catch let error as RemoteCapabilityError {
            return (.badRequest, errorJSON(errorMessage(error)), bp.headers)
        } catch {
            return (.internalServerError, errorJSON(errorMessage(error)), bp.headers)
        }
    }

    public func handleQueueStatus() async -> String {
        let snapshot = await modelService.queueStatusSnapshot()
        return #"{"queue_depth":\#(snapshot.queueDepth),"queue_capacity":\#(snapshot.queueCapacity),"active_slots":\#(snapshot.activeSlots),"slot_capacity":\#(snapshot.slotCapacity)}"#
    }

    private func errorJSON(_ message: String) -> String {
        let escaped = SSEStream.jsonEscape(message)
        return #"{"error":{"message":"\#(escaped)","type":"invalid_request_error"}}"#
    }
}
