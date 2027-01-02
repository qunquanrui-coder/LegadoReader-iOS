import SwiftUI

/// Advanced Theatre TTS Intelligence configuration:
/// - Sleep timer ("播完本章" + 30s gentle fade-out)
/// - Per-book character-to-actor voice bindings
/// - Web-novel pronunciation dictionary & divider skip
/// - Optional Custom Online AI TTS (OpenAI-compatible / Legado HttpTTS)
@MainActor
public struct TTSIntelligenceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var intel = SpeechIntelligenceStore.shared
    @ObservedObject private var speech = SpeechSynthesizerManager.shared

    let currentBookTitle: String

    @State private var newCharacterName = ""
    @State private var newCharacterActor: NeuralVoiceActor = .xiaoxiao
    @State private var newRuleSource = ""
    @State private var newRuleReplacement = ""
    @State private var newRuleBookScoped = false
    @State private var customAPIKey = ""
    @State private var lastPersistedAPIKey = ""
    @State private var loadedKeyMode: CustomHTTPTTSConfig.Mode = .disabled
    @State private var statusBanner = ""

    public init(currentBookTitle: String = "") {
        self.currentBookTitle = currentBookTitle
    }

    public var body: some View {
        NavigationStack {
            Form {
                // 1. Sleep & Playback Intelligence
                Section {
                    HStack(spacing: 6) {
                        sleepModePill("关闭", mode: .off)
                        sleepModePill("15分", mode: .minutes(15))
                        sleepModePill("30分", mode: .minutes(30))
                        sleepModePill("60分", mode: .minutes(60))
                        sleepModePill("播完本章", mode: .endOfChapter)
                    }
                    .padding(.vertical, 2)

                    Toggle("定时结束前 30 秒音量渐弱淡出", isOn: $intel.sleepFadeOutEnabled)
                        .tint(AppPalette.celadon)
                    Toggle("自动跳过分割线与作者废话行", isOn: $intel.autoSkipDividers)
                        .tint(AppPalette.inkAccent)
                } header: {
                    Text("睡前定时与智能节奏")
                } footer: {
                    Text("开启多角色剧场模式时，引擎会自动记忆本章人物声线并在连续对话中交替切换，同时为内心独白与章首报幕注入自然气口停顿。")
                }
                .listRowBackground(AppPalette.solidCardBackground)

                // 1.5 Voice Audition Preview
                Section {
                    HStack(spacing: 10) {
                        Picker("主讲主播", selection: Binding(
                            get: { speech.selectedVoice },
                            set: { actor in
                                Haptics.selection()
                                speech.setVoice(actor)
                            }
                        )) {
                            ForEach(NeuralVoiceActor.allCases) { actor in
                                Text(actor.displayName).tag(actor)
                            }
                        }
                        .tint(AppPalette.inkAccent)

                        Button {
                            Haptics.light()
                            speech.auditionVoice(speech.selectedVoice)
                        } label: {
                            let isPlayingSample = (speech.auditioningVoice == speech.selectedVoice)
                            HStack(spacing: 4) {
                                Image(systemName: isPlayingSample ? "stop.circle.fill" : "play.circle.fill")
                                Text(isPlayingSample ? "停止" : "试听")
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(AppPalette.inkAccent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(AppPalette.inkAccent.opacity(0.12)))
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(speech.auditioningVoice == speech.selectedVoice ? "停止试听" : "试听主讲主播")
                    }
                } header: {
                    Text("主播声线试听")
                } footer: {
                    Text("点击「试听」即时播放一句样音，不影响当前书籍的朗读进度。")
                }
                .listRowBackground(AppPalette.solidCardBackground)

                // 2. Per-Book Character Voice Bindings
                Section {
                    HStack(spacing: 8) {
                        TextField("角色名（如：林婉儿）", text: $newCharacterName)
                            .textFieldStyle(.plain)
                        Picker("主播", selection: $newCharacterActor) {
                            ForEach(NeuralVoiceActor.allCases) { actor in
                                Text(actor.shortName).tag(actor)
                            }
                        }
                        .labelsHidden()
                        .tint(AppPalette.inkAccent)

                        Button {
                            Haptics.light()
                            speech.auditionVoice(newCharacterActor)
                        } label: {
                            Image(systemName: speech.auditioningVoice == newCharacterActor ? "stop.circle.fill" : "speaker.wave.2.circle")
                                .font(.system(size: 18))
                                .foregroundColor(AppPalette.inkAccent)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(
                            speech.auditioningVoice == newCharacterActor
                                ? "停止试听\(newCharacterActor.shortName)"
                                : "试听\(newCharacterActor.shortName)"
                        )

                        Button("绑定") {
                            intel.addVoiceBinding(
                                bookTitle: currentBookTitle,
                                characterName: newCharacterName,
                                actor: newCharacterActor
                            )
                            newCharacterName = ""
                            statusBanner = "已保存角色专属声线绑定"
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(AppPalette.inkAccent)
                        .disabled(newCharacterName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    let activeBindings = intel.voiceBindings.filter {
                        $0.bookTitle.isEmpty || currentBookTitle.isEmpty || $0.bookTitle == currentBookTitle
                    }
                    if activeBindings.isEmpty {
                        Text("未手动绑定时将自动按人物语境分配 5 类剧场声线（旁白 / 青年男 / 少女女 / 苍老前辈 / 冷峻威严）。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(activeBindings) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.characterName)
                                        .font(.system(size: 14, weight: .semibold, design: .serif))
                                    if !item.bookTitle.isEmpty {
                                        Text("《\(item.bookTitle)》")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                Spacer()
                                Text(item.actor.displayName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(AppPalette.inkAccent)
                            }
                        }
                        .onDelete { offsets in
                            let ids = offsets.compactMap { activeBindings.indices.contains($0) ? activeBindings[$0].id : nil }
                            ids.forEach { intel.deleteVoiceBinding(id: $0) }
                        }
                    }
                } header: {
                    Text("角色专属声线绑定")
                }
                .listRowBackground(AppPalette.solidCardBackground)

                // 3. Pronunciation Dictionary
                Section {
                    HStack(spacing: 8) {
                        TextField("原词（如：重瞳）", text: $newRuleSource)
                        Text("→")
                            .foregroundColor(.secondary)
                        TextField("读音（如：虫瞳）", text: $newRuleReplacement)
                    }
                    if !currentBookTitle.isEmpty {
                        Toggle("仅对《\(currentBookTitle)》生效", isOn: $newRuleBookScoped)
                            .tint(AppPalette.inkAccent)
                    }
                    Button("添加读音纠正") {
                        intel.addPronunciationRule(
                            source: newRuleSource,
                            replacement: newRuleReplacement,
                            bookScope: newRuleBookScoped ? currentBookTitle : nil
                        )
                        newRuleSource = ""
                        newRuleReplacement = ""
                        statusBanner = "已添加多音字/人名读音纠正规则"
                    }
                    .fontWeight(.semibold)
                    .foregroundColor(AppPalette.inkAccent)
                    .disabled(
                        newRuleSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                        newRuleReplacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )

                    ForEach(intel.pronunciationRules) { rule in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(rule.source)  →  \(rule.replacement)")
                                    .font(.system(size: 13.5, weight: .medium))
                                if let scope = rule.bookScope, !scope.isEmpty {
                                    Text("仅限《\(scope)》")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { rule.isEnabled },
                                set: { _ in intel.togglePronunciationRule(id: rule.id) }
                            ))
                            .labelsHidden()
                            .tint(AppPalette.celadon)
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.compactMap { intel.pronunciationRules.indices.contains($0) ? intel.pronunciationRules[$0].id : nil }
                        ids.forEach { intel.deletePronunciationRule(id: $0) }
                    }

                    Button("恢复默认网文多音字词典") {
                        intel.resetPronunciationRules()
                        statusBanner = "已恢复内置读音纠正词典"
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                } header: {
                    Text("多音字与生僻词读音纠正（\(intel.pronunciationRules.filter(\.isEnabled).count) 条启用）")
                }
                .listRowBackground(AppPalette.solidCardBackground)

                // 4. Optional Custom AI TTS Endpoint
                Section {
                    Picker("语音合成引擎", selection: $intel.customTTSConfig.mode) {
                        ForEach(CustomHTTPTTSConfig.Mode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .tint(AppPalette.inkAccent)

                    if intel.customTTSConfig.mode == .openAICompatible {
                        TextField("API 地址（如 https://api.siliconflow.cn/v1/audio/speech）", text: $intel.customTTSConfig.endpointURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        TextField("模型名（如 FunAudioLLM/CosyVoice2-0.5B）", text: $intel.customTTSConfig.model)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        TextField("音色名（voice）", text: $intel.customTTSConfig.voiceName)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        SecureField("API Key（安全存入系统钥匙串）", text: $customAPIKey)
                            .onSubmit {
                                commitAPIKeyIfNeeded(for: .openAICompatible)
                            }
                    } else if intel.customTTSConfig.mode == .legadoHttpTemplate {
                        TextField("URL 模板（支持 {{speakText}} 与 {{speakSpeed}}）", text: $intel.customTTSConfig.urlTemplate)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        SecureField("可选 Bearer Token（存入钥匙串）", text: $customAPIKey)
                            .onSubmit {
                                commitAPIKeyIfNeeded(for: .legadoHttpTemplate)
                            }
                    }
                } header: {
                    Text("语音合成引擎与隐私")
                } footer: {
                    Text("选择「内置微软神经网络（在线）」时，朗读段落会发送至微软 Edge 语音接口合成音频，失败时自动降级为本机系统语音；若朗读私人本地文档或希望零外发，请切换为「仅本机系统语音（离线）」。自定义在线 API 异常时也仅降级至本机语音，不会转送其他第三方。")
                }
                .listRowBackground(AppPalette.solidCardBackground)

                if !statusBanner.isEmpty {
                    Section {
                        Text(statusBanner)
                            .font(.caption)
                            .foregroundColor(AppPalette.celadon)
                    }
                    .listRowBackground(AppPalette.solidCardBackground)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppPalette.canvasBackground.ignoresSafeArea())
            .toolbarBackground(AppPalette.canvasBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle("智能听书工坊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") {
                        commitAPIKeyIfNeeded(for: loadedKeyMode)
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppPalette.inkAccent)
                }
            }
            .onAppear {
                loadAPIKey(for: intel.customTTSConfig.mode)
            }
            .onChange(of: intel.customTTSConfig.mode) { newMode in
                commitAPIKeyIfNeeded(for: loadedKeyMode)
                loadAPIKey(for: newMode)
            }
            .onDisappear {
                speech.stopAudition()
                commitAPIKeyIfNeeded(for: loadedKeyMode)
            }
        }
    }

    private func loadAPIKey(for mode: CustomHTTPTTSConfig.Mode) {
        loadedKeyMode = mode
        guard mode == .openAICompatible || mode == .legadoHttpTemplate else {
            lastPersistedAPIKey = ""
            customAPIKey = ""
            return
        }
        let loaded = intel.loadCustomAPIKey(for: mode)
        lastPersistedAPIKey = loaded
        customAPIKey = loaded
    }

    private func commitAPIKeyIfNeeded(for mode: CustomHTTPTTSConfig.Mode) {
        guard mode == .openAICompatible || mode == .legadoHttpTemplate else { return }
        guard customAPIKey != lastPersistedAPIKey else { return }
        lastPersistedAPIKey = customAPIKey
        intel.saveCustomAPIKey(customAPIKey, for: mode)
    }

    private func sleepModePill(_ title: String, mode: SleepTimerMode) -> some View {
        let active = (speech.sleepTimerMode == mode)
        return Button {
            Haptics.selection()
            speech.setSleepTimerMode(mode)
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(active ? AppPalette.solidAccentFill : AppPalette.solidCardBackground)
                )
                .overlay(
                    Capsule()
                        .stroke(active ? Color.clear : AppPalette.solidCardBorder, lineWidth: 1)
                )
                .foregroundColor(active ? .white : AppPalette.primaryInk)
        }
        .buttonStyle(.plain)
    }
}
