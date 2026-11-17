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
}
