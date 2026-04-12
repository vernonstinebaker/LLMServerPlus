import LLMServerModels
import SwiftUI

public struct MCPServerFormSheet: View {
    let editing: MCPServerConfig?
    let onSave: (
        String,
        MCPServerConfig.Transport,
        String,
        [String],
        String,
        String,
        [String: String],
        [String: String],
        Bool
    ) async throws -> Void

    @State private var name: String
    @State private var transport: MCPServerConfig.Transport
    @State private var command: String
    @State private var argumentEntries: [EnvEntry]
    @State private var url: String
    @State private var toolPrefix: String
    @State private var envEntries: [EnvEntry]
    @State private var headerEntries: [EnvEntry]
    @State private var enabled: Bool
    @State private var isSaving = false
    @State private var saveError: String?
    @Environment(\.dismiss)
    private var dismiss

    private static func initialURL(for server: MCPServerConfig?) -> String {
        server?.url ?? ""
    }

    private static func initialToolPrefix(for server: MCPServerConfig?) -> String {
        server?.toolPrefix ?? ""
    }

    private static func initialEnvEntries(for server: MCPServerConfig?) -> [EnvEntry] {
        (server?.environment ?? [:]).sorted { $0.key < $1.key }.map { EnvEntry(key: $0.key, value: $0.value) }
    }

    private static func initialHeaderEntries(for server: MCPServerConfig?) -> [EnvEntry] {
        (server?.headers ?? [:]).sorted { $0.key < $1.key }.map { EnvEntry(key: $0.key, value: $0.value) }
    }

    private static func initialEnabled(for server: MCPServerConfig?) -> Bool {
        server?.enabled ?? true
    }

    private static func initialCommand(for server: MCPServerConfig?) -> String {
        guard let server, server.transport == .stdio else { return server?.command ?? "" }
        if server.arguments.isEmpty {
            let parts = splitCommandLine(server.command ?? "")
            if let executable = parts.first {
                return executable
            }
        }
        return server.command ?? ""
    }

    private static func initialArguments(for server: MCPServerConfig?) -> [EnvEntry] {
        guard let server, server.transport == .stdio else { return [] }
        if !server.arguments.isEmpty {
            return server.arguments.map { EnvEntry(key: "", value: $0) }
        }
        return parseLegacyArguments(from: server.command)
    }

    private static func parseLegacyArguments(from command: String?) -> [EnvEntry] {
        guard let command, command.contains(" ") else { return [] }
        let parts = splitCommandLine(command)
        guard parts.count > 1 else { return [] }
        return Array(parts.dropFirst()).map { EnvEntry(key: "", value: $0) }
    }

    private static func splitCommandLine(_ input: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var quote: Character?
        var escaping = false

        for character in input {
            if escaping {
                current.append(character)
                escaping = false
                continue
            }

            if character == "\\" {
                escaping = true
                continue
            }

            if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                } else {
                    current.append(character)
                }
                continue
            }

            switch character {
            case "\"", "'":
                quote = character
            case " ", "\t", "\n":
                finishToken(&current, into: &parts)
            default:
                current.append(character)
            }
        }

        if escaping {
            current.append("\\")
        }

        finishToken(&current, into: &parts)
        return parts
    }

    private static func finishToken(_ current: inout String, into parts: inout [String]) {
        guard !current.isEmpty else { return }
        parts.append(current)
        current.removeAll(keepingCapacity: true)
    }

    public init(
        editing: MCPServerConfig?,
        onSave: @escaping (
            String,
            MCPServerConfig.Transport,
            String,
            [String],
            String,
            String,
            [String: String],
            [String: String],
            Bool
        ) async throws -> Void
    ) {
        self.editing = editing
        self.onSave = onSave
        _name = State(initialValue: editing?.name ?? "")
        _transport = State(initialValue: editing?.transport ?? .stdio)
        _command = State(initialValue: Self.initialCommand(for: editing))
        _argumentEntries = State(initialValue: Self.initialArguments(for: editing))
        _url = State(initialValue: Self.initialURL(for: editing))
        _toolPrefix = State(initialValue: Self.initialToolPrefix(for: editing))
        _envEntries = State(initialValue: Self.initialEnvEntries(for: editing))
        _headerEntries = State(initialValue: Self.initialHeaderEntries(for: editing))
        _enabled = State(initialValue: Self.initialEnabled(for: editing))
    }

    private var isValid: Bool {
        guard !name.isEmpty else { return false }
        switch transport {
        case .stdio: return !command.isEmpty
        case .streamableHTTP: return !url.isEmpty
        }
    }

    private var toolPrefixPlaceholder: String {
        MCPServerConfig.sanitizedToolPrefix(name.isEmpty ? "server" : name)
    }

    private var envDict: [String: String] {
        Dictionary(uniqueKeysWithValues: envEntries.filter { !$0.key.isEmpty }.map { ($0.key, $0.value) })
    }

    private var headersDict: [String: String] {
        Dictionary(uniqueKeysWithValues: headerEntries.filter { !$0.key.isEmpty }.map { ($0.key, $0.value) })
    }

    private var argumentsList: [String] {
        argumentEntries.map(\.value).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    SettingsSubsection(label: "Server") {
                        VStack(alignment: .leading, spacing: 12) {
                            SettingsField(label: "Name") {
                                StyledSettingsTextField(text: $name, placeholder: "server-name")
                                    .accessibilityIdentifier("mcp.sheet.name")
                            }
                            SettingsField(label: "Transport") {
                                Picker("", selection: $transport) {
                                    Text("stdio").tag(MCPServerConfig.Transport.stdio)
                                    Text("HTTP").tag(MCPServerConfig.Transport.streamableHTTP)
                                }
                                .labelsHidden()
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            HStack {
                                Text("Enabled")
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Toggle("", isOn: $enabled)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                            }
                        }
                    }

                    SettingsDivider()

                    if transport == .stdio {
                        SettingsSubsection(label: "Stdio") {
                            VStack(alignment: .leading, spacing: 12) {
                                SettingsField(label: "Command") {
                                    StyledSettingsTextField(text: $command, placeholder: "~/bin/server-name")
                                        .accessibilityIdentifier("mcp.sheet.command")
                                }

                                ForEach($argumentEntries) { $entry in
                                    HStack(spacing: 8) {
                                        TextField(
                                            "",
                                            text: $entry.value,
                                            prompt: Text("argument").foregroundStyle(.tertiary)
                                        )
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 13))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 9)
                                        .background { InputSurface(cornerRadius: 10) }
                                        .autocorrectionDisabled()

                                        Button {
                                            argumentEntries.removeAll { $0.id == entry.id }
                                        } label: {
                                            Image(systemName: "minus.circle.fill")
                                                .foregroundStyle(.red)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                Button {
                                    argumentEntries.append(EnvEntry(key: "", value: ""))
                                } label: {
                                    Label("Add Argument", systemImage: "plus.circle")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                    } else {
                        SettingsSubsection(label: "HTTP") {
                            VStack(alignment: .leading, spacing: 12) {
                                SettingsField(label: "URL") {
                                    StyledSettingsTextField(text: $url, placeholder: "http://host:8931/mcp")
                                        .accessibilityIdentifier("mcp.sheet.url")
                                }

                                ForEach($headerEntries) { $entry in
                                    KeyValueRow(
                                        key: $entry.key,
                                        value: $entry.value,
                                        keyPlaceholder: "Header-Name",
                                        valuePlaceholder: "value",
                                        separator: ":",
                                        onRemove: { headerEntries.removeAll { $0.id == entry.id } }
                                    )
                                }

                                Button {
                                    headerEntries.append(EnvEntry(key: "", value: ""))
                                } label: {
                                    Label("Add Header", systemImage: "plus.circle")
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                            }
                        }
                    }

                    SettingsDivider()

                    SettingsSubsection(label: "Options") {
                        VStack(alignment: .leading, spacing: 12) {
                            SettingsField(label: "Tool Prefix") {
                                StyledSettingsTextField(text: $toolPrefix, placeholder: toolPrefixPlaceholder)
                                    .accessibilityIdentifier("mcp.sheet.toolPrefix")
                            }

                            ForEach($envEntries) { $entry in
                                KeyValueRow(
                                    key: $entry.key,
                                    value: $entry.value,
                                    keyPlaceholder: "VARIABLE_NAME",
                                    valuePlaceholder: "value",
                                    separator: "=",
                                    onRemove: { envEntries.removeAll { $0.id == entry.id } }
                                )
                            }

                            Button {
                                envEntries.append(EnvEntry(key: "", value: ""))
                            } label: {
                                Label("Add Env Variable", systemImage: "plus.circle")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)

                            Text(
                                "Tool prefix namespaces tool names. Leave empty to use the server name. Env variables are passed to the MCP process."
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        }
                    }

                    if let error = saveError {
                        Text(error)
                            .foregroundStyle(.red)
                            .font(.system(size: 12))
                    }
                }
                .padding(24)
            }
            .navigationTitle(editing != nil ? "Edit MCP Server" : "Add MCP Server")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing != nil ? "Save" : "Add") {
                        Task {
                            isSaving = true
                            saveError = nil
                            do {
                                try await onSave(
                                    name,
                                    transport,
                                    command,
                                    argumentsList,
                                    url,
                                    toolPrefix,
                                    envDict,
                                    headersDict,
                                    enabled
                                )
                                dismiss()
                            } catch {
                                saveError = error.localizedDescription
                            }
                            isSaving = false
                        }
                    }
                    .disabled(!isValid || isSaving)
                }
            }
        }
        .frame(width: 480)
        .onAppear { syncFromEditing() }
        .onChange(of: editing?.id) { _, _ in syncFromEditing() }
    }

    private func syncFromEditing() {
        name = editing?.name ?? ""
        transport = editing?.transport ?? .stdio
        command = Self.initialCommand(for: editing)
        argumentEntries = Self.initialArguments(for: editing)
        url = Self.initialURL(for: editing)
        toolPrefix = Self.initialToolPrefix(for: editing)
        envEntries = Self.initialEnvEntries(for: editing)
        headerEntries = Self.initialHeaderEntries(for: editing)
        enabled = Self.initialEnabled(for: editing)
        saveError = nil
        isSaving = false
    }
}
