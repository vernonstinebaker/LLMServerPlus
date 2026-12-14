import LLMServerModels
import SwiftUI

extension ServerSettingsTabView {
    var inferenceSection: some View {
        SettingsSection(title: "Inference", icon: "cpu.fill") {
            VStack(alignment: .leading, spacing: 12) {
                runtimeProfileFields
                SettingsDivider()
                queueingAndBoundsFields
                SettingsDivider()
                modelCacheFields
                SettingsDivider()
                samplingOverrideRows
                TagBadge(text: "Requires restart")
            }
        }
    }

    var prefixCacheSection: some View {
        SettingsSection(
            title: "Prefix Cache",
            icon: "externaldrive.fill",
            description: "Disk cache persists prefix KV blocks on SSD for cross-restart reuse. Cached prompts are stored on disk."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                SettingsToggle(
                    title: "Enable SSD disk cache",
                    description: "Opt-in cold tier for prefix retention across server restarts.",
                    isOn: $viewModel.editableConfig.enableDiskCache
                )
                SettingsField(
                    label: "Disk cache directory",
                    hint: "Must stay under ~/.llmserverplus. Leave empty for ~/.llmserverplus/disk-cache."
                ) {
                    StyledSettingsTextField(text: diskCacheDirectoryBinding, placeholder: "default")
                }
                SettingsField(
                    label: "Disk cache size limit (GB)",
                    hint: "Maximum disk space for cached prefix blocks."
                ) {
                    StyledSettingsTextField(text: diskCacheMaxGBBinding, placeholder: "10")
                }
                TagBadge(text: "Requires restart")
            }
        }
    }

    var actionButtons: some View {
        HStack(spacing: 10) {
            Button("Save Settings") {
                Task {
                    do {
                        try await viewModel.saveSettings()
                    } catch {
                        viewModel.lastError = error.localizedDescription
                    }
                }
            }
            .buttonStyle(SettingsButtonStyle(isPrimary: true))

            Button("Open Config in Finder") {
                viewModel.openConfigInFinder()
            }
            .buttonStyle(SettingsButtonStyle())

            Spacer()

            Button("Reset to Defaults") {
                do {
                    try viewModel.resetToDefaults()
                } catch {
                    viewModel.lastError = error.localizedDescription
                }
            }
            .buttonStyle(SettingsButtonStyle())
        }
    }

    @ViewBuilder private var runtimeProfileFields: some View {
        SettingsField(
            label: "Runtime profile",
            hint: "Choose a profile for common local inference priorities; explicit numeric overrides below still win."
        ) {
            Picker("Runtime profile", selection: $viewModel.editableConfig.runtimeProfile) {
                ForEach(RuntimeProfile.allCases, id: \.self) { profile in
                    Text(profile.displayName).tag(profile)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        SettingsField(
            label: "Speculative decoding",
            hint: "Off is the safe default. Auto prefers in-checkpoint MTP when the checkpoint keeps MTP heads, otherwise a validated DFlash drafter."
        ) {
            Picker("Speculative decoding", selection: $viewModel.editableConfig.speculativeDecodingProfile) {
                ForEach(SpeculativeDecodingProfile.allCases, id: \.self) { profile in
                    Text(profile.displayName).tag(profile)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        SettingsField(
            label: "Speculative block size",
            hint: "Tokens drafted per verify round (1–16). Request block_size overrides this."
        ) {
            Stepper(
                value: $viewModel.editableConfig.speculativeBlockSize,
                in: SpeculativeDecodingLimits.minBlockSize ... SpeculativeDecodingLimits.maxBlockSize
            ) {
                Text("\(viewModel.editableConfig.speculativeBlockSize)")
                    .monospacedDigit()
            }
        }
        SettingsField(
            label: "Draft model paths",
            hint: "One target-model = drafter-path mapping per line. Paths must remain inside the models directory."
        ) {
            TextEditor(text: draftModelPathsBinding)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 72)
        }
    }

    @ViewBuilder private var queueingAndBoundsFields: some View {
        SettingsField(
            label: "Concurrent inference slots",
            hint: "Number of requests that can run in parallel (1–8)."
        ) {
            Stepper(value: $viewModel.editableConfig.maxConcurrentInferenceSlots, in: 1 ... 8) {
                Text("\(viewModel.editableConfig.maxConcurrentInferenceSlots)")
                    .monospacedDigit()
            }
        }
        SettingsField(
            label: "Inference queue depth",
            hint: "Maximum requests queued while all slots are busy (0 = unlimited)."
        ) {
            Stepper(value: $viewModel.editableConfig.maxInferenceQueueDepth, in: 0 ... 256) {
                Text("\(viewModel.editableConfig.maxInferenceQueueDepth)")
                    .monospacedDigit()
            }
        }
        SettingsField(
            label: "Max prompt tokens",
            hint: "Reject local chat requests whose prompt exceeds this many tokens, before prefill. Empty disables the bound."
        ) {
            TextField("unlimited", text: optionalIntBinding(\.maxPromptTokens))
                .monospacedDigit()
                .frame(maxWidth: 120)
        }
        SettingsField(
            label: "Max queue wait (ms)",
            hint: "Fail a queued request that waited longer than this instead of starting it. Empty disables the bound."
        ) {
            TextField("unlimited", text: optionalDoubleBinding(\.maxQueueWaitMs))
                .monospacedDigit()
                .frame(maxWidth: 120)
        }
    }

    @ViewBuilder private var modelCacheFields: some View {
        SettingsField(
            label: "Max cached models",
            hint: "Maximum MLX models kept in memory at once. Older models are evicted LRU when exceeded."
        ) {
            Stepper(value: $viewModel.editableConfig.maxCachedModels, in: 1 ... 8) {
                Text("\(viewModel.editableConfig.maxCachedModels)")
                    .monospacedDigit()
            }
        }
        SettingsField(
            label: "Model idle timeout",
            hint: "Seconds of inactivity before an unused cached model is unloaded (0 = never unload on idle)."
        ) {
            Stepper(value: $viewModel.editableConfig.modelIdleTimeoutSeconds, in: 0 ... 86400, step: 60) {
                Text(
                    viewModel.editableConfig.modelIdleTimeoutSeconds == 0
                        ? "Never"
                        : "\(viewModel.editableConfig.modelIdleTimeoutSeconds)s"
                )
                .monospacedDigit()
            }
        }
    }

    @ViewBuilder private var samplingOverrideRows: some View {
        HStack(alignment: .top, spacing: 10) {
            SettingsField(
                label: "Local top-p",
                hint: "Optional default nucleus sampling value. Leave empty for automatic default."
            ) {
                StyledSettingsTextField(text: optionalFloatBinding(\.localTopP), placeholder: "auto")
            }
            .frame(maxWidth: .infinity)
            SettingsField(
                label: "Local KV bits",
                hint: "Optional KV quantization override, for example 8. Leave empty for auto policy."
            ) {
                StyledSettingsTextField(text: optionalIntBinding(\.localKVBits), placeholder: "auto")
            }
            .frame(maxWidth: .infinity)
        }
        HStack(alignment: .top, spacing: 10) {
            SettingsField(label: "KV group size", hint: "Optional group size override for quantized KV cache.") {
                StyledSettingsTextField(text: optionalIntBinding(\.localKVGroupSize), placeholder: "auto")
            }
            .frame(maxWidth: .infinity)
            SettingsField(
                label: "Quantized KV start",
                hint: "Optional token offset where KV quantization begins."
            ) {
                StyledSettingsTextField(text: optionalIntBinding(\.localQuantizedKVStart), placeholder: "auto")
            }
            .frame(maxWidth: .infinity)
        }
        HStack(alignment: .top, spacing: 10) {
            SettingsField(label: "Max KV size", hint: "Optional maximum KV cache size in tokens.") {
                StyledSettingsTextField(text: optionalIntBinding(\.localMaxKVSize), placeholder: "auto")
            }
            .frame(maxWidth: .infinity)
            SettingsField(label: "Prefill step size", hint: "Optional prefill chunk size override.") {
                StyledSettingsTextField(text: optionalIntBinding(\.localPrefillStepSize), placeholder: "auto")
            }
            .frame(maxWidth: .infinity)
        }
        HStack(alignment: .top, spacing: 10) {
            SettingsField(
                label: "Wired memory limit",
                hint: "Optional wired memory limit in MB for MLX model allocation (macOS 26+). Leave empty for automatic."
            ) {
                StyledSettingsTextField(text: optionalIntBinding(\.localWiredLimitMB), placeholder: "auto")
            }
            .frame(maxWidth: .infinity)
            Spacer()
                .frame(maxWidth: .infinity)
        }
    }

    private var diskCacheDirectoryBinding: Binding<String> {
        Binding(
            get: { viewModel.editableConfig.diskCacheDirectory ?? "" },
            set: { viewModel.editableConfig.diskCacheDirectory = $0.isEmpty ? nil : $0 }
        )
    }

    private var diskCacheMaxGBBinding: Binding<String> {
        Binding(
            get: {
                let value = viewModel.editableConfig.diskCacheMaxGB
                return value.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(value)) : String(value)
            },
            set: {
                if let parsed = Float($0) {
                    viewModel.editableConfig.diskCacheMaxGB = max(0.1, parsed)
                }
            }
        )
    }

    private var draftModelPathsBinding: Binding<String> {
        Binding(
            get: {
                viewModel.editableConfig.draftModelPaths
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key) = \($0.value)" }
                    .joined(separator: "\n")
            },
            set: { value in
                var paths: [String: String] = [:]
                for line in value.split(whereSeparator: \.isNewline) {
                    let parts = line.split(separator: "=", maxSplits: 1).map {
                        $0.trimmingCharacters(in: .whitespaces)
                    }
                    guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { continue }
                    paths[parts[0]] = parts[1]
                }
                viewModel.editableConfig.draftModelPaths = paths
            }
        )
    }

    private func optionalIntBinding(_ keyPath: WritableKeyPath<ServerConfig, Int?>) -> Binding<String> {
        Binding(
            get: { viewModel.editableConfig[keyPath: keyPath].map(String.init) ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                viewModel.editableConfig[keyPath: keyPath] = trimmed.isEmpty ? nil : Int(trimmed)
            }
        )
    }

    private func optionalDoubleBinding(_ keyPath: WritableKeyPath<ServerConfig, Double?>) -> Binding<String> {
        Binding(
            get: { viewModel.editableConfig[keyPath: keyPath].map { String($0) } ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                viewModel.editableConfig[keyPath: keyPath] = trimmed.isEmpty ? nil : Double(trimmed)
            }
        )
    }

    private func optionalFloatBinding(_ keyPath: WritableKeyPath<ServerConfig, Float?>) -> Binding<String> {
        Binding(
            get: { viewModel.editableConfig[keyPath: keyPath].map { String($0) } ?? "" },
            set: { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                viewModel.editableConfig[keyPath: keyPath] = trimmed.isEmpty ? nil : Float(trimmed)
            }
        )
    }
}
