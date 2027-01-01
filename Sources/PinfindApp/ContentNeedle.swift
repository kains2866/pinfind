import Foundation

/// Match soft line breaks between Han characters while preserving the original UTF-16 positions.
public struct ContentNeedle {
    public let text: String
    private let options: NSString.CompareOptions
    private let wrapped: NSRegularExpression?
    private static let gap = #"[ \t　]{0,8}(?:\r\n|[\r\n\u2028])[ \t　]{0,8}|[ 　]{1,3}"#
    private static let separator = try! NSRegularExpression(pattern: #"(?<=\p{Han})(?:"# + gap + #")(?=\p{Han})"#)

    public static func isHan(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: return true
        default: return false
        }
    }
    /// Some PDF font maps emit Kangxi radicals (e.g. U+2F00) in place of the corresponding ideograph.
    /// They are all one-to-one BMP mappings, so PDFKit selection offsets stay valid.
    public static func pdfText(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0x2F00...0x2FD5).contains($0.value) }) else { return text }
        var result = ""
        for scalar in text.unicodeScalars {
            if (0x2F00...0x2FD5).contains(scalar.value) {
                result += String(scalar).precomposedStringWithCompatibilityMapping
            } else { result.unicodeScalars.append(scalar) }
        }
        return result
    }
    public static func joined(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isHan) else { return text }
        let source = text as NSString
        var output = "", start = 0
        separator.enumerateMatches(in: text, range: NSRange(location: 0, length: source.length)) { match, _, _ in
            guard let range = match?.range else { return }
            output += source.substring(with: NSRange(location: start, length: range.location - start))
            start = NSMaxRange(range)
        }
        guard start > 0 else { return text }
        output += source.substring(from: start)
        return output
    }
    public init(_ text: String, sensitive: Bool = false) {
        self.text = text
        options = sensitive ? [] : [.caseInsensitive, .diacriticInsensitive]
        guard text.utf8.count <= 1024, text.unicodeScalars.contains(where: Self.isHan) else { wrapped = nil; return }
        var pattern = "", previousHan = false, hasPair = false
        for scalar in text.unicodeScalars {
            let han = Self.isHan(scalar)
            if previousHan && han { pattern += "(?:" + Self.gap + ")?"; hasPair = true }
            pattern += NSRegularExpression.escapedPattern(for: String(scalar))
            previousHan = han
        }
        wrapped = hasPair ? try? NSRegularExpression(pattern: pattern, options: sensitive ? [] : .caseInsensitive) : nil
    }
    public func ranges(in text: String, limit: Int = 1) -> [NSRange] {
        guard !self.text.isEmpty, limit > 0 else { return [] }
        let source = text as NSString
        var found = [NSRange](), range = NSRange(location: 0, length: source.length)
        if let wrapped {
            wrapped.enumerateMatches(in: text, range: range) { match, _, stop in
                if let match { found.append(match.range) }
                if found.count == limit { stop.pointee = true }
            }
            if !found.isEmpty { return found }
        }
        while range.length > 0 && found.count < limit {
            let match = source.range(of: self.text, options: options, range: range)
            guard match.location != NSNotFound, match.length > 0 else { break }
            found.append(match); range = NSRange(location: NSMaxRange(match), length: source.length - NSMaxRange(match))
        }
        return found
    }
}
