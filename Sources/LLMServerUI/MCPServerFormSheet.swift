import LLMServerModels
import SwiftUI

private struct EnvEntry: Identifiable {
    var id = UUID()
    var key: String
    var value: String
}

public struct MCPServerFormSheet: View {
    let editing: MCPServerConfig?
    let onSave: (String, MCPServerConfig.Transport, String, String, String, [String: String], [String: String], Bool) async throws -> Void

    @State private var name: String
    @State private var transport: MCPServerConfig.Transport
    @State private var command: String
    @State private var url: String
    @State private var toolPrefix: String
    @State private var envEntries: [EnvEntry]
    @State private var headerEntries: [EnvEntry]
    @State private var enabled: Bool
    @State private var isSaving = false
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss

    public init(
        editing: MCPServerConfig?,
        onSave: @escaping (String, MCPServerConfig.Transport, String, String, String, [String: String], [String: String], Bool) async throws -> Void
    ) {
        self.editing = editing
        self.onSave = onSave
        _name = State(initialValue: editing?.name ?? "")
        _transport = State(initialValue: editing?.transport ?? .stdio)
        _command = State(initialValue: editing?.command ?? "")
        _url = State(initialValue: editing?.url ?? "")
        _toolPrefix = State(initialValue: editing?.toolPrefix ?? "")
        let existingEnv = (editing?.environment ?? [:]).sorted { $0.key < $1.key }.map {
            EnvEntry(key: $0.key, value: $0.value)
        }
        _envEntries = State(initialValue: existingEnv)
        let existingHeaders = (editing?.headers ?? [:]).sorted { $0.key < $1.key }.map {
            EnvEntry(key: $0.key, value: $0.value)
        }
        _headerEntries = State(initialValue: existingHeaders)
        _enabled = State(initialValue: editing?.enabled ?? true)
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

    public var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    LabeledContent("Name") {
                        TextField("server-name", text: $name)
                            .autocorrectionDisabled()
                    }
                    Picker("Transport", selection: $transport) {
                        Text("stdio").tag(MCPServerConfig.Transport.stdio)
                        Text("HTTP").tag(MCPServerConfig.Transport.streamableHTTP)
                    }
                    Toggle("Enabled", isOn: $enabled)
                }

                if transport == .stdio {
                    Section("Stdio") {
                        LabeledContent("Command") {
                            TextField("~/bin/webdav-mcp", text: $command)
                                .autocorrectionDisabled()
                        }
                    }
                } else {
                    Section("HTTP") {
                        LabeledContent("URL") {
                            TextField("http://host:8931/mcp", text: $url)
                                .autocorrectionDisabled()
                        }
                        ForEach($headerEntries) { $entry in
                            LabeledContent {
                                HStack(spacing: 6) {
                                    TextField("Header-Name", text: $entry.key)
                                        .autocorrectionDisabled()
                                        .frame(maxWidth: .infinity)
                                    Text(":")
                                        .foregroundStyle(.secondary)
                                    TextField("value", text: $entry.value)
                                        .autocorrectionDisabled()
                                        .frame(maxWidth: .infinity)
                                    Button {
                                        headerEntries.removeAll { $0.id == entry.id }
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .foregroundStyle(.red)
                                    }
                                    .buttonStyle(.plain)
                                }
                            } label: {
                                EmptyView()
                            }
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

                Section {
                    LabeledContent("Tool Prefix") {
                        TextField(toolPrefixPlaceholder, text: $toolPrefix)
                            .autocorrectionDisabled()
                    }
                    ForEach($envEntries) { $entry in
                        LabeledContent {
                            HStack(spacing: 6) {
                                TextField("VARIABLE_NAME", text: $entry.key)
                                    .autocorrectionDisabled()
                                    .frame(maxWidth: .infinity)
                                Text("=")
                                    .foregroundStyle(.secondary)
                                TextField("value", text: $entry.value)
                                    .autocorrectionDisabled()
                                    .frame(maxWidth: .infinity)
                                Button {
                                    envEntries.removeAll { $0.id == entry.id }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                        } label: {
                            EmptyView()
                        }
                    }
                    Button {
                        envEntries.append(EnvEntry(key: "", value: ""))
                    } label: {
                        Label("Add Env Variable", systemImage: "plus.circle")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                } header: {
                    Text("Options")
                } footer: {
                    Text("Tool prefix namespaces tool names. Leave empty to use the server name. Env variables are passed to the MCP process.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if let error = saveError {
                    Section {
                        Text(error)
                            .foregroundStyle(.red)
                            .font(.system(size: 12))
                    }
                }
            }
            .formStyle(.grouped)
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
                                try await onSave(name, transport, command, url, toolPrefix, envDict, headersDict, enabled)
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
    }
}
