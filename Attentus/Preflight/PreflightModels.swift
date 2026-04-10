
import AppKit
import Foundation

enum PreflightScreen {
    case checking
    case setup
    case dashboard
}

enum GuidedSetupAction {
    case requestAccess
    case openSystemSettings
    case prepareAssets
}

enum PreflightCheckKind: String, CaseIterable, Identifiable {
    case microphone
    case screenRecording
    case speechRecognition
    case calendar
    case speechAssets

    var id: Self { self }

    var title: String {
        switch self {
        case .microphone:
            "Microphone"
        case .screenRecording:
            "Screen recording"
        case .speechRecognition:
            "Speech recognition"
        case .calendar:
            "Calendar"
        case .speechAssets:
            "Speech assets"
        }
    }

    var systemImage: String {
        switch self {
        case .microphone:
            "mic.fill"
        case .screenRecording:
            "waveform.badge.magnifyingglass"
        case .speechRecognition:
            "waveform.and.mic"
        case .calendar:
            "calendar"
        case .speechAssets:
            "square.and.arrow.down.fill"
        }
    }

    var blocksPrimaryReadiness: Bool {
        switch self {
        case .microphone, .screenRecording:
            true
        case .speechRecognition, .calendar, .speechAssets:
            false
        }
    }
}

enum PreflightCheckState: Equatable {
    case granted
    case denied
    case notDetermined
    case ready
    case needsDownload
    case downloading
    case unsupported

    var label: String {
        switch self {
        case .granted:
            "granted"
        case .denied:
            "denied"
        case .notDetermined:
            "not determined"
        case .ready:
            "ready"
        case .needsDownload:
            "download required"
        case .downloading:
            "downloading"
        case .unsupported:
            "unsupported"
        }
    }

    var tintColor: NSColor {
        switch self {
        case .granted, .ready:
            .systemGreen
        case .denied:
            .systemRed
        case .notDetermined:
            .systemOrange
        case .needsDownload, .downloading:
            .systemBlue
        case .unsupported:
            .systemGray
        }
    }

    var symbolName: String {
        switch self {
        case .granted, .ready:
            "checkmark.circle.fill"
        case .denied:
            "xmark.circle.fill"
        case .notDetermined:
            "questionmark.circle.fill"
        case .needsDownload:
            "arrow.down.circle.fill"
        case .downloading:
            "ellipsis.circle.fill"
        case .unsupported:
            "minus.circle.fill"
        }
    }

    var isSatisfied: Bool {
        switch self {
        case .granted, .ready:
            true
        case .denied, .notDetermined, .needsDownload, .downloading, .unsupported:
            false
        }
    }
}

struct GuidedSetupItem: Identifiable, Equatable {
    let kind: PreflightCheckKind
    let state: PreflightCheckState
    let summary: String
    let guidance: String?
    let action: GuidedSetupAction?

    var id: PreflightCheckKind { kind }
}

struct SpeechLocaleOption: Identifiable, Equatable {
    let locale: Locale
    let displayName: String
    let identifierLabel: String
    let searchIndex: String

    var id: String { locale.identifier }
}
