import AppKit

final class UpdateNotes: FlippedView {
    private let plate = TintPlate(radius: Theme.filterCorner, finish: .control) { _ in Theme.Surface.thumb }
    private let heading = FilterTitleView()
    private let fullNotes = ToolbarButton()
    private let scroll = ResultScrollView(frame: .zero)
    private let document = FlippedView()
    private let text = NSTextField(wrappingLabelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        heading.font = .systemFont(ofSize: 13, weight: .medium)
        heading.textColor = Theme.accentText(self)
        heading.setAccessibilityElement(true); heading.setAccessibilityRole(.staticText)
        fullNotes.font = heading.font
        fullNotes.trailingSymbol = Theme.symbol("arrow.up.right", size: 11, weight: .medium)
        fullNotes.setAccessibilityIdentifier("update.notes")
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false; scroll.edgeFadeHeight = 12
        scroll.documentView = document; document.addSubview(text)
        [plate, heading, fullNotes, scroll].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // Only split Pinfind's bilingual changelog format. Other release text stays literal.
    nonisolated static func lines(in summary: String, chinese: Bool) -> [String] {
        let lines = summary.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let headings = lines.indices.filter { lines[$0].hasPrefix("#") }
        guard headings.count == 2, headings[0] == 0,
              lines[0] == "### 中文", lines[headings[1]] == "### English",
              headings[1] > 1, headings[1] + 1 < lines.count else { return lines }
        return chinese ? Array(lines[1..<headings[1]]) : Array(lines.dropFirst(headings[1] + 1))
    }

    func show(_ release: PinfindRelease) {
        heading.stringValue = L10n.local("更新内容", "What’s New")
        heading.setAccessibilityLabel(heading.stringValue)
        fullNotes.title = L10n.local("完整版本说明", "Full Release Notes")
        fullNotes.toolTip = fullNotes.title; fullNotes.setAccessibilityLabel(fullNotes.title)
        fullNotes.onPress = { [url = release.notes] in NSWorkspace.shared.open(url) }
        var lines = Self.lines(in: release.summary, chinese: L10n.chinese)
        if lines.isEmpty { lines = [L10n.local("请在 GitHub 查看版本说明。", "See GitHub for release notes.")] }
        let content = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = Theme.Space.group; paragraph.lineSpacing = 2
            let bullet = line.hasPrefix("- ")
            if bullet {
                paragraph.headIndent = Theme.Space.group
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent)]
            }
            let value = bullet ? "•\t" + line.dropFirst(2) : line
            content.append(NSAttributedString(string: index == lines.count - 1 ? value : value + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph
            ]))
        }
        text.attributedStringValue = content
        scroll.contentView.scroll(to: .zero); needsLayout = true
    }

    private func textHeight(width: CGFloat) -> CGFloat {
        ceil(text.sizeThatFits(NSSize(width: width - 44, height: .greatestFiniteMagnitude)).height)
    }

    func preferredHeight(width: CGFloat) -> CGFloat {
        Theme.filterHeight + textHeight(width: width) + 2 * Theme.Space.page
    }

    override func layout() {
        super.layout()
        let width = bounds.width, middle = Theme.filterHeight / 2
        plate.frame = NSRect(x: 14, y: middle - 14, width: Theme.textWidth(heading.stringValue, font: heading.font!) + 22, height: 28)
        heading.frame = plate.frame
        fullNotes.frame = NSRect(x: width - 14 - fullNotes.sortWidth, y: middle - 16, width: fullNotes.sortWidth, height: 32)
        scroll.frame = NSRect(x: 0, y: Theme.filterHeight, width: width, height: max(0, bounds.height - Theme.filterHeight))
        text.frame = NSRect(x: 22, y: Theme.Space.control, width: width - 44, height: textHeight(width: width))
        document.frame = NSRect(x: 0, y: 0, width: width, height: text.frame.maxY + Theme.Space.control)
        scroll.updateEdgeFade()
    }
}
