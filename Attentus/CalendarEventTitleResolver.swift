
import EventKit
import Foundation
import OSLog

@MainActor
final class CalendarEventTitleResolver {
    private let eventStore = EKEventStore()
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Attentus", category: "CalendarNaming")

    private var isRequestingAccess = false

    func bestEffortTitle(for startedAt: Date, fallback fallbackTitle: String) async -> String {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized:
            return resolvedActiveEventTitle(at: startedAt) ?? fallbackTitle
        case .notDetermined:
            requestAccessIfNeeded()
            return fallbackTitle
        case .denied, .restricted, .writeOnly:
            return fallbackTitle
        @unknown default:
            return fallbackTitle
        }
    }

    private func requestAccessIfNeeded() {
        guard !isRequestingAccess else { return }
        isRequestingAccess = true

        Task { @MainActor in
            defer {
                isRequestingAccess = false
            }

            do {
                let granted = try await requestCalendarAccess()
                logger.info("Calendar access request completed. Granted: \(granted, privacy: .public)")
            } catch {
                logger.error("Calendar access request failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func requestCalendarAccess() async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            eventStore.requestFullAccessToEvents { granted, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    private func resolvedActiveEventTitle(at referenceDate: Date) -> String? {
        let predicate = eventStore.predicateForEvents(
            withStart: referenceDate.addingTimeInterval(-86_400),
            end: referenceDate.addingTimeInterval(86_400),
            calendars: nil
        )

        return eventStore.events(matching: predicate)
            .filter { isActive($0, at: referenceDate) }
            .sorted(by: compareCurrentEvents)
            .lazy
            .compactMap { self.sanitizedTitle(from: $0.title) }
            .first
    }

    private func isActive(_ event: EKEvent, at referenceDate: Date) -> Bool {
        guard let startDate = event.startDate else { return false }
        let endDate = event.endDate ?? startDate
        return startDate <= referenceDate && endDate > referenceDate
    }

    private func compareCurrentEvents(_ lhs: EKEvent, _ rhs: EKEvent) -> Bool {
        let lhsStart = lhs.startDate ?? .distantPast
        let rhsStart = rhs.startDate ?? .distantPast

        if lhsStart != rhsStart {
            return lhsStart > rhsStart
        }

        let lhsDuration = (lhs.endDate ?? lhsStart).timeIntervalSince(lhsStart)
        let rhsDuration = (rhs.endDate ?? rhsStart).timeIntervalSince(rhsStart)
        return lhsDuration < rhsDuration
    }

    private func sanitizedTitle(from rawTitle: String?) -> String? {
        guard let resolvedTitle = rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }

        return resolvedTitle.isEmpty ? nil : resolvedTitle
    }
}
