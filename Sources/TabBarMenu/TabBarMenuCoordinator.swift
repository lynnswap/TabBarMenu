import UIKit

func tabBarMenuAnchorFrame(
    tabFrame: CGRect,
    placement: TabBarMenuAnchorPlacement
) -> CGRect {
    let anchorPoint: CGPoint
    switch placement {
    case .inside:
        anchorPoint = CGPoint(x: tabFrame.midX, y: (tabFrame.maxY + tabFrame.midY) * 0.5)
    case .above(let offset):
        anchorPoint = CGPoint(x: tabFrame.midX, y: tabFrame.minY - offset)
    case .custom(let point):
        anchorPoint = point
    }

    let anchorSize: CGFloat = 2
    return CGRect(
        x: anchorPoint.x - anchorSize / 2,
        y: anchorPoint.y - anchorSize / 2,
        width: anchorSize,
        height: anchorSize
    )
}

@MainActor
final class TabBarMenuCoordinator: NSObject, UIGestureRecognizerDelegate {
    private struct GestureSyncEntry: Equatable {
        let viewID: ObjectIdentifier
        let tabIndex: Int
        let minimumPressDuration: TimeInterval
    }

    weak var delegate: TabBarMenuDelegate?
    var configuration: TabBarMenuConfiguration = .init() {
        didSet {
            guard oldValue != configuration else { return }
            refreshInteractions()
        }
    }

    private weak var tabBar: UITabBar?
    private weak var tabBarController: UITabBarController?
    private var tabBarControllerDelegateProxy: TabBarMenuTabBarControllerDelegateProxy?
    private var moreNavigationDelegateProxy: TabBarMenuMoreNavigationDelegateProxy?
    private var moreNavigationDelegateObservation: NSKeyValueObservation?
    private var pendingMoreSelection: (viewController: UIViewController, previous: TabBarContent?)?
    private var menuHostButton: UIButton?
    private var lastGestureSyncEntries: [GestureSyncEntry] = []
    private var programmaticSelectionDepth = 0
    private var deferredUIKitCompletions: [@MainActor () -> Void]?
    private var pendingSelection: (content: TabBarContent?, previous: TabBarContent?)?

    @MainActor deinit {
        detach()
    }

    func attach(to controller: UITabBarController) {
        if tabBarController !== controller {
            detach()
            tabBarController = controller
        }
        installRuntimeBridges(on: controller.tabBar)
        refreshInteractions()
    }

    func attach(to bar: UITabBar) {
        if tabBar !== bar { detach() }
        installRuntimeBridges(on: bar)
        refreshInteractions()
    }

    func detach() {
        moreNavigationDelegateObservation = nil
        if let tabBar {
            tabBar.tabBarMenuLayoutHandler = nil
            tabBar.tabBarMenuSelectionHandler = nil
            tabBar.tabBarMenuControlSelectionHandler = nil
            removeMenuGestures(from: tabBar)
        }
        tabBar = nil
        if let tabBarController {
            uninstallDelegateProxy(from: tabBarController)
            _ = tabBarController.dismissTabBarMenuTransientOverflowIfNeeded()
        }
        lastGestureSyncEntries = []
        menuHostButton?.removeFromSuperview()
        menuHostButton = nil
        tabBarController = nil
        pendingSelection = nil
        pendingMoreSelection = nil
    }

    func refreshInteractions() {
        if let tabBarController {
            installDelegateProxy(on: tabBarController)
            tabBarController.dismissInvalidTabBarMenuTransientOverflowIfNeeded()
        }
        if let tabBar { synchronizeMenuGestures(in: tabBar) }
    }

    @discardableResult
    func updateVisibleMenu(_ update: (UIMenu?) -> UIMenu?) -> Bool {
        guard let menuHostButton else {
            return false
        }
        let updatedMenu = update(menuHostButton.menu)
        menuHostButton.menu = updatedMenu
        if let updatedMenu {
            menuHostButton.contextMenuInteraction?.updateVisibleMenu { _ in
                updatedMenu
            }
        }
        return true
    }

    // MARK: - Selection handling

    private func installRuntimeBridges(on bar: UITabBar) {
        tabBar = bar
        bar.tabBarMenuLayoutHandler = { [weak self] bar in
            guard let self, self.tabBar === bar else { return }
            self.refreshInteractions()
        }
        bar.tabBarMenuSelectionHandler = { [weak self] bar, item in
            guard let self, let index = bar.items?.firstIndex(where: { $0 === item }),
                  let source = self.tabBarIndexedViews(in: bar).first(where: { $0.0 == index })?.1
            else { return true }
            return self.handleInteraction(.tap, at: index, sourceView: source)
        }
        bar.tabBarMenuControlSelectionHandler = { [weak self] bar, control in
            guard let self, let index = self.resolvedTabIndex(for: control, in: bar) else { return nil }
            return self.handleInteraction(.tap, at: index, sourceView: control)
        }
    }

    /// Returns whether UIKit should continue processing the original tap.
    func handleInteraction(_ interaction: TabBarInteraction, at index: Int, sourceView: UIView) -> Bool {
        guard let tabBar, let delegate else { return true }
        pendingSelection = nil
        let presentation: TabBarMenuPresentation?
        let container: UIView?
        let item: TabBarItem?
        if let tabBarController {
            guard let target = tabBarController.tabBarMenuItem(at: index) else { return true }
            item = target
            presentation = delegate.tabBarController(tabBarController, prepareFor: interaction, on: target)
            container = tabBarController.view
        } else {
            guard let items = tabBar.items, items.indices.contains(index), items[index].isEnabled else { return true }
            item = nil
            presentation = delegate.tabBar(tabBar, prepareFor: interaction, on: items[index])
            container = tabBar.superview
        }
        guard self.tabBar === tabBar else { return true }
        if interaction == .longPress { cancelTabBarTracking(for: sourceView) }
        if let presentation {
            // The delegate can dismiss the bar while preparing the menu.
            // UIKit requires a window for the button's targeted preview.
            guard let container, container.window != nil else { return false }
            let hostButton = makeMenuHostButton(in: container)
            hostButton.preferredMenuElementOrder = presentation.preferredMenuElementOrder
            hostButton.frame = tabBarMenuAnchorFrame(
                tabFrame: sourceView.convert(sourceView.bounds, to: container),
                placement: presentation.anchorPlacement
            )
            hostButton.menu = presentation.menu
            hostButton.performPrimaryAction()
            cancelTabBarTracking(for: sourceView)
            return false
        }
        guard let tabBarController, let item else { return interaction == .tap }
        guard interaction == .tap else { return false }
        installDelegateProxy(on: tabBarController)
        if item.isMore, let content = item.content {
            selectFromUser(content)
            return false
        }
        pendingSelection = (item.content, tabBarController.tabBarMenuSelectedContent)
        if tabBarController.tabBarMenuHasViewControllerTransientOverflowContent {
            _ = tabBarController.dismissTabBarMenuTransientOverflowIfNeeded()
        }
        return true
    }

    var isSelectingProgrammatically: Bool { programmaticSelectionDepth > 0 }

    func beginProgrammaticSelection() {
        programmaticSelectionDepth += 1
        pendingSelection = nil
        pendingMoreSelection = nil
    }

    func endProgrammaticSelection() {
        programmaticSelectionDepth -= 1
    }

    func willSelectNativeContent(_ content: TabBarContent) {
        guard programmaticSelectionDepth == 0,
              let tabBarController,
              tabBarController.tabBarMenuOwns(content) else { return }
        if pendingSelection?.content != content {
            pendingSelection = (content, tabBarController.tabBarMenuSelectedContent)
        }
    }

    func cancelNativeSelection() {
        pendingSelection = nil
    }

    func didSelectNativeContent(_ content: TabBarContent) {
        guard programmaticSelectionDepth == 0,
              let pendingSelection, let selected = pendingSelection.content else { return }
        if selected != content {
            // WORKAROUND: iOS 18.6 reports a detached UITab after replacing tabs with the same identifiers.
            // Accept that completion only when the requested, current tab actually owns selection.
            guard case .tab(let requestedTab) = selected,
                  case .tab(let reportedTab) = content,
                  requestedTab.identifier == reportedTab.identifier,
                  tabBarController?.tabBarMenuSelectedContent == selected else { return }
        }
        self.pendingSelection = nil
        notifySelection(selected, previous: pendingSelection.previous)
    }

    func willShowMoreContent(_ viewController: UIViewController, in navigationController: UINavigationController) {
        pendingMoreSelection = nil
        guard programmaticSelectionDepth == 0, let tabBarController,
              !tabBarController.tabBarMenuIsPresentingTransientOverflowContent else { return }
        if tabBarController.tabBarMenuIsMoreList(viewController) {
            if pendingSelection?.content == nil { pendingSelection = nil }
            return
        }
        let previous: TabBarContent?
        if let pendingSelection {
            previous = pendingSelection.previous
        } else {
            let from = navigationController.transitionCoordinator?.viewController(forKey: .from)
                ?? navigationController.visibleViewController
            // Only a row selection from the More list is a new tab selection.
            // Navigating back within that tab's content must remain a navigation event.
            guard tabBarController.tabBarMenuIsMoreList(from) else { return }
            previous = nil
        }
        pendingMoreSelection = (viewController, previous)
    }

    func didShowMoreContent(_ viewController: UIViewController) {
        guard let pending = pendingMoreSelection else { return }
        pendingMoreSelection = nil
        guard pending.viewController === viewController,
              let controller = tabBarController,
              controller.moreNavigationController.topViewController === viewController,
              let content = controller.tabBarMenuSelectedContent,
              controller.tabBarMenuIsOverflow(content) else { return }
        // WORKAROUND: On iOS 18.6, 26.5, and 27.2, UIKit borrows a navigation tab's root
        // before willShow. Resolve its owner from the completed selection, not containment.
        notifySelection(content, previous: pending.previous)
    }

    func forwardUIKitCompletion(_ completion: @escaping @MainActor () -> Void) {
        if deferredUIKitCompletions != nil {
            deferredUIKitCompletions?.append(completion)
        } else {
            completion()
        }
    }

    func selectFromUser(_ content: TabBarContent) {
        guard let tabBarController, tabBarController.tabBarMenuOwns(content),
              delegate != nil else { return }
        installDelegateProxy(on: tabBarController)
        let previous = tabBarController.tabBarMenuSelectedContent
        switch content {
        case .tab(let tab):
            if !tab.isEnabled { return }
        case .viewController(let controller):
            guard controller.tabBarItem.isEnabled else { return }
        }
        guard tabBarControllerDelegateProxy?.allowsSelection(of: content, in: tabBarController) ?? true else { return }
        // Menu actions use programmatic helpers, whose native completion callbacks can
        // reconfigure the tabs. Deliver the user selection before forwarding those callbacks.
        let startsCompletionBatch = deferredUIKitCompletions == nil
        if startsCompletionBatch { deferredUIKitCompletions = [] }
        defer {
            if startsCompletionBatch {
                let completions = deferredUIKitCompletions ?? []
                deferredUIKitCompletions = nil
                for completion in completions { completion() }
            }
        }
        // Reselection is a notification, not a reconstruction of More's navigation stack.
        if previous != content {
            let didSelect: Bool
            switch content {
            case .tab(let tab): didSelect = tabBarController.selectTabContent(tab)
            case .viewController(let controller): didSelect = tabBarController.selectTabContent(controller)
            }
            guard didSelect else { return }
        }
        notifySelection(content, previous: previous)
    }

    private func notifySelection(_ content: TabBarContent, previous: TabBarContent?) {
        guard let tabBarController, tabBarController.tabBarMenuOwns(content) else { return }
        if pendingSelection?.content == nil || pendingSelection?.content == content {
            pendingSelection = nil
        }
        pendingMoreSelection = nil
        let isOverflow = tabBarController.tabBarMenuIsOverflow(content)
        switch content {
        case .tab(let tab):
            let previousTab: UITab? = if case .tab(let tab) = previous { tab } else { nil }
            delegate?.tabBarController(tabBarController, didSelect: tab, previousTab: previousTab, isOverflow: isOverflow)
        case .viewController(let controller):
            let previousController: UIViewController? = if case .viewController(let controller) = previous { controller } else { nil }
            delegate?.tabBarController(
                tabBarController, didSelect: controller,
                previousViewController: previousController, isOverflow: isOverflow
            )
        }
    }

    private func installDelegateProxy(on tabBarController: UITabBarController) {
        let proxy = tabBarControllerDelegateProxy ?? TabBarMenuTabBarControllerDelegateProxy()
        proxy.tabBarController = tabBarController
        proxy.coordinator = self

        if tabBarController.delegate !== proxy {
            proxy.originalDelegate = tabBarController.delegate as? (NSObject & UITabBarControllerDelegate)
            tabBarController.delegate = proxy
        }

        tabBarControllerDelegateProxy = proxy
        let navigationProxy = moreNavigationDelegateProxy ?? TabBarMenuMoreNavigationDelegateProxy()
        navigationProxy.coordinator = self
        let navigationController = tabBarController.moreNavigationController
        moreNavigationDelegateProxy = navigationProxy
        if navigationController.delegate !== navigationProxy {
            navigationProxy.originalDelegate = navigationController.delegate as? (NSObject & UINavigationControllerDelegate)
            navigationController.delegate = navigationProxy
        }
        observeMoreNavigationDelegate(on: navigationController)
    }

    private func observeMoreNavigationDelegate(on navigationController: UINavigationController) {
        guard moreNavigationDelegateObservation == nil else { return }
        // More row selection bypasses the tab bar, so reconnect at delegate assignment.
        moreNavigationDelegateObservation = navigationController.observe(\.delegate) { [weak self] navigationController, _ in
            MainActor.assumeIsolated {
                guard let self, let tabBarController = self.tabBarController,
                      tabBarController.moreNavigationController === navigationController,
                      navigationController.delegate !== self.moreNavigationDelegateProxy else { return }
                self.installDelegateProxy(on: tabBarController)
            }
        }
    }

    private func uninstallDelegateProxy(from tabBarController: UITabBarController) {
        if let proxy = moreNavigationDelegateProxy {
            let controller = tabBarController.moreNavigationController
            if controller.delegate === proxy { controller.delegate = proxy.originalDelegate }
            proxy.originalDelegate = nil
            proxy.coordinator = nil
        }
        pendingMoreSelection = nil
        guard let proxy = tabBarControllerDelegateProxy else {
            return
        }

        if tabBarController.delegate === proxy {
            tabBarController.delegate = proxy.originalDelegate
        }

        proxy.tabBarController = nil
        proxy.coordinator = nil
        proxy.originalDelegate = nil
        if self.tabBarController !== tabBarController {
            tabBarControllerDelegateProxy = nil
        }
    }

    // MARK: - Gestures

    private func addLongPress(to view: UIView, tabIndex: Int, minimumPressDuration: TimeInterval) {
        let recognizer = TabBarMenuLongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        recognizer.tabIndex = tabIndex
        recognizer.minimumPressDuration = minimumPressDuration
        recognizer.cancelsTouchesInView = true
        recognizer.delegate = self
        view.addGestureRecognizer(recognizer)
    }

    private func removeMenuGestures(from tabBar: UITabBar) {
        for view in tabBarItemAndControlViews(in: tabBar) {
            guard let recognizers = view.gestureRecognizers else {
                continue
            }
            for recognizer in recognizers where recognizer is TabBarMenuLongPressGestureRecognizer {
                view.removeGestureRecognizer(recognizer)
            }
        }
    }

    private func synchronizeMenuGestures(in tabBar: UITabBar) {
        let indexedViews = tabBarIndexedViews(in: tabBar)
        let syncEntries = indexedViews.map { index, view in
            GestureSyncEntry(
                viewID: ObjectIdentifier(view),
                tabIndex: index,
                minimumPressDuration: configuration.minimumPressDuration
            )
        }

        if syncEntries == lastGestureSyncEntries {
            return
        }

        var existingRecognizersByView = menuRecognizersByView(in: tabBar)

        for ((index, view), entry) in zip(indexedViews, syncEntries) {
            let viewID = entry.viewID
            let minimumPressDuration = entry.minimumPressDuration
            let recognizers = existingRecognizersByView.removeValue(forKey: viewID) ?? []

            if let recognizer = recognizers.first {
                recognizer.tabIndex = index
                recognizer.minimumPressDuration = minimumPressDuration
                recognizer.cancelsTouchesInView = true
                recognizer.delegate = self

                for duplicate in recognizers.dropFirst() {
                    view.removeGestureRecognizer(duplicate)
                }
            } else {
                addLongPress(to: view, tabIndex: index, minimumPressDuration: minimumPressDuration)
            }
        }

        for recognizers in existingRecognizersByView.values {
            for recognizer in recognizers {
                recognizer.view?.removeGestureRecognizer(recognizer)
            }
        }

        lastGestureSyncEntries = syncEntries
    }

    private func menuRecognizersByView(in tabBar: UITabBar) -> [ObjectIdentifier: [TabBarMenuLongPressGestureRecognizer]] {
        var recognizersByView: [ObjectIdentifier: [TabBarMenuLongPressGestureRecognizer]] = [:]

        for view in tabBarItemAndControlViews(in: tabBar) {
            let recognizers = (view.gestureRecognizers ?? []).compactMap { recognizer in
                recognizer as? TabBarMenuLongPressGestureRecognizer
            }
            guard !recognizers.isEmpty else {
                continue
            }
            recognizersByView[ObjectIdentifier(view)] = recognizers
        }

        return recognizersByView
    }

    // MARK: - Menu presentation

    private func cancelTabBarTracking(for view: UIView?) {
        if let control = view as? UIControl {
            control.isHighlighted = false
            control.cancelTracking(with: nil)
            return
        }
        guard let tabBar else {
            return
        }
        let buttons = tabBarControls(in: tabBar)
        for button in buttons {
            button.isHighlighted = false
            button.cancelTracking(with: nil)
        }
    }

    // MARK: - Tab bar view discovery

    private func tabBarControls(in view: UIView) -> [UIControl] {
        var result: [UIControl] = []
        for subview in view.subviews {
            if let control = subview as? UIControl {
                result.append(control)
            }
            result.append(contentsOf: tabBarControls(in: subview))
        }
        return result
    }

    private func tabBarItemAndControlViews(in tabBar: UITabBar) -> [UIView] {
        // UIKit can host item views outside the tab bar's own subtree.
        var views = tabBar.items?.compactMap { tabBarItemView($0) } ?? []
        var identities = Set(views.map(ObjectIdentifier.init))
        for control in tabBarControls(in: tabBar) where identities.insert(ObjectIdentifier(control)).inserted {
            views.append(control)
        }
        return views
    }

    func tabBarIndexedViews(in tabBar: UITabBar) -> [(Int, UIView)] {
        guard let items = tabBar.items, !items.isEmpty else {
            return []
        }

        let indexedViews = items.enumerated().compactMap { index, item in
            tabBarItemView(item).map { (index, $0) }
        }
        if indexedViews.count == items.count {
            return indexedViews
        }

        let controls = tabBarFallbackControls(in: tabBar)
        guard !controls.isEmpty else {
            return indexedViews
        }

        return controls.prefix(items.count).enumerated().map { index, view in
            (index, view)
        }
    }

    /// The controls that stand in for item views, in the visual order of the items.
    private func tabBarFallbackControls(in tabBar: UITabBar) -> [UIControl] {
        let controls = tabBarControls(in: tabBar)
        let topLevelControls = controls.filter { $0.superview === tabBar }
        let isRTL = tabBar.effectiveUserInterfaceLayoutDirection == .rightToLeft
        // Match the visual order so indices align with items in RTL.
        return (topLevelControls.isEmpty ? controls : topLevelControls).sorted { left, right in
            let leftFrame = left.convert(left.bounds, to: tabBar)
            let rightFrame = right.convert(right.bounds, to: tabBar)
            if leftFrame.midX == rightFrame.midX {
                return leftFrame.midY < rightFrame.midY
            }
            return isRTL ? leftFrame.midX > rightFrame.midX : leftFrame.midX < rightFrame.midX
        }
    }

    private func makeMenuHostButton(in containerView: UIView) -> UIButton {
        menuHostButton?.removeFromSuperview()

        let button = MenuHostButton(type: .custom)
        button.backgroundColor = .clear
        button.showsMenuAsPrimaryAction = true
        containerView.addSubview(button)

        menuHostButton = button
        return button
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began,
              let view = recognizer.view,
              let tabBar,
              let longPressRecognizer = recognizer as? TabBarMenuLongPressGestureRecognizer else {
            return
        }
        if let currentTabIndex = resolvedTabIndex(for: longPressRecognizer, sourceView: view, in: tabBar) {
            _ = handleInteraction(.longPress, at: currentTabIndex, sourceView: view)
            return
        }

        refreshInteractions()
        guard let currentTabIndex = resolvedTabIndex(for: longPressRecognizer, sourceView: view, in: tabBar) else {
            return
        }
        _ = handleInteraction(.longPress, at: currentTabIndex, sourceView: view)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // A controller can collapse its bar to one item and use the first press
        // to expand it. A standalone bar may simply be clipped by its container.
        guard tabBarController != nil, let view = gestureRecognizer.view, let tabBar else {
            return true
        }
        return !showsOnlyTab(view, in: tabBar)
    }

    /// Whether the tab bar clips every other tab away, as a closed iPhone Duo does when its tabs
    /// do not fit.
    private func showsOnlyTab(_ view: UIView, in tabBar: UITabBar) -> Bool {
        let otherViews = tabBarIndexedViews(in: tabBar).map(\.1).filter { $0 !== view }
        return !otherViews.isEmpty && !otherViews.contains(where: isWithinClippingAncestors)
    }

    private func isWithinClippingAncestors(_ view: UIView) -> Bool {
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        var ancestor = view.superview
        while let current = ancestor {
            if current.clipsToBounds, !current.bounds.contains(view.convert(center, to: current)) {
                return false
            }
            ancestor = current.superview
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    // MARK: - Private API helpers

    private func tabBarItemView(_ item: UITabBarItem) -> UIView? {
        ObjectiveCInterop.performObjectSelector(UITabBarItemRuntimeMethodNames.view, on: item) as? UIView
    }

    func resolvedTabIndex(
        for recognizer: TabBarMenuLongPressGestureRecognizer,
        sourceView: UIView,
        in tabBar: UITabBar
    ) -> Int? {
        guard let currentTabIndex = resolvedTabIndex(for: sourceView, in: tabBar) else {
            return nil
        }
        recognizer.tabIndex = currentTabIndex
        return currentTabIndex
    }

    func resolvedTabIndex(for sourceView: UIView, in tabBar: UITabBar) -> Int? {
        // Disappearing controls can stay in the hierarchy during animated item changes.
        tabBarIndexedViews(in: tabBar).first(where: { $0.1 === sourceView })?.0
    }
}

@MainActor
final class TabBarMenuLongPressGestureRecognizer: UILongPressGestureRecognizer {
    var tabIndex: Int = 0
}

private final class MenuHostButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        false
    }
}
