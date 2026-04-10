
import AppKit
import AVFAudio
import Combine
import CoreGraphics
import EventKit
import Foundation
import Speech

@MainActor
final class AppPreflightViewModel: ObservableObject {
    @Published private var states: [PreflightCheckKind: PreflightCheckState] = [:]
    @Published private var pendingRequests: Set<PreflightCheckKind> = []
    @Published private(set) var isChecking = true
    @Published private(set) var hasCompletedInitialCheck = false
    @Published private(set) var hasDismissedSetup = false
    @Published private(set) var isShowingRecommendedSetup = false
    @Published private(set) var speechLocale: Locale
    @Published private(set) var speechAssetProgress: Double?
    @Published private(set) var availableSpeechLocales: [SpeechLocaleOption] = []
    @Published private(set) var isLoadingSpeechLocales = false

    private let defaults = UserDefaults.standard
    private let calendarStore = EKEventStore()
    private let speechLocaleKey = "preflight.speechLocale.identifier"
    private let localeCatalog = SpeechLocaleCatalog()
    private var speechAssetProgressObservation: NSKeyValueObservation?
    private var calendarGrantGraceDeadline: Date?

    init() {
        if let storedIdentifier = defaults.string(forKey: speechLocaleKey), !storedIdentifier.isEmpty {
            speechLocale = Locale(identifier: storedIdentifier)
        } else {
            speechLocale = Locale.autoupdatingCurrent
        }
    }

    private func calendarState() -> PreflightCheckState {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized:
            calendarGrantGraceDeadline = nil
            return .granted
        case .denied, .restricted, .writeOnly:
            return .denied
        case .notDetermined:
            if let calendarGrantGraceDeadline, calendarGrantGraceDeadline > Date() {
                return .granted
            }
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }

    var screen: PreflightScreen {
        if !hasCompletedInitialCheck && isChecking {
            return .checking
        }

        if hasPendingBlockingSetupItems && !hasDismissedSetup {
            return .setup
        }

        if isShowingRecommendedSetup && hasPendingSetupRecommendations {
            return .setup
        }

        return .dashboard
    }

    var isFullyReady: Bool {
        PreflightCheckKind.allCases
            .filter(\.blocksPrimaryReadiness)
            .allSatisfy { states[$0]?.isSatisfied == true }
    }

    var hasPendingSetupRecommendations: Bool {
        PreflightCheckKind.allCases.contains { states[$0]?.isSatisfied == false }
    }

    var hasPendingBlockingSetupItems: Bool {
        PreflightCheckKind.allCases
            .filter(\.blocksPrimaryReadiness)
            .contains { states[$0]?.isSatisfied == false }
    }

    var speechLocaleDisplayName: String {
        localeCatalog.localeDisplayName(for: speechLocale)
    }

    var guidedSetupItems: [GuidedSetupItem] {
        PreflightCheckKind.allCases.compactMap { item(for: $0) }
    }

    func runPreflightIfNeeded() async {
        guard !hasCompletedInitialCheck else { return }
        await runPreflightCheck()
    }

    func loadSpeechLocaleOptionsIfNeeded() async {
        guard availableSpeechLocales.isEmpty else { return }
        _ = await loadSupportedSpeechLocales()
    }

    func selectSpeechLocale(_ locale: Locale) async {
        let shouldStayOnDashboard = screen == .dashboard
        if shouldStayOnDashboard {
            hasDismissedSetup = true
        }

        let supportedLocales = await loadSupportedSpeechLocales()
        let resolvedLocale = localeCatalog.bestMatchingLocale(for: locale, in: supportedLocales) ?? locale
        speechLocale = resolvedLocale
        persistSpeechLocale(resolvedLocale)
        await runPreflightCheck()
    }

    func runPreflightCheck() async {
        isChecking = true

        let currentLocale = await resolveSpeechLocale()
        speechLocale = currentLocale
        persistSpeechLocale(currentLocale)

        states[.microphone] = microphoneState()
        states[.screenRecording] = screenRecordingState()
        states[.speechRecognition] = speechRecognitionState()
        states[.calendar] = calendarState()
        states[.speechAssets] = await speechAssetsState(for: currentLocale)

        if !hasPendingBlockingSetupItems {
            hasDismissedSetup = true
        }

        if !hasPendingSetupRecommendations {
            isShowingRecommendedSetup = false
        }

        hasCompletedInitialCheck = true
        isChecking = false
    }

    func handleAppDidBecomeActive() async {
        await runPreflightCheck()
    }

    private func refreshPresentationState() {
        if !hasPendingBlockingSetupItems {
            hasDismissedSetup = true
        }

        if !hasPendingSetupRecommendations {
            isShowingRecommendedSetup = false
        }
    }

    func dismissSetupFlow() {
        hasDismissedSetup = true
        isShowingRecommendedSetup = false
    }

    func resumeSetupFlow() {
        hasDismissedSetup = false
        isShowingRecommendedSetup = true
    }

    func isRequestInFlight(for kind: PreflightCheckKind) -> Bool {
        pendingRequests.contains(kind)
    }

    func requestAction(for kind: PreflightCheckKind) async {
        pendingRequests.insert(kind)
        defer { pendingRequests.remove(kind) }

        let resolvedState: PreflightCheckState?
        switch kind {
        case .microphone:
            await requestMicrophoneAccess()
            resolvedState = nil
        case .screenRecording:
            await requestScreenRecordingAccess()
            resolvedState = nil
        case .speechRecognition:
            await requestSpeechRecognitionAccess()
            resolvedState = nil
        case .calendar:
            resolvedState = await requestCalendarAccess()
        case .speechAssets:
            await prepareSpeechAssets()
            resolvedState = nil
        }

        if let resolvedState {
            states[kind] = resolvedState
            refreshPresentationState()
            return
        }

        await runPreflightCheck()
    }

    func openSystemSettings(for kind: PreflightCheckKind) {
        let deepLink: URL?

        switch kind {
        case .microphone:
            deepLink = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        case .screenRecording:
            deepLink = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        case .speechRecognition:
            deepLink = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
        case .calendar:
            deepLink = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
        case .speechAssets:
            deepLink = nil
        }

        if let deepLink, NSWorkspace.shared.open(deepLink) {
            return
        }

        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }

    private func item(for kind: PreflightCheckKind) -> GuidedSetupItem? {
        guard let state = states[kind], !state.isSatisfied else {
            return nil
        }

        switch kind {
        case .microphone:
            return GuidedSetupItem(
                kind: kind,
                state: state,
                summary: "Capture your voice from the microphone during each audio capture.",
                guidance: state == .denied ? "Open System Settings to allow microphone access before you record." : nil,
                action: state == .notDetermined ? .requestAccess : .openSystemSettings
            )

        case .screenRecording:
            return GuidedSetupItem(
                kind: kind,
                state: state,
                summary: "Capture system and call audio through macOS Screen Recording.",
                guidance: state == .denied ? "Request access. macOS may send you to System Settings for Screen Recording." : nil,
                action: .requestAccess
            )

        case .speechRecognition:
            return GuidedSetupItem(
                kind: kind,
                state: state,
                summary: "Prepare speech recognition access for future transcript workflows.",
                guidance: state == .denied ? "Open System Settings to allow speech recognition for transcripts." : nil,
                action: state == .notDetermined ? .requestAccess : .openSystemSettings
            )

        case .calendar:
            return GuidedSetupItem(
                kind: kind,
                state: state,
                summary: "Use the active calendar event title as the default capture name.",
                guidance: state == .denied ? "Allow Calendar access so Attentus can save captures with the calendar event title instead of a random ID." : nil,
                action: state == .notDetermined ? .requestAccess : .openSystemSettings
            )

        case .speechAssets:
            let guidance: String?
            let action: GuidedSetupAction?

            switch state {
            case .needsDownload:
                guidance = "The download can continue in the background and will not block the app."
                action = .prepareAssets
            case .downloading:
                guidance = "Attentus is already preparing these assets in the background."
                action = nil
            case .unsupported:
                guidance = "This locale is unavailable today, but the rest of Attentus still works."
                action = nil
            case .denied, .notDetermined, .granted, .ready:
                guidance = nil
                action = nil
            }

            return GuidedSetupItem(
                kind: kind,
                state: state,
                summary: "Download the \(speechLocaleDisplayName) assets used by future transcripts.",
                guidance: guidance,
                action: action
            )
        }
    }

    private func microphoneState() -> PreflightCheckState {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            .granted
        case .denied:
            .denied
        case .undetermined:
            .notDetermined
        @unknown default:
            .notDetermined
        }
    }

    private func screenRecordingState() -> PreflightCheckState {
        if CGPreflightScreenCaptureAccess() {
            return .granted
        }

        return .notDetermined
    }

    private func speechRecognitionState() -> PreflightCheckState {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            .granted
        case .denied, .restricted:
            .denied
        case .notDetermined:
            .notDetermined
        @unknown default:
            .notDetermined
        }
    }

    private func speechAssetsState(for locale: Locale) async -> PreflightCheckState {
        guard SpeechTranscriber.isAvailable else {
            return .unsupported
        }

        let supportedLocales = await loadSupportedSpeechLocales()
        guard localeCatalog.bestMatchingLocale(for: locale, in: supportedLocales) != nil else {
            return .unsupported
        }

        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        switch await AssetInventory.status(forModules: [module]) {
        case .installed:
            return .ready
        case .supported:
            return .needsDownload
        case .downloading:
            return .downloading
        case .unsupported:
            return .unsupported
        @unknown default:
            return .unsupported
        }
    }

    private func requestMicrophoneAccess() async {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { _ in
                continuation.resume()
            }
        }
    }

    private func requestScreenRecordingAccess() async {
        _ = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let granted = CGRequestScreenCaptureAccess()
                continuation.resume(returning: granted)
            }
        }
    }

    private func requestSpeechRecognitionAccess() async {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { _ in
                continuation.resume()
            }
        }
    }

    private func requestCalendarAccess() async -> PreflightCheckState? {
        do {
            let granted = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
                calendarStore.requestFullAccessToEvents { granted, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: granted)
                    }
                }
            }

            let resolvedState = await waitForCalendarPermissionResolution(afterGrant: granted)
            if granted {
                calendarGrantGraceDeadline = Date().addingTimeInterval(2)
                return .granted
            }

            return resolvedState == .notDetermined ? .denied : resolvedState
        } catch {
            return nil
        }
    }

    private func waitForCalendarPermissionResolution(afterGrant granted: Bool) async -> PreflightCheckState {
        for _ in 0..<12 {
            calendarStore.reset()
            let state = calendarState()
            if state != .notDetermined {
                return state
            }

            try? await Task.sleep(for: .milliseconds(150))
        }

        return granted ? .granted : calendarState()
    }

    private func prepareSpeechAssets() async {
        let module = SpeechTranscriber(locale: speechLocale, preset: .transcription)

        do {
            guard let installationRequest = try await AssetInventory.assetInstallationRequest(supporting: [module]) else {
                return
            }

            speechAssetProgressObservation = installationRequest.progress.observe(\.fractionCompleted, options: [.initial, .new]) { [weak self] progress, _ in
                let value = progress.fractionCompleted

                Task { @MainActor [weak self] in
                    self?.speechAssetProgress = value
                }
            }

            try await installationRequest.downloadAndInstall()
        } catch {
            speechAssetProgress = nil
            speechAssetProgressObservation = nil
            return
        }

        speechAssetProgress = nil
        speechAssetProgressObservation = nil
    }

    private func resolveSpeechLocale() async -> Locale {
        let preferredLocale: Locale
        if let storedIdentifier = defaults.string(forKey: speechLocaleKey), !storedIdentifier.isEmpty {
            preferredLocale = Locale(identifier: storedIdentifier)
        } else {
            preferredLocale = Locale.autoupdatingCurrent
        }

        let supportedLocales = await loadSupportedSpeechLocales()
        return localeCatalog.bestMatchingLocale(for: preferredLocale, in: supportedLocales) ?? preferredLocale
    }

    private func loadSupportedSpeechLocales() async -> [Locale] {
        isLoadingSpeechLocales = true
        defer { isLoadingSpeechLocales = false }

        let supportedLocales = await SpeechTranscriber.supportedLocales
        availableSpeechLocales = localeCatalog.makeOptions(from: supportedLocales)
        return availableSpeechLocales.map(\.locale)
    }

    private func persistSpeechLocale(_ locale: Locale) {
        defaults.set(locale.identifier, forKey: speechLocaleKey)
    }
}
