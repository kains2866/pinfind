import SwiftUI

struct HistoryPrivacyView: View {
    @ObservedObject var model: SettingsModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingClear = false
    @State private var didClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.group) {
            Text(L10n.local("隐私与历史记录", "Privacy & History"))
                .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Theme.Space.small) {
                SettingsGroup(rows: true) {
                    option(.recordSearchHistory, L10n.local("记录搜索历史", "Save search history"), symbol: "magnifyingglass", first: true)
                    option(.recordRecentFiles, L10n.local("记录最近打开的文件", "Save recently opened files"), symbol: "doc.badge.clock")
                }
                Text(L10n.local("关闭任一项会暂停学习你的排序偏好，并保留已有记录。",
                                "Turning either setting off also stops Pinfind from learning your ranking preferences. Existing records are kept."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.Space.group)
            }
            VStack(spacing: Theme.Space.small) {
                Toggle(isOn: Binding(get: { model.showHomeActivity }, set: model.setShowHomeActivity)) {
                    Text(L10n.local("在首页显示", "Show on Home")).font(.headline)
                }
                .padding(.horizontal, Theme.Space.group).accessibilityIdentifier("privacy.showHomeActivity")
                SettingsGroup(rows: true) {
                    option(.showHomeSearches, L10n.local("最近搜索", "Recent searches"), symbol: "clock", first: true)
                    option(.showHomeFavorites, L10n.local("收藏文件", "Favorite files"), symbol: "star")
                    option(.showHomeRecentFiles, L10n.local("最近打开的文件", "Recently opened files"), symbol: "doc")
                }.disabled(!model.showHomeActivity)
            }
            HStack {
                Button(L10n.local("清空历史记录…", "Clear History…")) { confirmingClear = true }
                    .accessibilityIdentifier("privacy.clear")
                if didClear {
                    Text(L10n.local("已清空历史记录", "History cleared")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.local("完成", "Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("privacy.done")
            }
        }
        .toggleStyle(SettingsToggleStyle()).buttonStyle(SettingsButtonStyle())
        .padding(Theme.Space.page).frame(width: 456)
        .background { PanelBackground(snapshot: model.snapshot, preferences: model.appearancePreferences, withinWindow: true).ignoresSafeArea() }
        .alert(L10n.local("清空所有历史记录？", "Clear all history?"), isPresented: $confirmingClear) {
            Button(L10n.text("action.cancel"), role: .cancel) {}
            Button(L10n.local("清空", "Clear"), role: .destructive) {
                model.clearAllHistory()
                didClear = true
            }
        } message: {
            Text(L10n.local("将删除本机的搜索历史、最近打开的文件记录和排序偏好记录。收藏文件和已保存的搜索会保留。此操作无法撤销。",
                            "This permanently removes search history, recently opened file history, and learned rankings on this Mac. Favorite files and saved searches are kept."))
        }
    }

    private func option(_ option: HistoryOption, _ title: String, symbol: String, first: Bool = false) -> some View {
        Toggle(isOn: Binding(get: { model.historyEnabled(option) }, set: { model.setHistoryOption(option, $0) })) {
            SettingsOptionLabel(title, symbol: symbol)
        }
        .accessibilityIdentifier("privacy." + option.rawValue)
        .settingsRow(first: first, minHeight: 42, verticalPadding: 6)
    }
}
