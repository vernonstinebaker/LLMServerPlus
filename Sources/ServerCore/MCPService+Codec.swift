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
        guard let annotations else { return Tool.Annotations() }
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
        return Metadata(fields: fields)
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
        case let .array(array):
            .array(array.map(valueObjectToJSONValue))
        case let .object(object):
            .object(object.mapValues(valueObjectToJSONValue))
        }
    }

    static func contentAnnotations(
        _ annotations: MCP.Annotations?
    ) -> MCPCallResponse.Content.Annotations? {
        guard let annotations else { return nil }
        return .init(
            audience: annotations.audience?.map(\.rawValue),
            priority: annotations.priority,
            lastModified: annotations.lastModified
        )
    }

    static func resourceAnnotations(
        _ annotations: MCPCallResponse.Content.Annotations
    ) -> MCP.Annotations {
        MCP.Annotations(
            audience: annotations.audience?.compactMap(MCP.Role.init(rawValue:)),
            priority: annotations.priority,
            lastModified: annotations.lastModified
        )
    }
}
