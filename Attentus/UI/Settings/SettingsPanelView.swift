
import SwiftUI

private enum SettingsPanelSurfaceLayout {
    static let contentWidth = CGFloat(620)
    static let horizontalInset = CGFloat(8)
    static let verticalInset = CGFloat(12)
}

struct SettingsPanelView: View {
    @ObservedObject var preflight: AppPreflightViewModel

    var body: some View {
        SettingsPanelGlassBackground {
            AppSettingsView(viewModel: preflight)
        }
        .frame(width: SettingsPanelSurfaceLayout.contentWidth, alignment: .topLeading)
    }
}

private struct SettingsPanelGlassBackground<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, SettingsPanelSurfaceLayout.horizontalInset)
            .padding(.vertical, SettingsPanelSurfaceLayout.verticalInset)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .background(.regularMaterial)
            .background(Color.clear)
    }
}
