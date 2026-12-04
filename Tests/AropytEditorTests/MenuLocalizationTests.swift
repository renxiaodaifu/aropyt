import AppKit
import Testing
@testable import AropytEditor

@Suite("Menu localization") @MainActor
struct MenuLocalizationTests {
    @Test func dynamicUndoAndSystemMenusKeepActionsAndState() {
        let menu = NSMenu()
        let undo = NSMenuItem(title: "Undo Typing", action: Selector(("undo:")), keyEquivalent: "z")
        undo.isEnabled = false
        menu.addItem(undo)
        menu.addItem(withTitle: "AutoFill", action: nil, keyEquivalent: "")
        MenuLocalization.localize(menu)
        #expect(undo.title == L10n.tr("menu.edit.undo", "Undo") + " " + L10n.tr("undo.action.typing", "Typing"))
        #expect(undo.action == Selector(("undo:")))
        #expect(!undo.isEnabled)
        #expect(menu.items[1].title == L10n.tr("menu.system.autofill", "AutoFill"))
        MenuLocalization.localize(menu)
        #expect(!undo.title.contains("Undo Undo"))
    }
    @Test func exportParentAndChildrenHaveIcons() {
        let menu = NSMenu()
        DocumentExportMenu.append(to: menu)
        #expect(menu.items.last?.image != nil)
        #expect(menu.items.last?.submenu?.items.allSatisfy { $0.image != nil } == true)
    }
    @Test func topMenuBarIncludesAboutMenuAndPreservesAppMenuAbout() throws {
        _ = NSApplication.shared
        let delegate = AppDelegate()
        delegate.installMenuBar()

        let mainMenu = try #require(NSApp.mainMenu)
        let appAbout = try #require(mainMenu.items.first?.submenu?.items.first)
        #expect(appAbout.action == #selector(NSApplication.orderFrontStandardAboutPanel(_:)))

        let aboutMenu = try #require(mainMenu.items.last?.submenu)
        #expect(aboutMenu.title == L10n.tr("menu.about_menu", "About"))
        let openAboutItem = try #require(aboutMenu.items.first)
        #expect(openAboutItem.title == L10n.tr("menu.about", "About AropytEditor"))
        #expect(openAboutItem.action == #selector(AppDelegate.openAbout(_:)))
        #expect(openAboutItem.target === delegate)
    }
    @Test func settingsTabControllerCanSelectAboutBeforeAndAfterLoad() {
        _ = NSApplication.shared
        let beforeLoad = SettingsTabViewController()
        beforeLoad.selectTab(.about)
        _ = beforeLoad.view
        #expect(beforeLoad.currentTab == .about)

        let afterLoad = SettingsTabViewController()
        _ = afterLoad.view
        #expect(afterLoad.currentTab == .general)
        afterLoad.selectTab(.about)
        #expect(afterLoad.currentTab == .about)
    }
}
