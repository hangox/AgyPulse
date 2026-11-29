import AgyPulseCore
import SwiftUI

/// macOS 原生引导向导根容器（域 B：随系统深浅外观，统一 560×604 骨架与底栏页指示点）
struct OnboardingWizardView: View {
    let viewModel: OverlayViewModel
    let launchAtLoginManager: LaunchAtLoginManager
    @Bindable var flowState: OnboardingFlowState
    let onSkip: () -> Void
    let onFinish: () -> Void

    @State private var permissionManager = AccessibilityPermissionManager.shared
    @State private var activeSkipWarning: OnboardingSkipWarningPlan?
    @State private var hasAcknowledgedMissingAccessibility = false

    var body: some View {
        VStack(spacing: 0) {
            // 为系统透明标题栏交通灯预留原生顶部呼吸区，不堆叠网页药丸步骤条
            Spacer()
                .frame(height: 32)

            stepContentView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(flowState.currentStep)
                .transition(.opacity)

            Divider()

            footerBar
        }
        .frame(
            width: OnboardingWindowController.windowSize.width,
            height: OnboardingWindowController.windowSize.height
        )
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(.easeInOut(duration: 0.18), value: flowState.currentStep)
        .sheet(item: $activeSkipWarning) { plan in
            OnboardingSkipConsequenceSheet(
                plan: plan,
                onPrimaryAction: { handleSheetPrimaryAction(for: plan) },
                onSecondaryAction: { handleSheetSecondaryAction(for: plan) }
            )
        }
        .id(viewModel.languageRevision)
    }
}

private extension OnboardingWizardView {
    @ViewBuilder
    var stepContentView: some View {
        switch flowState.currentStep {
        case .welcome:
            OnboardingWelcomeStepView(viewModel: viewModel)
        case .permissions:
            OnboardingPermissionsStepView(isResumedFromRelaunch: flowState.isResumedFromRelaunch)
        case .customize:
            OnboardingCustomizeStepView(viewModel: viewModel)
        case .ready:
            OnboardingReadyStepView(
                viewModel: viewModel,
                launchAtLoginManager: launchAtLoginManager
            )
        }
    }

    var footerBar: some View {
        HStack {
            leftFooterSlot
                .frame(width: 124, alignment: .leading)

            Spacer()

            pageIndicatorDots

            Spacer()

            rightFooterSlot
                .frame(width: 124, alignment: .trailing)
        }
        .padding(.horizontal, 24)
        .frame(height: 54)
    }

    @ViewBuilder
    var leftFooterSlot: some View {
        if flowState.currentStep == .welcome {
            Button(L10n.tr("跳过引导", en: "Skip Setup"), action: handleSkipRequested)
                .buttonStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        } else {
            Button(L10n.tr("返回", en: "Back")) {
                flowState.goPrevious()
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
        }
    }

    var pageIndicatorDots: some View {
        HStack(spacing: 7) {
            ForEach(OnboardingStep.allCases) { step in
                let isCurrent = step == flowState.currentStep
                Circle()
                    .fill(isCurrent ? Color.accentColor : Color.primary.opacity(0.18))
                    .frame(width: 6, height: 6)
                    .accessibilityLabel(
                        L10n.tr(
                            "第 \(step.rawValue + 1) 步：\(step.displayTitle)",
                            en: "Step \(step.rawValue + 1): \(step.displayTitle)"
                        )
                    )
            }
        }
    }

    var rightFooterSlot: some View {
        Button(flowState.currentStep.primaryButtonTitle) {
            handlePrimaryActionRequested()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.regular)
        .keyboardShortcut(.defaultAction)
    }

    func handleSkipRequested() {
        permissionManager.refreshAllStatuses()
        let plan = OnboardingSkipWarningEvaluator.evaluate(
            trigger: .skipWizard,
            isAccessibilityTrusted: permissionManager.isAccessibilityTrusted,
            isScreenCaptureTrusted: permissionManager.isScreenCaptureTrusted,
            hasAcknowledgedMissingAccessibility: hasAcknowledgedMissingAccessibility
        )
        if plan.shouldPresent {
            activeSkipWarning = plan
        } else {
            onSkip()
        }
    }

    func handlePrimaryActionRequested() {
        switch flowState.currentStep {
        case .ready:
            onFinish()
        case .permissions:
            permissionManager.refreshAllStatuses()
            let plan = OnboardingSkipWarningEvaluator.evaluate(
                trigger: .continueWithoutPermission,
                isAccessibilityTrusted: permissionManager.isAccessibilityTrusted,
                isScreenCaptureTrusted: permissionManager.isScreenCaptureTrusted,
                hasAcknowledgedMissingAccessibility: hasAcknowledgedMissingAccessibility
            )
            if plan.shouldPresent {
                activeSkipWarning = plan
            } else {
                flowState.goNext()
            }
        case .welcome, .customize:
            flowState.goNext()
        }
    }

    func handleSheetPrimaryAction(for plan: OnboardingSkipWarningPlan) {
        activeSkipWarning = nil
        switch plan.trigger {
        case .skipWizard:
            flowState.move(to: .permissions)
        case .continueWithoutPermission:
            AppCoordinator.shared.openPermissionGuide(for: .accessibility)
        }
    }

    func handleSheetSecondaryAction(for plan: OnboardingSkipWarningPlan) {
        activeSkipWarning = nil
        switch plan.trigger {
        case .skipWizard:
            onSkip()
        case .continueWithoutPermission:
            hasAcknowledgedMissingAccessibility = true
            flowState.goNext()
        }
    }
}

/// 引导内复用的原生分组容器（对齐 macOS Form(.grouped) 圆角与细边框，避免过度留白裁切）
struct OnboardingGroupedSection<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder let content: () -> Content

    var body: some View {
        let isDark = colorScheme == .dark
        let fillColor = Color(nsColor: .controlBackgroundColor)
        let strokeColor = isDark
            ? Color.white.opacity(0.10)
            : Color.black.opacity(0.07)

        VStack(spacing: 0) {
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(fillColor)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(strokeColor, lineWidth: 0.75)
        )
    }
}
