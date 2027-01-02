import SwiftUI

struct UpdateNotes: View {
    let release: PinfindRelease
    let chinese: Bool

    // Only split Pinfind's bilingual changelog format. Other release text stays literal.
    static func lines(in summary: String, chinese: Bool) -> [String] {
        let lines = summary.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let headings = lines.indices.filter { lines[$0].hasPrefix("#") }
        guard headings.count == 2, headings[0] == 0,
              lines[0] == "### 中文", lines[headings[1]] == "### English",
              headings[1] > 1, headings[1] + 1 < lines.count else { return lines }
        return chinese ? Array(lines[1..<headings[1]]) : Array(lines.dropFirst(headings[1] + 1))
    }

    var body: some View {
        let lines = Self.lines(in: release.summary, chinese: chinese)
        SettingsGroup {
            HStack {
                Text(L10n.local("更新内容", "What’s New"))
                    .font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Link(destination: release.notes) {
                    HStack(spacing: 4) {
                        Text(L10n.local("完整版本说明", "Full Release Notes"))
                        Image(systemName: "arrow.up.right").accessibilityHidden(true)
                    }
                }.font(.callout).accessibilityIdentifier("update.notes")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.control) {
                    if lines.isEmpty {
                        Text(L10n.local("请在 GitHub 查看版本说明。", "See GitHub for release notes."))
                    }
                    ForEach(lines.indices, id: \.self) { index in
                        let line = lines[index]
                        if line.hasPrefix("- ") {
                            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.small) {
                                Text("•").foregroundStyle(Color(nsColor: Theme.Ink.muted)).accessibilityHidden(true)
                                Text(verbatim: String(line.dropFirst(2)))
                            }
                        } else {
                            Text(verbatim: line)
                        }
                    }
                }
                .font(.body).lineSpacing(3).foregroundStyle(Color(nsColor: Theme.Ink.body))
                .padding(.trailing, Theme.Space.small).frame(maxWidth: .infinity, alignment: .leading)
                .background(SettingsScrollStyling())
            }
            .id(chinese)
        }
    }
}
