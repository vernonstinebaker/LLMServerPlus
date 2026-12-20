import Foundation
import LLMServerModels
import MCP

/// Tool.Content <-> MCPCallResponse.Content conversion, split out of
/// MCPValueCodec to keep the codec's enum body under the type-length lint.
extension MCPValueCodec {
    static func toMCPContent(_ content: MCPCallResponse.Content) -> Tool.Content {
        let annotations = content.annotations.map(resourceAnnotations)
        let meta = mcpMetadata(from: content.meta)
        switch content.type {
        case "resource":
            return .resource(
                .init(
                    uri: content.uri ?? "",
                    body: .text(content.text ?? ""),
                    mimeType: content.mimeType
                ),
                annotations: annotations,
                meta: meta
            )
        case "image":
            let data = Data(base64Encoded: content.data ?? "") ?? Data()
            return .image(
                data,
                mimeType: content.mimeType ?? "application/octet-stream",
                annotations: annotations,
                meta: meta
            )
        case "audio":
            let data = Data(base64Encoded: content.data ?? "") ?? Data()
            return .audio(
                data,
                mimeType: content.mimeType ?? "application/octet-stream",
                annotations: annotations,
                meta: meta
            )
        default:
            return .text(content.text ?? "", annotations: annotations, meta: meta)
        }
    }

    static func fromMCPContent(_ content: Tool.Content) -> MCPCallResponse.Content {
        switch content {
        case let .text(text, annotations, meta):
            return .init(
                type: "text",
                text: text,
                annotations: annotations.flatMap(contentAnnotations),
                meta: meta.map(metadataToJSONValue)
            )
        case let .image(data, mimeType, annotations, meta):
            return .init(
                type: "image",
                mimeType: mimeType,
                data: data.base64EncodedString(),
                annotations: annotations.flatMap(contentAnnotations),
                meta: meta.map(metadataToJSONValue)
            )
        case let .audio(data, mimeType, annotations, meta):
            return .init(
                type: "audio",
                mimeType: mimeType,
                data: data.base64EncodedString(),
                annotations: annotations.flatMap(contentAnnotations),
                meta: meta.map(metadataToJSONValue)
            )
        case let .resource(content, annotations, meta):
            var text: String?
            var data: String?
            switch content.body {
            case let .text(t):
                text = t
            case let .blob(b):
                data = b.base64EncodedString()
            }
            return .init(
                type: "resource",
                text: text,
                mimeType: content.mimeType,
                data: data,
                uri: content.uri,
                annotations: annotations.flatMap(contentAnnotations),
                meta: meta.map(metadataToJSONValue)
            )
        case let .resourceLink(resource):
            let text = [resource.title, resource.description, resource.name]
                .compactMap(\.self)
                .joined(separator: " - ")
            return .init(
                type: "resource",
                text: text.isEmpty ? nil : text,
                mimeType: resource.mimeType,
                uri: resource.uri
            )
        case let .unknown(type, _):
            return .init(type: type)
        }
    }
}
