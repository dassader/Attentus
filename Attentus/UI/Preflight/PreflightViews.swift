
import AppKit
import SwiftUI

struct PreflightCheckingView: View {
    @ObservedObject var viewModel: AppPreflightViewModel

    var body: some View {
        PreflightCheckingStatusRow(
            message: "Checking microphone, system audio, speech, calendar, and \(viewModel.speechLocaleDisplayName) assets."
        )
        .frame(maxWidth: 760, alignment: .leading)
    }
}

private struct PreflightCheckingStatusRow: View {
    let message: String

    var body: some View {
        PreflightGlassCard {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)

                Text(message)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

struct PreflightSetupView: View {
    @ObservedObject var viewModel: AppPreflightViewModel

    var body: some View {
        Group {
            if shouldScroll {
                ScrollView {
                    PreflightSetupList(
                        items: viewModel.guidedSetupItems,
                        isRequestInFlight: { viewModel.isRequestInFlight(for: $0) },
                        speechAssetProgress: viewModel.speechAssetProgress,
                        requestAction: { kind in
                            Task {
                                await viewModel.requestAction(for: kind)
                            }
                        },
                        openSystemSettings: { kind in
                            viewModel.openSystemSettings(for: kind)
                        }
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentMargins(.horizontal, 0, for: .scrollContent)
                .contentMargins(.vertical, 2, for: .scrollContent)
            } else {
                PreflightSetupList(
                    items: viewModel.guidedSetupItems,
                    isRequestInFlight: { viewModel.isRequestInFlight(for: $0) },
                    speechAssetProgress: viewModel.speechAssetProgress,
                    requestAction: { kind in
                        Task {
                            await viewModel.requestAction(for: kind)
                        }
                    },
                    openSystemSettings: { kind in
                        viewModel.openSystemSettings(for: kind)
                    }
                )
            }
        }
    }

    private var shouldScroll: Bool {
        viewModel.guidedSetupItems.count > 4
    }
}

private struct PreflightSetupList: View {
    let items: [GuidedSetupItem]
    let isRequestInFlight: (PreflightCheckKind) -> Bool
    let speechAssetProgress: Double?
    let requestAction: (PreflightCheckKind) -> Void
    let openSystemSettings: (PreflightCheckKind) -> Void

    var body: some View {
        LazyVStack(spacing: 8) {
            ForEach(items) { item in
                PreflightSetupCard(
                    item: item,
                    isRequestInFlight: isRequestInFlight(item.kind),
                    speechAssetProgress: speechAssetProgress,
                    requestAction: {
                        requestAction(item.kind)
                    },
                    openSystemSettings: {
                        openSystemSettings(item.kind)
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PreflightSetupCard: View {
    let item: GuidedSetupItem
    let isRequestInFlight: Bool
    let speechAssetProgress: Double?
    let requestAction: () -> Void
    let openSystemSettings: () -> Void

    var body: some View {
        let tintColor = Color(nsColor: item.state.tintColor)

        PreflightGlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    PreflightSetupCardIcon(
                        systemImage: item.kind.systemImage,
                        tintColor: tintColor
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(item.kind.title)
                                .font(.headline)

                            Spacer(minLength: 8)

                            PreflightActionButton(
                                action: item.action,
                                isRequestInFlight: isRequestInFlight,
                                requestAction: requestAction,
                                openSystemSettings: openSystemSettings
                            )
                        }

                        PreflightSetupCardCopy(item: item)
                    }
                }

                if showsStatusFooter {
                    HStack {
                        Spacer(minLength: 8)
                        PreflightSetupRequestStatus(
                            item: item,
                            tintColor: tintColor,
                            isRequestInFlight: isRequestInFlight,
                            speechAssetProgress: speechAssetProgress
                        )
                    }
                }
            }
        }
    }

    private var showsStatusFooter: Bool {
        item.kind == .speechAssets && item.state == .downloading
    }
}

private struct PreflightSetupCardIcon: View {
    let systemImage: String
    let tintColor: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 15, style: .continuous)
            .fill(tintColor.opacity(0.14))
            .frame(width: 44, height: 44)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tintColor)
            }
    }
}

private struct PreflightSetupCardCopy: View {
    let item: GuidedSetupItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.summary)
                .font(.body)
                .foregroundStyle(.primary.opacity(0.88))
                .lineLimit(1)
        }
    }
}

private struct PreflightGlassCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08))
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct PreflightActionButton: View {
    let action: GuidedSetupAction?
    let isRequestInFlight: Bool
    let requestAction: () -> Void
    let openSystemSettings: () -> Void

    @ViewBuilder
    var body: some View {
        switch action {
        case .requestAccess:
            HStack(spacing: 8) {
                if isRequestInFlight {
                    ProgressView()
                        .controlSize(.small)
                }

                Button("Request access", action: requestAction)
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .disabled(isRequestInFlight)
            }
        case .prepareAssets:
            Button("Prepare Assets", action: requestAction)
                .buttonStyle(.borderedProminent)
                .disabled(isRequestInFlight)
        case .openSystemSettings:
            Button("Open Settings", action: openSystemSettings)
                .buttonStyle(.bordered)
        case .none:
            EmptyView()
        }
    }
}

private struct PreflightSetupRequestStatus: View {
    let item: GuidedSetupItem
    let tintColor: Color
    let isRequestInFlight: Bool
    let speechAssetProgress: Double?

    @ViewBuilder
    var body: some View {
        if item.kind == .speechAssets, case .downloading = item.state {
            PreflightSpeechAssetDownloadView(
                tintColor: tintColor,
                progress: speechAssetProgress
            )
        }
    }
}

private struct PreflightSpeechAssetDownloadView: View {
    let tintColor: Color
    let progress: Double?

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let progress {
                ProgressView(value: progress)
                    .controlSize(.small)
                    .frame(width: 120)
                    .tint(tintColor)

                Text("\(Int((progress * 100).rounded()))% downloaded")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }
}
