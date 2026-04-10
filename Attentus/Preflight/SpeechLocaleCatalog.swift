
import Foundation

struct SpeechLocaleCatalog {
    func localeDisplayName(for locale: Locale) -> String {
        locale.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    func bestMatchingLocale(for preferredLocale: Locale, in supportedLocales: [Locale]) -> Locale? {
        if let exactMatch = supportedLocales.first(where: { $0.identifier == preferredLocale.identifier }) {
            return exactMatch
        }

        let preferredLanguage = languageCode(for: preferredLocale)
        return supportedLocales.first(where: { languageCode(for: $0) == preferredLanguage })
    }

    func makeOptions(from supportedLocales: [Locale]) -> [SpeechLocaleOption] {
        supportedLocales
            .sorted {
                localeDisplayName(for: $0).localizedStandardCompare(localeDisplayName(for: $1)) == .orderedAscending
            }
            .map { locale in
                let displayName = localeDisplayName(for: locale)
                let identifierLabel = locale.identifier.replacingOccurrences(of: "_", with: "-")
                return SpeechLocaleOption(
                    locale: locale,
                    displayName: displayName,
                    identifierLabel: identifierLabel,
                    searchIndex: "\(displayName) \(identifierLabel)".lowercased()
                )
            }
    }

    private func languageCode(for locale: Locale) -> String {
        if let languageCode = locale.language.languageCode?.identifier {
            return languageCode
        }

        return locale.identifier
            .split(separator: "_")
            .first
            .map(String.init) ?? locale.identifier
    }
}
