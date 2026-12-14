import Foundation
import LLMServerModels
import MCP

enum MCPValueCodec {
    static func argumentsObject(from arguments: JSONValue?) throws -> [String: Value]? {
        guard let arguments else {
            return nil
        }

        switch arguments {
        case let .object(object):
            return object.mapValues(jsonValueToMCPValue)
        case .null:
            return nil
        case .bool, .number, .string, .array:
            throw MCPServiceError.invalidArguments
        }
    }

    static func normalizedInputSchema(_ schema: JSONValue) -> JSONValue {
        guard case var .object(obj) = schema else {
            return .object(["type": .string("object")])
        }
        if obj["type"] == nil {
            obj["type"] = .string("object")
        }
        return .object(obj)
    }

    static func toMCPContent(_ content: MCPCallResponse.Content) -> Tool.Content {
        let annotations = content.annotations.map(resourceAnnotations)
        let meta = mcpMetadata(from: content.meta)
        switch content.type {
        case "resource":
            return .resource(
                resource: .text(content.text ?? "", uri: content.uri ?? "", mimeType: content.mimeType),
                annotations: annotations,
                _meta: meta
            )
        case "image":
            return .image(
                data: content.data ?? "",
                mimeType: content.mimeType ?? "application/octet-stream",
                annotations: annotations,
                _meta: meta
            )
        case "audio":
            return .audio(
                data: content.data ?? "",
                mimeType: content.mimeType ?? "application/octet-stream",
                annotations: annotations,
                _meta: meta
            )
        default:
            return .text(text: content.text ?? "", annotations: annotations, _meta: meta)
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
                data: data,
                annotations: annotations.flatMap(contentAnnotations),
                meta: meta.map(metadataToJSONValue)
            )
        case let .audio(data, mimeType, annotations, meta):
            return .init(
                type: "audio",
                mimeType: mimeType,
                data: data,
                annotations: annotations.flatMap(contentAnnotations),
                meta: meta.map(metadataToJSONValue)
            )
        case let .resource(resource, annotations, meta):
            return .init(
                type: "resource",
                text: resource.text,
                mimeType: resource.mimeType,
                data: resource.blob,
                uri: resource.uri,
                annotations: annotations.flatMap(contentAnnotations),
                meta: meta.map(metadataToJSONValue)
            )
        case let .resourceLink(uri, name, title, description, mimeType, _):
            let text = [title, description, name].compactMap(\.self).joined(separator: " - ")
            return .init(type: "resource", text: text.isEmpty ? nil : text, mimeType: mimeType, uri: uri)
        }
    }

    static func toolAnnotations(_ annotations: Tool.Annotations) -> MCPToolDescriptor.Annotations? {
        let mapped = MCPToolDescriptor.Annotations(
            title: annotations.title,
            readOnlyHint: annotations.readOnlyHint,
            destructiveHint: annotations.destructiveHint,
            idempotentHint: annotations.idempotentHint,
            openWorldHint: annotations.openWorldHint
        )
        return mapped.isEmpty ? nil : mapped
    }

    static func mcpToolAnnotations(_ annotations: MCPToolDescriptor.Annotations?) -> Tool.Annotations {
        guard let annotations else { return nil }
        return Tool.Annotations(
            title: annotations.title,
            readOnlyHint: annotations.readOnlyHint,
            destructiveHint: annotations.destructiveHint,
            idempotentHint: annotations.idempotentHint,
            openWorldHint: annotations.openWorldHint
        )
    }

    static func toolIcon(_ icon: Icon) -> MCPToolDescriptor.Icon {
        MCPToolDescriptor.Icon(
            src: icon.src,
            mimeType: icon.mimeType,
            sizes: icon.sizes,
            theme: icon.theme?.rawValue
        )
    }

    static func mcpIcon(_ icon: MCPToolDescriptor.Icon) -> Icon {
        Icon(
            src: icon.src,
            mimeType: icon.mimeType,
            sizes: icon.sizes,
            theme: icon.theme.flatMap(Icon.Theme.init(rawValue:))
        )
    }

    static func mcpMetadata(from meta: JSONValue?) -> Metadata? {
        guard
            let meta,
            case let .object(fields) = jsonValueToMCPValue(meta) else
        {
            return nil
        }
        return Metadata(additionalFields: fields)
    }

    static func metadataToJSONValue(_ metadata: Metadata) -> JSONValue {
        .object(metadata.fields.mapValues(valueObjectToJSONValue))
    }

    static func jsonValueToMCPValue(_ value: JSONValue) -> Value {
        switch value {
        case .null:
            .null
        case let .bool(bool):
            .bool(bool)
        case let .number(number):
            if number.rounded() == number {
                .int(Int(number))
            } else {
                .double(number)
            }
        case let .string(string):
            .string(string)
        case let .array(array):
            .array(array.map(jsonValueToMCPValue))
        case let .object(object):
            .object(object.mapValues(jsonValueToMCPValue))
        }
    }

    static func valueObjectToJSONValue(_ value: Value) -> JSONValue {
        switch value {
        case .null:
            .null
        case let .bool(bool):
            .bool(bool)
        case let .int(int):
            .number(Double(int))
        case let .double(double):
            .number(double)
        case let .string(string):
            .string(string)
        case let .data(_, data):
            .string(data.base64EncodedString())
        case let .array(array):
            .array(array.map(valueObjectToJSONValue))
        case let .object(object):
            .object(object.mapValues(valueObjectToJSONValue))
        }
    }

    private static func contentAnnotations(
        _ annotations: Resource.Annotations?
    ) -> MCPCallResponse.Content.Annotations? {
        guard let annotations else { return nil }
        return .init(
            audience: annotations.audience?.map(\.rawValue),
            priority: annotations.priority,
            lastModified: annotations.lastModified
        )
    }

    private static func resourceAnnotations(
        _ annotations: MCPCallResponse.Content.Annotations
    ) -> Resource.Annotations {
        Resource.Annotations(
            audience: annotations.audience?.compactMap(Resource.Annotations.Audience.init(rawValue:)),
            priority: annotations.priority,
            lastModified: annotations.lastModified
        )
    }
}
