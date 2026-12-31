import AppKit

enum SettingsPage: String, CaseIterable {
    case general, index, scope, content, drives, chats, about

    var identifier: NSToolbarItem.Identifier { .init(rawValue) }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .index: return "square.stack.3d.up"
        case .scope: return "folder"
        case .content: return "doc.text"
        case .drives: return "externaldrive"
        case .chats: return "bubble.left.and.bubble.right"
        case .about: return "info.circle"
        }
    }

    var title: String {
        switch self {
        case .general: return L10n.text("settings.general")
        case .index: return L10n.text("settings.index")
        case .scope: return L10n.local("范围", "Scope")
        case .content: return L10n.local("内容", "Content")
        case .drives: return L10n.local("磁盘", "Drives")
        case .chats: return L10n.local("会话", "Chats")
        case .about: return L10n.local("关于", "About")
        }
    }
}

extension SettingsWindowController: NSToolbarDelegate {
    func installNavigation(in window: NSWindow) {
        let toolbar = NSToolbar(identifier: "FoxFind.Settings")
        toolbar.displayMode = .iconAndLabel
        if #available(macOS 15, *) { toolbar.allowsDisplayModeCustomization = false }
        toolbar.delegate = self
        window.toolbarStyle = .preference
        window.toolbar = toolbar
        toolbar.selectedItemIdentifier = model.page.identifier
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { model.pages.map(\.identifier) }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { model.pages.map(\.identifier) }
    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { model.pages.map(\.identifier) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let page = model.pages.first(where: { $0.identifier == identifier }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = page.title
        item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
        item.target = self; item.action = #selector(choosePage(_:))
        return item
    }

    @objc private func choosePage(_ item: NSToolbarItem) {
        guard let page = SettingsPage(rawValue: item.itemIdentifier.rawValue) else { return }
        model.selectPage(page, in: window)
    }
}
