
import SwiftUI

struct AppSettingsView: View {
    @EnvironmentObject private var recordingController: RecordingController
    @ObservedObject var viewModel: AppPreflightViewModel

    @AppStorage(AppSettingsKeys.liveTranscriptTranslationEnabled)
    private var isLiveTranscriptTranslationEnabled = AppSettingsDefaults.liveTranscriptTranslationEnabled
    @AppStorage(AppSettingsKeys.liveTranscriptTranslationTargetLanguageCode)
    private var translationTargetLanguageCode = AppSettingsDefaults.liveTranscriptTranslationTargetLanguageCode
    @AppStorage(AppSettingsKeys.liveTranscriptSilencePromptEnabled)
    private var isLiveTranscriptSilencePromptEnabled = AppSettingsDefaults.liveTranscriptSilencePromptEnabled
    @AppStorage(AppSettingsKeys.liveTranscriptSilencePromptDelayMinutes)
    private var liveTranscriptSilencePromptDelayMinutes = AppSettingsDefaults.liveTranscriptSilencePromptDelayMinutes

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let lastErrorMessage = recordingController.lastErrorMessage {
                RecordingNoticeView(message: lastErrorMessage)
            }

            SettingsSectionCard(
                title: "Transcription",
                systemImage: "waveform.badge.magnifyingglass"
            ) {
                SettingsControlRow(
                    title: "Speech locale",
                    description: "Choose the locale Attentus should prepare for speech assets and future transcription."
                ) {
                    SpeechLocalePicker(viewModel: viewModel)
                }

                SettingsControlRow(
                    title: "Silence reminder",
                    description: "Ask whether audio capture should continue if no speech is detected for a while during live transcription."
                ) {
                    Toggle("", isOn: $isLiveTranscriptSilencePromptEnabled)
                        .labelsHidden()
                }

                SettingsControlRow(
                    title: "Wait before reminder",
                    description: "Choose how much silence Attentus should wait through before suggesting that you stop the recording."
                ) {
                    Stepper(value: silencePromptDelayBinding, in: AppSettingsRanges.liveTranscriptSilencePromptDelayMinutes) {
                        Text(silencePromptDelayText)
                            .monospacedDigit()
                    }
                    .frame(minWidth: 150, alignment: .trailing)
                }
                .opacity(isLiveTranscriptSilencePromptEnabled ? 1 : 0.58)
                .disabled(!isLiveTranscriptSilencePromptEnabled)
            }

            SettingsSectionCard(
                title: "Translation",
                systemImage: "translate"
            ) {
                SettingsControlRow(
                    title: "Translate on hover",
                    description: "Show an instant translation when you hover a replica in the transcription window."
                ) {
                    Toggle("", isOn: $isLiveTranscriptTranslationEnabled)
                        .labelsHidden()
                }

                SettingsControlRow(
                    title: "Target language",
                    description: "Choose which language transcript replicas should translate into."
                ) {
                    TranslationLanguagePicker(selectedLanguageCode: $translationTargetLanguageCode)
                }
                .opacity(isLiveTranscriptTranslationEnabled ? 1 : 0.58)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            await viewModel.loadSpeechLocaleOptionsIfNeeded()
        }
    }

    private var silencePromptDelayBinding: Binding<Int> {
        Binding(
            get: {
                min(
                    max(
                        liveTranscriptSilencePromptDelayMinutes,
                        AppSettingsRanges.liveTranscriptSilencePromptDelayMinutes.lowerBound
                    ),
                    AppSettingsRanges.liveTranscriptSilencePromptDelayMinutes.upperBound
                )
            },
            set: { newValue in
                liveTranscriptSilencePromptDelayMinutes = min(
                    max(
                        newValue,
                        AppSettingsRanges.liveTranscriptSilencePromptDelayMinutes.lowerBound
                    ),
                    AppSettingsRanges.liveTranscriptSilencePromptDelayMinutes.upperBound
                )
            }
        )
    }

    private var silencePromptDelayText: String {
        let minutes = silencePromptDelayBinding.wrappedValue
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}

private struct SettingsSectionCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            VStack(alignment: .leading, spacing: 14) {
                content
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }
}

private struct SettingsControlRow<Control: View>: View {
    let title: String
    let description: String
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))

                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 24)

            control
        }
    }
}

struct SpeechLocalePicker: View {
    @ObservedObject var viewModel: AppPreflightViewModel

    @State private var isPresentingOptions = false
    @State private var searchText = ""

    var body: some View {
        Button {
            isPresentingOptions.toggle()
        } label: {
            SettingsPickerChrome(title: viewModel.speechLocaleDisplayName)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresentingOptions, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Search languages", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                if viewModel.isLoadingSpeechLocales && viewModel.availableSpeechLocales.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading locales…")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else if filteredOptions.isEmpty {
                    Text("No languages found")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    List {
                        ForEach(filteredOptions) { option in
                            Button {
                                Task {
                                    await viewModel.selectSpeechLocale(option.locale)
                                    searchText = ""
                                    isPresentingOptions = false
                                }
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(option.displayName)
                                            .foregroundStyle(.primary)

                                        Text(option.identifierLabel)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer(minLength: 12)

                                    if option.id == viewModel.speechLocale.identifier {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .padding(16)
            .frame(width: 360, height: 400)
        }
        .task {
            await viewModel.loadSpeechLocaleOptionsIfNeeded()
        }
    }

    private var filteredOptions: [SpeechLocaleOption] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return viewModel.availableSpeechLocales }
        return viewModel.availableSpeechLocales.filter { $0.searchIndex.contains(query) }
    }
}

private struct TranslationLanguagePicker: View {
    @Binding var selectedLanguageCode: String

    @State private var translationLanguageOptions: [TranslationLanguageOption] = []
    @State private var isLoadingTranslationLanguages = false
    @State private var isPresentingOptions = false
    @State private var searchText = ""

    var body: some View {
        Button {
            isPresentingOptions.toggle()
        } label: {
            SettingsPickerChrome(title: selectedLanguageDisplayName)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresentingOptions, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Search languages", text: $searchText)
                    .textFieldStyle(.roundedBorder)

                if isLoadingTranslationLanguages && translationLanguageOptions.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading languages…")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else if filteredOptions.isEmpty {
                    Text("No languages found")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    List {
                        ForEach(filteredOptions) { option in
                            Button {
                                selectedLanguageCode = option.languageCode
                                searchText = ""
                                isPresentingOptions = false
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(option.displayName)
                                            .foregroundStyle(.primary)

                                        Text(option.identifierLabel)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer(minLength: 12)

                                    if option.languageCode == selectedLanguageCode {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .padding(16)
            .frame(width: 360, height: 400)
        }
        .task {
            await loadTranslationLanguagesIfNeeded()
        }
    }

    private var selectedLanguageDisplayName: String {
        AppSettingsTranslationSupport.displayName(for: selectedLanguageCode)
    }

    private var filteredOptions: [TranslationLanguageOption] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return translationLanguageOptions }
        return translationLanguageOptions.filter { $0.searchIndex.contains(query) }
    }

    @MainActor
    private func loadTranslationLanguagesIfNeeded() async {
        guard translationLanguageOptions.isEmpty else { return }
        isLoadingTranslationLanguages = true
        translationLanguageOptions = await AppSettingsTranslationSupport.loadSupportedTranslationLanguages()
        isLoadingTranslationLanguages = false
    }
}

private struct SettingsPickerChrome: View {
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .lineLimit(1)

            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }
}
