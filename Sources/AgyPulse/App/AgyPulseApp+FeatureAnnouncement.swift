import AgyPulseCore
import AppKit

/// AppCoordinator 的老用户新功能提示启动协调扩展（保持 AgyPulseApp.swift 精简）
extension AppCoordinator {
    func presentFeatureAnnouncementIfNeeded(
        onboardingDecision: OnboardingLaunchDecision,
        arguments: [String]
    ) {
        let decision = FeatureAnnouncementPolicyEvaluator.evaluateLaunch(
            onboardingDecision: onboardingDecision,
            savedState: featureAnnouncementStore.load(),
            arguments: arguments
        )
        guard case .show = decision else {
            return
        }
        viewModel.setClaudeWeeklyCyclePromptPending(true)
        DispatchQueue.main.async { [weak self] in
            self?.featureAnnouncementWindowController.showWindow()
        }
    }

    func makeFeatureAnnouncementWindowController() -> FeatureAnnouncementWindowController {
        let controller = FeatureAnnouncementWindowController(viewModel: viewModel)
        controller.onDidDismiss = { [weak self] in
            guard let self else { return }
            self.featureAnnouncementStore.markAllCurrentFeaturesSeen()
            self.viewModel.setClaudeWeeklyCyclePromptPending(false)
        }
        controller.onOpenSettings = { [weak self] in
            self?.openSettings(section: .general)
        }
        controller.onDidCloseWindow = { [weak self] in
            self?.updateActivationPolicyIfNeeded()
        }
        return controller
    }
}
