
import SwiftUI

private enum PermissionsPanelLayout {
    static let contentWidth = CGFloat(544)
    static let horizontalInset = CGFloat(8)
    static let verticalInset = CGFloat(12)
}

struct PermissionsPanelView: View {
    @ObservedObject var preflight: AppPreflightViewModel
    let onAllRequirementsSatisfied: () -> Void

    var body: some View {
        PermissionsPanelGlassBackground {
            PermissionsPanelContent(preflight: preflight)
        }
        .frame(width: PermissionsPanelLayout.contentWidth, alignment: .topLeading)
        .onChange(of: hasCompletedAllRequirements) { _, hasCompletedAllRequirements in
            guard hasCompletedAllRequirements else { return }
            onAllRequirementsSatisfied()
        }
    }

    private var hasCompletedAllRequirements: Bool {
        preflight.guidedSetupItems.isEmpty
    }
}

private struct PermissionsPanelGlassBackground<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, PermissionsPanelLayout.horizontalInset)
            .padding(.vertical, PermissionsPanelLayout.verticalInset)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .background(.regularMaterial)
            .background(Color.clear)
    }
}

private struct PermissionsPanelContent: View {
    @ObservedObject var preflight: AppPreflightViewModel

    @ViewBuilder
    var body: some View {
        switch preflight.screen {
        case .checking:
            PreflightCheckingView(viewModel: preflight)
        case .setup, .dashboard:
            PreflightSetupView(viewModel: preflight)
        }
    }
}
