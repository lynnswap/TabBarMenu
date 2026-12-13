import XCTest

final class TabBarDemoUITests: XCTestCase {
    private var app: XCUIApplication!
    private enum Timing {
        static let ui: TimeInterval = 3
        static let short: TimeInterval = 2
        static let menuPress: TimeInterval = 0.8
    }

    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        false
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
    }
    @MainActor
    func testStandaloneBarPreservesSelectionWhilePresentingMenus() {
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-standalone-bar"]
        app.launch()
        let bar = app.tabBars.firstMatch
        let home = bar.buttons["Home"]
        let notifications = bar.buttons["Notifications"]
        XCTAssertTrue(notifications.waitForExistence(timeout: Timing.ui))
        notifications.press(forDuration: Timing.menuPress)
        let options = waitForMenuItem(named: "Options for Notifications", timeout: Timing.short)
        XCTAssertTrue(options.exists)
        options.tap()
        XCTAssertTrue(home.isSelected)
        notifications.tap()
        XCTAssertTrue(notifications.isSelected)
        bar.buttons["Profile"].tap()
        let profileOptions = waitForMenuItem(named: "Options for Profile", timeout: Timing.short)
        XCTAssertTrue(profileOptions.exists)
        profileOptions.tap()
        XCTAssertTrue(notifications.isSelected)
    }

    @MainActor
    func testMenuSearchAndMoreFlow() {
        launchApp()
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: Timing.ui))

        let homeTab = tabBar.buttons["Home"]
        XCTAssertTrue(homeTab.waitForExistence(timeout: Timing.ui))

        homeTab.press(forDuration: Timing.menuPress)

        let rename = waitForMenuItem(named: "Rename", timeout: Timing.short)
        let homeDelete = waitForMenuItem(named: "Delete", timeout: Timing.short)
        XCTAssertTrue(rename.exists)
        XCTAssertTrue(homeDelete.exists)
        rename.tap()

        let initialButtonCount = tabBar.buttons.count
        setSearchTabEnabled(true)
        XCTAssertTrue(waitForTabBarButtonCount(atLeast: initialButtonCount + 1, in: tabBar, timeout: Timing.ui))

        addTabs(count: 3)

        let buttons = tabBar.buttons
        XCTAssertGreaterThanOrEqual(buttons.count, 5)

        let moreButton = buttons.element(boundBy: buttons.count - 1)
        XCTAssertTrue(moreButton.exists)
        moreButton.tap()

        let tappedOverflowItem = waitForMoreMenuItem(named: "Extra 2", in: tabBar, timeout: Timing.short)
        XCTAssertTrue(tappedOverflowItem.exists)
        tappedOverflowItem.tap()

        XCTAssertTrue(tabBar.waitForExistence(timeout: Timing.ui))
        assertContentTitle("Extra 2")
        assertVisibleTitleCount("Extra 2", expected: 1)
        assertLastTabBarButtonTitle("More", in: tabBar)
        performLeadingEdgeBackSwipe()
        assertContentTitle("Extra 2")
        assertVisibleTitleCount("Extra 2", expected: 1)
        assertLastTabBarButtonTitle("More", in: tabBar)
        let refreshedMoreButton = lastTabBarButton(in: tabBar)
        XCTAssertTrue(refreshedMoreButton.exists)
        refreshedMoreButton.press(forDuration: Timing.menuPress)

        let overflowItem = waitForMoreMenuItem(named: "Extra 3", in: tabBar, timeout: Timing.short)
        XCTAssertTrue(overflowItem.exists)
        overflowItem.tap()

        XCTAssertTrue(tabBar.waitForExistence(timeout: Timing.ui))
        assertContentTitle("Extra 3")
        assertVisibleTitleCount("Extra 3", expected: 1)
        assertLastTabBarButtonTitle("More", in: tabBar)
        XCTAssertFalse(app.staticTexts["More"].exists)
    }

    @MainActor
    func testMoreFlowInViewControllerMode() {
        launchApp()
        ensureViewControllerMode()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: Timing.ui))

        addTabs(count: 3)

        let buttons = tabBar.buttons
        XCTAssertGreaterThanOrEqual(buttons.count, 5)

        let moreButton = buttons.element(boundBy: buttons.count - 1)
        XCTAssertTrue(moreButton.exists)
        moreButton.tap()

        let overflowItem = waitForMoreMenuItem(named: "Extra 2", in: tabBar, timeout: Timing.short)
        XCTAssertTrue(overflowItem.exists)
        overflowItem.tap()

        XCTAssertTrue(tabBar.waitForExistence(timeout: Timing.ui))
        assertContentTitle("Extra 2")
        assertVisibleTitleCount("Extra 2", expected: 1)
        assertLastTabBarButtonTitle("More", in: tabBar)
        performLeadingEdgeBackSwipe()
        assertContentTitle("Extra 2")
        assertVisibleTitleCount("Extra 2", expected: 1)
        assertLastTabBarButtonTitle("More", in: tabBar)
        let refreshedMoreButton = lastTabBarButton(in: tabBar)
        XCTAssertTrue(refreshedMoreButton.exists)
        refreshedMoreButton.press(forDuration: Timing.menuPress)
        XCTAssertTrue(waitForMoreMenuItem(named: "Extra 3", in: tabBar, timeout: Timing.short).exists)
    }

    /// A tab bar that shows only its selected tab, as on a closed iPhone Duo with more tabs than fit.
    @MainActor
    func testLongPressOnCollapsedTabBarExpandsWithoutMenu() throws {
        launchApp()
        addTabs(count: 7)
        let homeTab = app.buttons["Home"].firstMatch
        let profileTab = app.buttons["Profile"].firstMatch
        XCTAssertTrue(homeTab.waitForExistence(timeout: Timing.ui))
        try XCTSkipIf(profileTab.isHittable, "The tab bar shows every tab on this device.")

        // The first expansion lays the tab bar out, which attaches the menu gestures to the added tabs.
        homeTab.tap()
        profileTab.tap()
        let moreTab = app.buttons["More"].firstMatch
        let collapsed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == false"), object: moreTab)
        XCTAssertEqual(XCTWaiter.wait(for: [collapsed], timeout: 10), .completed)

        profileTab.press(forDuration: Timing.menuPress)
        XCTAssertFalse(waitForMenuItem(named: "Rename", timeout: Timing.short).exists)
        // UIKit selects the tab under the lifted finger, which is More.
        let overflowItem = waitForMenuItem(named: "Extra 5", timeout: Timing.short)
        XCTAssertTrue(overflowItem.exists)
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.9)).tap()
        XCTAssertTrue(waitForElementToDisappear(overflowItem, timeout: Timing.ui))

        XCTAssertTrue(moreTab.isHittable)
        profileTab.press(forDuration: Timing.menuPress)
        XCTAssertTrue(waitForMenuItem(named: "Rename", timeout: Timing.short).exists)
    }

    /// A closed iPhone Duo shows the tabs that fit without their titles, and adds the titles while
    /// the tab bar is pressed.
    @MainActor
    func testLongPressOnTabOpensMenuWhileTabBarAddsTitles() {
        launchApp()
        let notificationsTab = app.buttons["Notifications"].firstMatch
        XCTAssertTrue(notificationsTab.waitForExistence(timeout: Timing.ui))

        notificationsTab.press(forDuration: Timing.menuPress)
        XCTAssertTrue(waitForMenuItem(named: "Rename", timeout: Timing.short).exists)
    }

    @MainActor
    func testNativeMoreRowAfterDelegateReplacement() {
        assertNativeMoreRowAfterDelegateReplacement(usesViewControllers: false)
    }

    @MainActor
    func testNativeMoreRowAfterDelegateReplacementInViewControllerMode() {
        assertNativeMoreRowAfterDelegateReplacement(usesViewControllers: true)
    }

    @MainActor
    private func assertNativeMoreRowAfterDelegateReplacement(usesViewControllers: Bool) {
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-replace-more-delegate"]
        app.launch()
        defer { app.terminate() }
        if usesViewControllers { ensureViewControllerMode() } else { ensureUITabMode() }
        addTabs(count: 3)

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: Timing.ui))
        lastTabBarButton(in: tabBar).tap()
        let forwarded = app.staticTexts["navigation-status"]
        let listShown = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@ OR label BEGINSWITH %@", "More delegate replaced", "Forwarded:"),
            object: forwarded
        )
        XCTAssertEqual(XCTWaiter.wait(for: [listShown], timeout: 10), .completed)
        let row = app.tables.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Extra 2")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: Timing.ui))
        row.tap()

        let selected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "1: Selected Extra 2 (More)"),
            object: app.staticTexts["selection-status"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed)
        assertContentTitle("Extra 2")
        XCTAssertEqual(forwarded.label, "Forwarded: Extra 2")
        lastTabBarButton(in: tabBar).tap()
        let reselected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "2: Reselected Extra 2 (More)"),
            object: app.staticTexts["selection-status"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [reselected], timeout: 10), .completed)
    }

    @MainActor
    private func launchApp() {
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        ensureUITabMode()
    }

    @MainActor
    private func ensureUITabMode() {
        let segmentedControl = app.segmentedControls.firstMatch
        XCTAssertTrue(segmentedControl.waitForExistence(timeout: Timing.ui))
        let uiTabButton = segmentedControl.buttons["UITab"]
        XCTAssertTrue(uiTabButton.exists)
        if !uiTabButton.isSelected {
            uiTabButton.tap()
        }
    }

    @MainActor
    private func ensureViewControllerMode() {
        let segmentedControl = app.segmentedControls.firstMatch
        XCTAssertTrue(segmentedControl.waitForExistence(timeout: Timing.ui))
        let viewControllerButton = segmentedControl.buttons["VC"]
        XCTAssertTrue(viewControllerButton.exists)
        if !viewControllerButton.isSelected {
            viewControllerButton.tap()
        }
    }

    @MainActor
    private func addTabs(count: Int) {
        let addButton = addTabButton()
        XCTAssertTrue(addButton.waitForExistence(timeout: Timing.ui))
        for _ in 0..<count {
            addButton.tap()
        }
    }
    @MainActor
    private func addTabButton() -> XCUIElement {
        let navBarButton = app.navigationBars.buttons["Add"].firstMatch
        if navBarButton.exists {
            return navBarButton
        }
        return app.buttons["Add"].firstMatch
    }

    @MainActor
    private func lastTabBarButton(in tabBar: XCUIElement) -> XCUIElement {
        tabBar.buttons.element(boundBy: tabBar.buttons.count - 1)
    }

    @MainActor
    private func assertLastTabBarButtonTitle(_ title: String, in tabBar: XCUIElement) {
        let button = lastTabBarButton(in: tabBar)
        XCTAssertTrue(button.waitForExistence(timeout: Timing.ui))
        XCTAssertEqual(button.label, title)
    }

    @MainActor
    private func performLeadingEdgeBackSwipe() {
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: Timing.ui))
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    @MainActor
    private func isSwitchOn(_ element: XCUIElement) -> Bool {
        guard let value = element.value as? String else {
            return false
        }
        return value == "1" || value.lowercased() == "on"
    }

    @MainActor
    private func setSearchTabEnabled(_ isEnabled: Bool) {
        let searchToggle = app.switches["Search Tab"]
        XCTAssertTrue(searchToggle.waitForExistence(timeout: Timing.ui))
        if isSwitchOn(searchToggle) != isEnabled {
            searchToggle.tap()
        }
    }

    @MainActor
    private func assertContentTitle(_ title: String) {
        let label = app.staticTexts["sample-tab-title"].firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: Timing.ui))
        XCTAssertEqual(label.label, title)
    }

    @MainActor
    private func assertVisibleTitleCount(_ title: String, expected: Int) {
        let predicate = NSPredicate(format: "label == %@", title)
        let query = app.staticTexts.matching(predicate)
        XCTAssertEqual(query.count, expected)
    }

    @MainActor
    @discardableResult
    private func waitForElementToDisappear(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
    @MainActor
    @discardableResult
    private func waitForMenuItem(named title: String, timeout: TimeInterval) -> XCUIElement {
        let menuItem = app.menuItems[title]
        let button = app.buttons[title]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if menuItem.exists {
                return menuItem
            }
            if button.exists {
                return button
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return menuItem.exists ? menuItem : button
    }

    @MainActor
    @discardableResult
    private func waitForMoreMenuItem(
        named title: String,
        in tabBar: XCUIElement,
        timeout: TimeInterval
    ) -> XCUIElement {
        let predicate = NSPredicate(format: "label == %@", title)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if app.menuItems[title].exists {
                return app.menuItems[title]
            }

            let buttonQuery = app.buttons.matching(predicate)
            for index in 0..<buttonQuery.count {
                let candidate = buttonQuery.element(boundBy: index)
                guard candidate.exists else {
                    continue
                }
                let frame = candidate.frame
                if frame.isEmpty == false, frame.maxY < tabBar.frame.minY {
                    return candidate
                }
            }

            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }

        return waitForMenuItem(named: title, timeout: 0)
    }

    @MainActor
    @discardableResult
    private func waitForTabBarButtonCount(atLeast count: Int, in tabBar: XCUIElement, timeout: TimeInterval) -> Bool {
        let query = tabBar.buttons
        let predicate = NSPredicate(format: "count >= %d", count)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: query)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
