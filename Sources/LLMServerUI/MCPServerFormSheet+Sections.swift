import LLMServerModels
import SwiftUI

extension MCPServerFormSheet {
    var serverSection: some View {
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
    }

    var stdioSection: some View {
        SettingsSubsection(label: "Stdio") {
            VStack(alignment: .leading, spacing: 12) {
                SettingsField(label: "Command") {
                    StyledSettingsTextField(text: $command, placeholder: "~/bin/server-name")
                        .accessibilityIdentifier("mcp.sheet.command")
                }

                ForEach($argumentEntries) { $entry in
                    HStack(spacing: 8) {
                        TextField("", text: $entry.value, prompt: Text("argument").foregroundStyle(.tertiary))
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
    }

    var httpSection: some View {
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

    var optionsSection: some View {
        SettingsSubsection(label: "Options") {
            VStack(alignment: .leading, spacing: 12) {
                SettingsField(label: "Tool Prefix") {
                    StyledSettingsTextField(
                        text: $toolPrefix,
                        placeholder: MCPServerConfig.sanitizedToolPrefix(name.isEmpty ? "server" : name)
                    )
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
    }

    var argumentsList: [String] {
        argumentEntries
            .map(\.value)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    func entriesDictionary(_ entries: [EnvEntry]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: entries.filter { !$0.key.isEmpty }.map { ($0.key, $0.value) })
    }

    static func initialKeyValues(_ dict: [String: String]?) -> [EnvEntry] {
        (dict ?? [:]).sorted { $0.key < $1.key }.map { EnvEntry(key: $0.key, value: $0.value) }
    }

    static func initialCommand(for server: MCPServerConfig?) -> String {
        guard let server, server.transport == .stdio else { return server?.command ?? "" }
        if server.arguments.isEmpty, let executable = splitCommandLine(server.command ?? "").first {
            return executable
        }
        return server.command ?? ""
    }

    static func initialArguments(for server: MCPServerConfig?) -> [EnvEntry] {
        guard let server, server.transport == .stdio else { return [] }
        if !server.arguments.isEmpty {
            return server.arguments.map { EnvEntry(key: "", value: $0) }
        }
        guard let command = server.command, command.contains(" ") else { return [] }
        let parts = splitCommandLine(command)
        return parts.count > 1 ? Array(parts.dropFirst()).map { EnvEntry(key: "", value: $0) } : []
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
            } else if character == "\\" {
                escaping = true
            } else if let activeQuote = quote {
                if character == activeQuote {
                    quote = nil
                } else {
                    current.append(character)
                }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == " " || character == "\t" || character == "\n" {
                if !current.isEmpty {
                    parts.append(current)
                    current.removeAll(keepingCapacity: true)
                }
            } else {
                current.append(character)
            }
        }
        if escaping { current.append("\\") }
        if !current.isEmpty { parts.append(current) }
        return parts
    }
}
