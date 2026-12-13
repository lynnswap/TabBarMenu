# ``TabBarMenu``

Prepare tab bar interactions and receive completed selections, including More content.

## Overview

For a standalone `UITabBar`, set the bar's `menuDelegate` and implement
``TabBarMenuDelegate/tabBar(_:prepareFor:on:)``. UIKit continues to deliver
selections to the bar's `UITabBarDelegate`.

For `UITabBarController`, TabBarMenu supports both `UITab` and classic
`viewControllers` configurations.

Set `menuDelegate` to a ``TabBarMenuDelegate`` and return a
``TabBarMenuPresentation`` from `prepareFor:on:` to show a menu. Use the
delegate's `didSelect` callback to handle selections and reselections, including
content displayed through More.

See <doc:UsingTabBarMenu> for interaction rules, selection handling, and
presentation options.

> Important: TabBarMenu relies on undocumented UIKit APIs and runtime behavior.
> Evaluate that constraint before using it in an App Store-bound app.

## Topics

### Guides

- <doc:UsingTabBarMenu>

### Preparing Interactions

- ``TabBarMenuDelegate``
- ``TabBarInteraction``
- ``TabBarItem``

### Configuring Presentation

- ``TabBarMenuPresentation``
- ``TabBarMenuAnchorPlacement``
- ``TabBarMenuConfiguration``
