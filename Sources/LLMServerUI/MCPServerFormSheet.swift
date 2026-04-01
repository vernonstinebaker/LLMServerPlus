import LLMServerModels
import SwiftUI

private struct EnvEntry: Identifiable {
    var id = UUID()
    var key: String
    var value: String
}

private struct KeyValueRow: View {
    @Binding var key: String
    @Binding var value: String
    let keyPlaceholder: String
    let valuePlaceholder: String
    let separator: String
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $key, prompt: Text(keyPlaceholder).foregroundStyle(.tertiary))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background { InputSurface(cornerRadius: 10) }
                .autocorrectionDisabled()

            Text(separator)
                .foregroundStyle(.secondary)
                .font(.system(size: 13, weight: .medium))

            TextField("", text: $value, prompt: Text(valuePlaceholder).foregroundStyle(.tertiary))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background { InputSurface(cornerRadius: 10) }
                .autocorrectionDisabled()

            Button(action: onRemove) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
        }
    }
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
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    SettingsSubsection(label: "Server") {
                        VStack(alignment: .leading, spacing: 12) {
                            SettingsField(label: "Name") {
                                StyledSettingsTextField(text: $name, placeholder: "server-name")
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
                            SettingsField(label: "Command") {
                                StyledSettingsTextField(text: $command, placeholder: "~/bin/server-name")
                            }
                        }
                    } else {
                        SettingsSubsection(label: "HTTP") {
                            VStack(alignment: .leading, spacing: 12) {
                                SettingsField(label: "URL") {
                                    StyledSettingsTextField(text: $url, placeholder: "http://host:8931/mcp")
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

                            Text("Tool prefix namespaces tool names. Leave empty to use the server name. Env variables are passed to the MCP process.")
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
