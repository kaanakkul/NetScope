#if canImport(UIKit)
import UIKit
import SwiftUI
import Combine
import ObjectiveC

// MARK: - Notifications

private extension Notification.Name {
    static let netScopeDeviceDidShake = Notification.Name("com.netscope.deviceDidShake")
}

// MARK: - Shake Gesture Swizzle

private final class ShakeGestureRegistry: @unchecked Sendable {
    static let shared = ShakeGestureRegistry()

    private let lock = NSLock()
    private var hasSwizzled = false
    private var enabled = false

    private init() {}

    func setEnabled(_ value: Bool) {
        lock.lock()
        enabled = value
        if value && !hasSwizzled {
            swizzleMotionEnded()
            hasSwizzled = true
        }
        lock.unlock()
    }

    var isEnabled: Bool {
        lock.lock()
        let value = enabled
        lock.unlock()
        return value
    }

    private func swizzleMotionEnded() {
        let originalSelector = #selector(UIWindow.motionEnded(_:with:))
        let swizzledSelector = #selector(UIWindow.netScope_motionEnded(_:with:))
        guard
            let originalMethod = class_getInstanceMethod(UIWindow.self, originalSelector),
            let swizzledMethod = class_getInstanceMethod(UIWindow.self, swizzledSelector)
        else {
            return
        }
        method_exchangeImplementations(originalMethod, swizzledMethod)
    }
}

private extension UIWindow {
    @objc func netScope_motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        netScope_motionEnded(motion, with: event)
        if motion == .motionShake && ShakeGestureRegistry.shared.isEnabled {
            NotificationCenter.default.post(name: .netScopeDeviceDidShake, object: nil)
        }
    }
}

// MARK: - Floating Window

private final class FloatingButtonWindow: UIWindow {
    var passthroughView: UIView?
    var passthroughButton: UIButton?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, let target = passthroughView, !target.isHidden else {
            return nil
        }
        let targetPoint = convert(point, to: target)
        if target.bounds.insetBy(dx: -4, dy: -4).contains(targetPoint) {
            return target.hitTest(targetPoint, with: event) ?? passthroughButton ?? target
        }
        guard let hit = super.hitTest(point, with: event), hit !== rootViewController?.view, hit !== self else {
            return nil
        }
        return hit
    }
}

private final class InspectorHostingController: UIHostingController<InspectorView> {
    var onDidDismiss: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            onDidDismiss?()
            onDidDismiss = nil
        }
    }
}

private final class FloatingButtonViewController: UIViewController {
    private static let orbSize: CGFloat = 40
    private static let edgePadding: CGFloat = 28
    private static let spinnerAnimationKey = "netscope.spinner.rotation"

    private let containerView = UIView()
    private let glassView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
    private let orbButton = UIButton(type: .system)
    private let rulesRingLayer = CAShapeLayer()
    private let spinnerLayer = CAShapeLayer()
    private let badgeLabel = UILabel()

    private let store: NetworkTransactionStore
    private let ruleStore: RuleStore
    private let onTap: () -> Void
    private let menuProvider: () -> [UIMenuElement]

    private var cancellables = Set<AnyCancellable>()
    private var panStartCenter: CGPoint = .zero
    private var lastEventID: UUID?
    private var isDragging = false

    init(
        store: NetworkTransactionStore,
        ruleStore: RuleStore,
        onTap: @escaping () -> Void,
        menuProvider: @escaping () -> [UIMenuElement]
    ) {
        self.store = store
        self.ruleStore = ruleStore
        self.onTap = onTap
        self.menuProvider = menuProvider
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        nil
    }

    var floatingView: UIView { containerView }
    var floatingButton: UIButton { orbButton }

    func setSuppressed(_ suppressed: Bool, animated: Bool) {
        let changes = {
            self.view.alpha = suppressed ? 0 : 1
        }
        guard animated else {
            changes()
            return
        }
        UIView.animate(
            withDuration: suppressed ? 0.15 : 0.25,
            delay: 0,
            options: [.beginFromCurrentState, .curveEaseInOut],
            animations: changes
        )
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        setupOrb()
        setupRulesRing()
        setupSpinner()
        setupBadge()
        positionInitially()
        observeStores()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        clampToBounds()
    }

    private func setupOrb() {
        containerView.frame = CGRect(x: 0, y: 0, width: Self.orbSize, height: Self.orbSize)
        containerView.backgroundColor = .clear
        containerView.alpha = 0.9
        containerView.layer.shadowColor = UIColor.black.cgColor
        containerView.layer.shadowOpacity = 0.3
        containerView.layer.shadowRadius = 10
        containerView.layer.shadowOffset = CGSize(width: 0, height: 4)

        glassView.frame = containerView.bounds
        glassView.layer.cornerRadius = Self.orbSize / 2
        glassView.layer.masksToBounds = true
        glassView.layer.borderWidth = 0.5
        glassView.layer.borderColor = UIColor.white.withAlphaComponent(0.25).cgColor
        glassView.isUserInteractionEnabled = false
        containerView.addSubview(glassView)

        let imageConfig = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        orbButton.setImage(
            UIImage(systemName: "antenna.radiowaves.left.and.right", withConfiguration: imageConfig),
            for: .normal
        )
        orbButton.tintColor = .white
        orbButton.backgroundColor = .clear
        orbButton.layer.cornerRadius = Self.orbSize / 2
        orbButton.frame = containerView.bounds

        orbButton.addTarget(self, action: #selector(handleTouchDown), for: .touchDown)
        orbButton.addTarget(self, action: #selector(handleTouchUp), for: [.touchCancel, .touchDragExit])
        orbButton.addTarget(self, action: #selector(handleTap), for: .touchUpInside)

        let panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        orbButton.addGestureRecognizer(panGesture)

        orbButton.showsMenuAsPrimaryAction = false
        orbButton.menu = UIMenu(title: "NetScope", children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.menuProvider() ?? [])
            }
        ])

        orbButton.isAccessibilityElement = true
        orbButton.accessibilityLabel = "NetScope"
        orbButton.accessibilityHint = "Opens the network inspector. Long press for quick actions."

        containerView.addSubview(orbButton)
        view.addSubview(containerView)
    }

    private func setupRulesRing() {
        let ringBounds = containerView.bounds.insetBy(dx: -1, dy: -1)
        rulesRingLayer.path = UIBezierPath(ovalIn: ringBounds).cgPath
        rulesRingLayer.frame = containerView.bounds
        rulesRingLayer.fillColor = UIColor.clear.cgColor
        rulesRingLayer.strokeColor = UIColor.systemPurple.cgColor
        rulesRingLayer.lineWidth = 2
        rulesRingLayer.opacity = 0
        containerView.layer.addSublayer(rulesRingLayer)
    }

    private func setupSpinner() {
        let insetBounds = containerView.bounds.insetBy(dx: -3, dy: -3)
        let path = UIBezierPath(ovalIn: insetBounds)
        spinnerLayer.path = path.cgPath
        spinnerLayer.frame = containerView.bounds
        spinnerLayer.fillColor = UIColor.clear.cgColor
        spinnerLayer.strokeColor = UIColor.systemCyan.cgColor
        spinnerLayer.lineWidth = 2
        spinnerLayer.lineCap = .round
        spinnerLayer.strokeStart = 0
        spinnerLayer.strokeEnd = 0.35
        spinnerLayer.opacity = 0
        containerView.layer.addSublayer(spinnerLayer)
    }

    private func setupBadge() {
        badgeLabel.font = .systemFont(ofSize: 9, weight: .bold)
        badgeLabel.textColor = .white
        badgeLabel.textAlignment = .center
        badgeLabel.backgroundColor = .systemIndigo
        badgeLabel.layer.cornerRadius = 8
        badgeLabel.layer.masksToBounds = true
        badgeLabel.layer.borderWidth = 1
        badgeLabel.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        badgeLabel.isHidden = true
        badgeLabel.isUserInteractionEnabled = false
        badgeLabel.isAccessibilityElement = false
        containerView.addSubview(badgeLabel)
    }

    private func observeStores() {
        Publishers.CombineLatest(store.$totalRequestCount, store.$errorRequestCount)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] total, errors in
                self?.updateBadge(totalCount: total, errorCount: errors)
            }
            .store(in: &cancellables)

        store.$activeRequestCount
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] activeCount in
                self?.updateSpinner(isActive: activeCount > 0)
            }
            .store(in: &cancellables)

        store.$lastEvent
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.handleActivityEvent(event)
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(ruleStore.$rules, ruleStore.$throttleProfile)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] rules, throttle in
                self?.updateRulesRing(rules: rules, throttle: throttle)
            }
            .store(in: &cancellables)
    }

    private func updateRulesRing(rules: [NetworkRule], throttle: NetworkThrottleProfile) {
        let hasEnabledRules = rules.contains { $0.isEnabled }
        if throttle == .offline || throttle == .timeout {
            rulesRingLayer.strokeColor = UIColor.systemRed.cgColor
            rulesRingLayer.opacity = 1
        } else if throttle.isActive {
            rulesRingLayer.strokeColor = UIColor.systemOrange.cgColor
            rulesRingLayer.opacity = 1
        } else if hasEnabledRules {
            rulesRingLayer.strokeColor = UIColor.systemPurple.cgColor
            rulesRingLayer.opacity = 1
        } else {
            rulesRingLayer.opacity = 0
        }
    }

    private func updateBadge(totalCount: Int, errorCount: Int) {
        orbButton.accessibilityValue = errorCount > 0
            ? "\(totalCount) requests, \(errorCount) errors"
            : "\(totalCount) requests"
        if totalCount <= 0 {
            badgeLabel.isHidden = true
            return
        }
        badgeLabel.isHidden = false
        badgeLabel.text = totalCount > 99 ? "99+" : "\(totalCount)"
        badgeLabel.backgroundColor = errorCount > 0 ? .systemRed : .systemIndigo
        let size = badgeLabel.sizeThatFits(CGSize(width: 60, height: 16))
        let width = max(16, Int(ceil(size.width)) + 8)
        badgeLabel.frame = CGRect(
            x: Self.orbSize - CGFloat(width) + 5,
            y: -4,
            width: CGFloat(width),
            height: 16
        )
    }

    private func updateSpinner(isActive: Bool) {
        if isActive {
            if !UIAccessibility.isReduceMotionEnabled, spinnerLayer.animation(forKey: Self.spinnerAnimationKey) == nil {
                let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
                rotation.fromValue = 0
                rotation.toValue = Double.pi * 2
                rotation.duration = 1
                rotation.repeatCount = .infinity
                rotation.isRemovedOnCompletion = false
                spinnerLayer.add(rotation, forKey: Self.spinnerAnimationKey)
            }
            spinnerLayer.opacity = 1
            UIView.animate(withDuration: 0.2) {
                self.containerView.alpha = 1
            }
        } else {
            spinnerLayer.opacity = 0
            spinnerLayer.removeAnimation(forKey: Self.spinnerAnimationKey)
            if !isDragging {
                UIView.animate(withDuration: 0.35) {
                    self.containerView.alpha = 0.9
                }
            }
        }
    }

    private func handleActivityEvent(_ event: ActivityEvent) {
        guard event.id != lastEventID else {
            return
        }
        lastEventID = event.id

        if UIAccessibility.isReduceMotionEnabled {
            switch event.kind {
            case .started:
                break
            case .succeeded:
                flashOrbBorder(color: .systemGreen)
            case .failed, .blocked:
                flashOrbBorder(color: .systemRed)
            case .mocked:
                flashOrbBorder(color: .systemPurple)
            }
            return
        }

        switch event.kind {
        case .started:
            emitPulseRing(color: .systemCyan)
            animateIconPop()
        case .succeeded:
            flashOrbBorder(color: .systemGreen)
        case .failed, .blocked:
            emitPulseRing(color: .systemRed)
            animateMicroShake()
        case .mocked:
            emitPulseRing(color: .systemPurple)
        }
    }

    private func emitPulseRing(color: UIColor) {
        let ring = CAShapeLayer()
        let center = CGPoint(x: Self.orbSize / 2, y: Self.orbSize / 2)
        ring.path = UIBezierPath(ovalIn: containerView.bounds).cgPath
        ring.position = center
        ring.bounds = containerView.bounds
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = color.cgColor
        ring.lineWidth = 2
        ring.opacity = 0

        containerView.layer.insertSublayer(ring, at: 0)

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1
        scale.toValue = 1.65

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.6
        fade.toValue = 0

        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 0.65
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            ring.removeFromSuperlayer()
        }
        ring.add(group, forKey: "netscope.pulse")
        CATransaction.commit()
    }

    private func animateIconPop() {
        UIView.animate(
            withDuration: 0.14,
            animations: {
                self.orbButton.imageView?.transform = CGAffineTransform(scaleX: 1.12, y: 1.12)
            },
            completion: { _ in
                UIView.animate(
                    withDuration: 0.28,
                    delay: 0,
                    usingSpringWithDamping: 0.6,
                    initialSpringVelocity: 0.6,
                    animations: {
                        self.orbButton.imageView?.transform = .identity
                    }
                )
            }
        )
    }

    private func flashOrbBorder(color: UIColor) {
        let originalColor = UIColor.white.withAlphaComponent(0.25).cgColor
        let originalWidth: CGFloat = 0.5
        glassView.layer.borderColor = color.cgColor
        glassView.layer.borderWidth = 2
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.glassView.layer.borderColor = originalColor
            self?.glassView.layer.borderWidth = originalWidth
        }
    }

    private func animateMicroShake() {
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.duration = 0.28
        animation.values = [-3, 3, -3, 3, -2, 2, 0]
        containerView.layer.add(animation, forKey: "netscope.shake")
    }

    private func positionInitially() {
        let safeBounds = view.bounds.inset(by: view.safeAreaInsets)
        let targetX = max(safeBounds.minX + Self.edgePadding, safeBounds.maxX - Self.edgePadding)
        let targetY = max(safeBounds.minY + Self.edgePadding, safeBounds.maxY - 120)
        containerView.center = CGPoint(x: targetX, y: targetY)
    }

    private func clampToBounds() {
        let safeBounds = view.bounds.inset(by: view.safeAreaInsets)
        guard safeBounds.width > 0, safeBounds.height > 0 else {
            return
        }
        let minX = safeBounds.minX + Self.edgePadding
        let maxX = safeBounds.maxX - Self.edgePadding
        let minY = safeBounds.minY + Self.edgePadding
        let maxY = safeBounds.maxY - Self.edgePadding
        containerView.center = CGPoint(
            x: min(max(containerView.center.x, minX), maxX),
            y: min(max(containerView.center.y, minY), maxY)
        )
    }

    @objc private func handleTouchDown() {
        UIView.animate(withDuration: 0.12) {
            self.containerView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
            self.containerView.alpha = 1
        }
    }

    @objc private func handleTouchUp() {
        UIView.animate(withDuration: 0.18) {
            self.containerView.transform = .identity
            if self.store.activeRequestCount == 0 {
                self.containerView.alpha = 0.9
            }
        }
    }

    @objc private func handleTap() {
        handleTouchUp()
        onTap()
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: view)
        switch gesture.state {
        case .began:
            isDragging = true
            panStartCenter = containerView.center
            UIView.animate(withDuration: 0.12) {
                self.containerView.transform = .identity
                self.containerView.alpha = 1
            }
        case .changed:
            containerView.center = CGPoint(
                x: panStartCenter.x + translation.x,
                y: panStartCenter.y + translation.y
            )
            clampToBounds()
        case .ended, .cancelled:
            isDragging = false
            let safeBounds = view.bounds.inset(by: view.safeAreaInsets)
            let snapLeft = containerView.center.x < view.bounds.midX
            let targetX = snapLeft ? safeBounds.minX + Self.edgePadding : safeBounds.maxX - Self.edgePadding
            let targetY = min(
                max(containerView.center.y, safeBounds.minY + Self.edgePadding),
                safeBounds.maxY - Self.edgePadding
            )
            UIView.animate(
                withDuration: 0.35,
                delay: 0,
                usingSpringWithDamping: 0.78,
                initialSpringVelocity: 0.4
            ) {
                self.containerView.center = CGPoint(x: targetX, y: targetY)
                if self.store.activeRequestCount == 0 {
                    self.containerView.alpha = 0.9
                }
            }
        default:
            break
        }
    }
}

// MARK: - Inspector Launcher

@MainActor
final class InspectorLauncher {
    static let shared = InspectorLauncher()

    private weak var presentedController: UIViewController?
    private var floatingWindow: FloatingButtonWindow?
    private var shakeObserver: NSObjectProtocol?
    private var sceneActivationObserver: NSObjectProtocol?
    private var isInspectorPresented = false

    private init() {}

    private func setInspectorPresented(_ presented: Bool) {
        isInspectorPresented = presented
        applyFloatingButtonVisibility(animated: true)
    }

    private func applyFloatingButtonVisibility(animated: Bool) {
        guard let window = floatingWindow else {
            return
        }
        window.isUserInteractionEnabled = !isInspectorPresented
        (window.rootViewController as? FloatingButtonViewController)?.setSuppressed(isInspectorPresented, animated: animated)
    }

    func presentInspector(
        store: NetworkTransactionStore,
        ruleStore: RuleStore = NetScope.shared.ruleStore
    ) {
        if presentedController != nil {
            return
        }
        guard let presenter = topmostViewController() else {
            return
        }

        let savedAppearance = UserDefaults.standard.string(forKey: "com.netscope.appearance")
        let initialStyle: UIUserInterfaceStyle = savedAppearance == "light" ? .light : .dark

        weak var weakHosting: InspectorHostingController?
        let rootView = InspectorView(
            store: store,
            ruleStore: ruleStore,
            onDismiss: { [weak self] in
                self?.dismissInspector()
            },
            onAppearanceChange: { scheme in
                weakHosting?.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            }
        )
        let hostingController = InspectorHostingController(rootView: rootView)
        weakHosting = hostingController
        hostingController.overrideUserInterfaceStyle = initialStyle
        hostingController.modalPresentationStyle = .pageSheet
        hostingController.onDidDismiss = { [weak self] in
            self?.setInspectorPresented(false)
        }
        presentedController = hostingController
        setInspectorPresented(true)
        presenter.present(hostingController, animated: true)
    }

    func quickMenuElements(
        store: NetworkTransactionStore,
        ruleStore: RuleStore
    ) -> [UIMenuElement] {
        let isOffline = ruleStore.currentThrottleProfile() == .offline

        let open = UIAction(title: "Open NetScope", image: UIImage(systemName: "antenna.radiowaves.left.and.right")) { [weak self] _ in
            self?.presentInspector(store: store, ruleStore: ruleStore)
        }

        let offline = UIAction(
            title: isOffline ? "Disable Offline Mode" : "Simulate Offline Mode",
            image: UIImage(systemName: isOffline ? "wifi" : "wifi.slash"),
            attributes: isOffline ? [] : .destructive
        ) { _ in
            ruleStore.setThrottleProfile(isOffline ? .disabled : .offline)
        }

        let clear = UIAction(title: "Clear Requests", image: UIImage(systemName: "trash")) { _ in
            store.clear()
        }

        let hide = UIAction(
            title: "Hide Floating Button",
            image: UIImage(systemName: "eye.slash"),
            attributes: .destructive
        ) { [weak self] _ in
            self?.hideFloatingButton()
        }

        return [
            UIMenu(options: .displayInline, children: [open]),
            UIMenu(options: .displayInline, children: [offline, clear]),
            UIMenu(options: .displayInline, children: [hide])
        ]
    }

    func dismissInspector() {
        guard let controller = presentedController else {
            return
        }
        presentedController = nil
        controller.dismiss(animated: true)
    }

    func showFloatingButton(
        in windowScene: UIWindowScene? = nil,
        store: NetworkTransactionStore,
        ruleStore: RuleStore = NetScope.shared.ruleStore
    ) {
        if let existing = floatingWindow {
            existing.isHidden = false
            applyFloatingButtonVisibility(animated: false)
            return
        }
        guard let targetScene = windowScene ?? activeWindowScene() else {
            if sceneActivationObserver == nil {
                sceneActivationObserver = NotificationCenter.default.addObserver(
                    forName: UIScene.didActivateNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] notification in
                    let activatedScene = notification.object as? UIWindowScene
                    Task { @MainActor in
                        guard let self else { return }
                        if let activatedScene {
                            self.removeSceneActivationObserver()
                            self.showFloatingButton(in: activatedScene, store: store, ruleStore: ruleStore)
                        }
                    }
                }
            }
            return
        }

        removeSceneActivationObserver()
        let window = FloatingButtonWindow(windowScene: targetScene)
        window.windowLevel = .statusBar + 1
        window.backgroundColor = .clear

        let controller = FloatingButtonViewController(
            store: store,
            ruleStore: ruleStore,
            onTap: { [weak self] in
                self?.presentInspector(store: store, ruleStore: ruleStore)
            },
            menuProvider: { [weak self] in
                self?.quickMenuElements(store: store, ruleStore: ruleStore) ?? []
            }
        )
        window.rootViewController = controller
        window.passthroughView = controller.floatingView
        window.passthroughButton = controller.floatingButton
        window.isHidden = false
        floatingWindow = window
        applyFloatingButtonVisibility(animated: false)
    }

    func hideFloatingButton() {
        removeSceneActivationObserver()
        floatingWindow?.isHidden = true
        floatingWindow = nil
    }

    private func removeSceneActivationObserver() {
        if let sceneActivationObserver {
            NotificationCenter.default.removeObserver(sceneActivationObserver)
            self.sceneActivationObserver = nil
        }
    }

    func enableShakeGesture(
        store: NetworkTransactionStore,
        ruleStore: RuleStore = NetScope.shared.ruleStore
    ) {
        ShakeGestureRegistry.shared.setEnabled(true)
        if shakeObserver == nil {
            shakeObserver = NotificationCenter.default.addObserver(
                forName: .netScopeDeviceDidShake,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.presentInspector(store: store, ruleStore: ruleStore)
                }
            }
        }
    }

    func disableShakeGesture() {
        ShakeGestureRegistry.shared.setEnabled(false)
        if let shakeObserver {
            NotificationCenter.default.removeObserver(shakeObserver)
            self.shakeObserver = nil
        }
    }

    private func activeWindowScene() -> UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    private func topmostViewController() -> UIViewController? {
        guard let scene = activeWindowScene() else {
            return nil
        }
        let keyWindow = scene.windows.first { $0.isKeyWindow && $0 !== floatingWindow }
            ?? scene.windows.first { $0 !== floatingWindow }
        var controller = keyWindow?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}
#endif
