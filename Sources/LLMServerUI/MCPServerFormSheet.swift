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

    @State var name: String
    @State var transport: MCPServerConfig.Transport
    @State var command: String
    @State var argumentEntries: [EnvEntry]
    @State var url: String
    @State var toolPrefix: String
    @State var envEntries: [EnvEntry]
    @State var headerEntries: [EnvEntry]
    @State var enabled: Bool
    @State private var isSaving = false
    @State private var saveError: String?
    @Environment(\.dismiss)
    private var dismiss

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
        _url = State(initialValue: editing?.url ?? "")
        _toolPrefix = State(initialValue: editing?.toolPrefix ?? "")
        _envEntries = State(initialValue: Self.initialKeyValues(editing?.environment))
        _headerEntries = State(initialValue: Self.initialKeyValues(editing?.headers))
        _enabled = State(initialValue: editing?.enabled ?? true)
    }

    private var isValid: Bool {
        guard !name.isEmpty else { return false }
        switch transport {
        case .stdio: return !command.isEmpty
        case .streamableHTTP: return !url.isEmpty
        }
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    serverSection
                    SettingsDivider()
                    if transport == .stdio {
                        stdioSection
                    } else {
                        httpSection
                    }
                    SettingsDivider()
                    optionsSection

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
                        Task { await submitForm() }
                    }
                    .disabled(!isValid || isSaving)
                }
            }
        }
        .frame(width: 480)
        .onAppear { syncFromEditing() }
        .onChange(of: editing?.id) { _, _ in syncFromEditing() }
    }

    private func submitForm() async {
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
                entriesDictionary(envEntries),
                entriesDictionary(headerEntries),
                enabled
            )
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
        isSaving = false
    }

    private func syncFromEditing() {
        name = editing?.name ?? ""
        transport = editing?.transport ?? .stdio
        command = Self.initialCommand(for: editing)
        argumentEntries = Self.initialArguments(for: editing)
        url = editing?.url ?? ""
        toolPrefix = editing?.toolPrefix ?? ""
        envEntries = Self.initialKeyValues(editing?.environment)
        headerEntries = Self.initialKeyValues(editing?.headers)
        enabled = editing?.enabled ?? true
        saveError = nil
        isSaving = false
    }
}
