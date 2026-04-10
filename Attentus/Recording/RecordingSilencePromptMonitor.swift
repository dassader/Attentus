import Combine
import Foundation

@MainActor
final class RecordingSilencePromptMonitor {
    var onStopRequested: (() -> Void)?

    private let defaults: UserDefaults
    private let promptController: RecordingSilencePromptController

    private var silencePromptTask: Task<Void, Never>?
    private var lastLiveTranscriptActivityAt: Date?
    private var silencePromptShownForActivityAt: Date?
    private var isRecording = false
    private var isBusy = false
    private var currentPhase: LiveTranscriptPhase = .hidden
    private var userDefaultsDidChangeCancellable: AnyCancellable?

    init(
        defaults: UserDefaults = .standard,
        promptController: RecordingSilencePromptController? = nil
    ) {
        self.defaults = defaults
        self.promptController = promptController ?? RecordingSilencePromptController()

        self.promptController.onContinue = { [weak self] in
            self?.registerLiveTranscriptActivity(at: Date())
        }
        self.promptController.onStop = { [weak self] in
            self?.onStopRequested?()
        }

        userDefaultsDidChangeCancellable = NotificationCenter.default
            .publisher(for: UserDefaults.didChangeNotification, object: defaults)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.refreshSilencePromptConfiguration()
                }
            }
    }

    func handleSnapshotUpdate(
        _ snapshot: LiveTranscriptSnapshot,
        previousSnapshot: LiveTranscriptSnapshot,
        isRecording: Bool,
        isBusy: Bool
    ) {
        self.isRecording = isRecording
        self.isBusy = isBusy
        currentPhase = snapshot.phase

        switch snapshot.phase {
        case .listening:
            let now = Date()
            let previousTranscriptText = previousSnapshot.persistedTranscriptText
            let currentTranscriptText = snapshot.persistedTranscriptText

            if currentTranscriptText != previousTranscriptText, currentTranscriptText != nil {
                registerLiveTranscriptActivity(at: now)
                return
            }

            if previousSnapshot.phase != .listening {
                registerLiveTranscriptActivity(at: now)
            }
        case .preparing:
            cancelSilencePromptPresentation(clearShownToken: true)
            lastLiveTranscriptActivityAt = nil
        case .hidden, .unavailable, .failed:
            reset()
        }
    }

    func reset() {
        isRecording = false
        isBusy = false
        currentPhase = .hidden
        cancelSilencePromptPresentation(clearShownToken: true)
        lastLiveTranscriptActivityAt = nil
    }

    private func registerLiveTranscriptActivity(at date: Date) {
        lastLiveTranscriptActivityAt = date
        silencePromptShownForActivityAt = nil
        promptController.hide()
        scheduleSilencePrompt(after: date)
    }

    private func scheduleSilencePrompt(after activityDate: Date) {
        cancelSilencePromptPresentation(clearShownToken: true)
        guard isSilencePromptEnabled else { return }

        silencePromptTask = Task { @MainActor [weak self] in
            guard let self else { return }

            try? await Task.sleep(for: silencePromptThreshold)
            guard !Task.isCancelled else { return }

            presentSilencePromptIfNeeded(for: activityDate)
        }
    }

    private func presentSilencePromptIfNeeded(for activityDate: Date) {
        guard isSilencePromptEnabled else { return }
        guard isRecording, !isBusy else { return }
        guard currentPhase == .listening else { return }
        guard lastLiveTranscriptActivityAt == activityDate else { return }
        guard silencePromptShownForActivityAt != activityDate else { return }

        silencePromptShownForActivityAt = activityDate
        promptController.show(silenceSince: activityDate)
    }

    private func refreshSilencePromptConfiguration() {
        guard isRecording, !isBusy else { return }
        guard currentPhase == .listening else { return }
        guard let lastActivityDate = lastLiveTranscriptActivityAt else { return }

        guard isSilencePromptEnabled else {
            cancelSilencePromptPresentation(clearShownToken: true)
            return
        }

        let silenceDuration = Date().timeIntervalSince(lastActivityDate)
        let thresholdDuration = Double(silencePromptThresholdMinutes * 60)

        if silenceDuration >= thresholdDuration {
            presentSilencePromptIfNeeded(for: lastActivityDate)
        } else {
            cancelSilencePromptPresentation(clearShownToken: true)
            scheduleSilencePrompt(after: lastActivityDate)
        }
    }

    private func cancelSilencePromptPresentation(clearShownToken: Bool) {
        silencePromptTask?.cancel()
        silencePromptTask = nil
        if clearShownToken {
            silencePromptShownForActivityAt = nil
        }
        promptController.hide()
    }

    private var isSilencePromptEnabled: Bool {
        if defaults.object(forKey: AppSettingsKeys.liveTranscriptSilencePromptEnabled) == nil {
            return AppSettingsDefaults.liveTranscriptSilencePromptEnabled
        }

        return defaults.bool(forKey: AppSettingsKeys.liveTranscriptSilencePromptEnabled)
    }

    private var silencePromptThresholdMinutes: Int {
        let storedValue: Int

        if let rawValue = defaults.object(forKey: AppSettingsKeys.liveTranscriptSilencePromptDelayMinutes) as? Int {
            storedValue = rawValue
        } else {
            storedValue = AppSettingsDefaults.liveTranscriptSilencePromptDelayMinutes
        }

        return min(
            max(storedValue, AppSettingsRanges.liveTranscriptSilencePromptDelayMinutes.lowerBound),
            AppSettingsRanges.liveTranscriptSilencePromptDelayMinutes.upperBound
        )
    }

    private var silencePromptThreshold: Duration {
        .seconds(silencePromptThresholdMinutes * 60)
    }
}
