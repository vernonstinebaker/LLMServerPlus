import LLMServerModels
import SwiftUI

struct MCPServerFormSheet: View {
    let editing: MCPServerConfig?
    let onSave: (String, MCPServerConfig.Transport, String, String, String, Bool) async throws -> Void

    @State private var name: String
    @State private var transport: MCPServerConfig.Transport
    @State private var command: String
    @State private var url: String
    @State private var toolPrefix: String
    @State private var enabled: Bool
    @State private var isSaving = false
    @State private var saveError: String?
    @Environment(\.dismiss) private var dismiss

    init(
        editing: MCPServerConfig?,
        onSave: @escaping (String, MCPServerConfig.Transport, String, String, String, Bool) async throws -> Void
    ) {
        self.editing = editing
        self.onSave = onSave
        _name = State(initialValue: editing?.name ?? "")
        _transport = State(initialValue: editing?.transport ?? .stdio)
        _command = State(initialValue: editing?.command ?? "")
        _url = State(initialValue: editing?.url ?? "")
        _toolPrefix = State(initialValue: editing?.toolPrefix ?? "")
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

    var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    LabeledContent("Name") {
                        TextField("playwright", text: $name)
                            .disabled(editing != nil)
                            .foregroundStyle(editing != nil ? .secondary : .primary)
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
                    }
                }

                Section {
                    LabeledContent("Tool Prefix") {
                        TextField(toolPrefixPlaceholder, text: $toolPrefix)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("Options")
                } footer: {
                    Text("Tool prefix namespaces tool names. Leave empty to use the server name.")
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
                                try await onSave(name, transport, command, url, toolPrefix, enabled)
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
        .frame(width: 440)
    }
}
