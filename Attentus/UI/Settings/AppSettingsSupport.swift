
import Foundation
import Translation

enum AppSettingsKeys {
    static let speechLocaleIdentifier = "preflight.speechLocale.identifier"
    static let liveTranscriptTranslationEnabled = "settings.liveTranscriptTranslation.enabled"
    static let liveTranscriptTranslationTargetLanguageCode = "settings.liveTranscriptTranslation.targetLanguageCode"
    static let liveTranscriptAutoScrollEnabled = "settings.liveTranscript.autoscroll.enabled"
    static let liveTranscriptSilencePromptEnabled = "settings.liveTranscriptSilencePrompt.enabled"
    static let liveTranscriptSilencePromptDelayMinutes = "settings.liveTranscriptSilencePrompt.delayMinutes"
    static let historyTranscriptContextCharacterCount = "settings.historyTranscriptContext.characterCount"
}

enum AppSettingsDefaults {
    static let liveTranscriptTranslationEnabled = false
    static let liveTranscriptTranslationTargetLanguageCode = "ru"
    static let liveTranscriptAutoScrollEnabled = true
    static let liveTranscriptSilencePromptEnabled = true
    static let liveTranscriptSilencePromptDelayMinutes = 5
    static let historyTranscriptContextCharacterCount = 220
}

enum AppSettingsRanges {
    static let liveTranscriptSilencePromptDelayMinutes = 1...30
    static let historyTranscriptContextCharacterCount = 100...2000
}

struct TranslationLanguageOption: Identifiable, Hashable {
    let languageCode: String
    let displayName: String

    var id: String { languageCode }

    var localeLanguage: Locale.Language {
        Locale.Language(languageCode: Locale.LanguageCode(languageCode))
    }

    var identifierLabel: String {
        languageCode.uppercased()
    }

    var searchIndex: String {
        "\(displayName) \(languageCode)".lowercased()
    }
}

enum AppSettingsTranslationSupport {
    static func language(from languageCode: String) -> Locale.Language {
        Locale.Language(languageCode: Locale.LanguageCode(languageCode))
    }

    static func speechSourceLanguage(from localeIdentifier: String) -> Locale.Language? {
        let locale = Locale(identifier: localeIdentifier)
        return locale.language.languageCode.map { Locale.Language(languageCode: $0) }
    }

    static func displayName(for languageCode: String) -> String {
        Locale.current.localizedString(forLanguageCode: languageCode) ?? languageCode.uppercased()
    }

    static func loadSupportedTranslationLanguages() async -> [TranslationLanguageOption] {
        let availability = LanguageAvailability()
        let supportedLanguages = await availability.supportedLanguages
        var seenCodes = Set<String>()

        return supportedLanguages.compactMap { language in
            guard let languageCode = language.languageCode?.identifier, !languageCode.isEmpty else {
                return nil
            }

            guard seenCodes.insert(languageCode).inserted else {
                return nil
            }

            return TranslationLanguageOption(
                languageCode: languageCode,
                displayName: displayName(for: languageCode)
            )
        }
        .sorted { lhs, rhs in
            lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }
}
