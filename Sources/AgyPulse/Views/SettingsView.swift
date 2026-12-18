import AgyPulseCore
import SwiftUI

/// 原生 macOS 设置主视图：左侧 Liquid Glass 系统风格导航栏 + 右侧分组表单内容区
struct SettingsView: View {
    let viewModel: OverlayViewModel
    let launchAtLoginManager: LaunchAtLoginManager
    var updateManager: AppUpdateManager = .shared
    var analyticsReporter: InstallAnalyticsReporter = .shared
    var starPromptManager: StarPromptManager = .shared
    @Bindable var navigationController: SettingsNavigationController

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 185, ideal: 196, max: 215)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(navigationController.selectedSection.displayTitle)
        }
        .onChange(of: navigationController.selectedSection) { _, nextSection in
            navigationController.persist(nextSection)
        }
        .frame(
            minWidth: SettingsWindowSize.minSize.width,
            maxWidth: .infinity,
            minHeight: SettingsWindowSize.minSize.height,
            maxHeight: .infinity
        )
        .id(viewModel.languageRevision)
    }
}

private extension SettingsView {
    var sidebarContent: some View {
        List(SettingsNavigationSection.allCases, selection: $navigationController.selectedSection) { section in
            Label {
                HStack(spacing: 6) {
                    Text(section.displayTitle)
                    if section == .general && updateManager.status.hasPendingUpdate {
                        Spacer(minLength: 4)
                        Circle()
                            .fill(SemanticTokens.accent)
                            .frame(width: 6, height: 6)
                    }
                }
            } icon: {
                sidebarSquircleIcon(for: section)
            }
            .tag(section)
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            sidebarVersionFooter
        }
    }

    var sidebarVersionFooter: some View {
        HStack(spacing: 4) {
            Button {
                navigationController.select(.general)
            } label: {
                HStack(spacing: 5) {
                    Text(AgyPulseCoreInfo.currentVersion.fullDisplayText)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    if updateManager.status.hasPendingUpdate {
                        Circle()
                            .fill(SemanticTokens.accent)
                            .frame(width: 6, height: 6)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(
                updateManager.status.bannerTitle
                    ?? L10n.tr(
                        "反反重力条当前版本 \(AgyPulseCoreInfo.currentVersion.fullDisplayText)",
                        en: "AgyPulse Version \(AgyPulseCoreInfo.currentVersion.fullDisplayText)"
                    )
            )

            Spacer(minLength: 4)

            Button {
                starPromptManager.openGitHubForStar()
            } label: {
                Image(systemName: starPromptManager.state.disposition == .starred ? "star.fill" : "star")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(
                        starPromptManager.state.disposition == .starred
                            ? AnyShapeStyle(SemanticTokens.warning)
                            : AnyShapeStyle(.tertiary)
                    )
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("在 GitHub 上点亮 Star", en: "Star AgyPulse on GitHub"))
            .help(L10n.tr("在 GitHub 上支持反反重力条", en: "Star AgyPulse on GitHub"))
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    var detailContent: some View {
        switch navigationController.selectedSection {
        case .general:
            SettingsGeneralPaneView(
                viewModel: viewModel,
                launchAtLoginManager: launchAtLoginManager,
                updateManager: updateManager,
                analyticsReporter: analyticsReporter,
                starPromptManager: starPromptManager
            )
        case .droplet:
            SettingsDropletPaneView(viewModel: viewModel)
        case .panel:
            SettingsPanelPaneView(viewModel: viewModel)
        case .statusBar:
            SettingsStatusBarPaneView(
                viewModel: viewModel,
                selectedScope: $navigationController.selectedHostScope
            )
        case .cornerPet:
            SettingsCornerPetPaneView(selectedScope: $navigationController.selectedHostScope)
        case .permissions:
            SettingsPermissionsPaneView(
                viewModel: viewModel,
                launchAtLoginManager: launchAtLoginManager
            )
        }
    }

    func sidebarSquircleIcon(for section: SettingsNavigationSection) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5.5, style: .continuous)

        return ZStack {
            shape.fill(iconBackgroundColor(for: section))
            Image(systemName: section.symbolName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 21, height: 21)
    }

    func iconBackgroundColor(for section: SettingsNavigationSection) -> Color {
        switch section {
        case .general:
            return Color(red: 0.50, green: 0.52, blue: 0.56)
        case .droplet:
            return SemanticTokens.accentSpec.light.color
        case .panel:
            return .indigo
        case .statusBar:
            return Color(red: 0.08, green: 0.62, blue: 0.68)
        case .cornerPet:
            return Color(red: 0.92, green: 0.50, blue: 0.16)
        case .permissions:
            return SemanticTokens.successSpec.light.color
        }
    }
}
