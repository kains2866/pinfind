import AppKit
import Foundation
import Vision
import PDFKit
import ImageIO
import Darwin
import PinfindApp
import PinfindCore

struct ExtractedContent { var text: String; var category: String; var note = ""; var segments: [ContentTextSegment] = [] }
enum ExtractionFailure: String, Error { case unsupported, tooLarge, unavailable, encrypted, cancelled, malformed, timeout, noText }

struct ContentExtractor {
    static let imageTypes = ContentFileFormats.images
    static let textTypes = ContentFileFormats.text
    static let documentTypes = ContentFileFormats.documents
    static let maxBytes = Int64(ContentFileFormats.maximumBytes)
    static let maxCharacters = 2_000_000
    private static let textBytes = 8 * 1024 * 1024
    private static let pdfPages = 5_000
    /// One resumable document for the serial indexer. Manual previews never share partial text.
    final class PDFProgress {
        var key = "", parts = [String](), segments = [ContentTextSegment]()
        var offset = 0, scanned = 0, length = 0, limited = false
        func reset() { key = ""; parts = []; segments = []; offset = 0; scanned = 0; length = 0; limited = false }
    }
    var progress: PDFProgress? = nil
    static func supports(_ ext: String, options: ExtractionOptions) -> Bool {
        (options.documents && documentTypes.contains(ext)) || ((options.images || options.labels) && imageTypes.contains(ext))
    }
    static func stamp(_ url: URL) throws -> String {
        guard let s = LocalFileAccess.metadata(url.path) else { throw ExtractionFailure.unavailable }
        guard s.st_size <= maxBytes else { throw ExtractionFailure.tooLarge }
        return "\(s.st_dev):\(s.st_ino):\(s.st_size):\(s.st_mtimespec.tv_sec):\(s.st_mtimespec.tv_nsec)"
    }
    func extract(_ url: URL, options: ExtractionOptions, cancelled: () -> Bool = { false }) throws -> ExtractedContent {
        let stamp = try Self.stamp(url)
        if cancelled() { throw ExtractionFailure.cancelled }
        let ext = url.pathExtension.lowercased()
        guard Self.supports(ext, options: options) else { throw ExtractionFailure.unsupported }
        var result: ExtractedContent
        if Self.imageTypes.contains(ext) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: 4096, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { throw ExtractionFailure.malformed }
            var parts = [String](), failures = [String]()
            if options.images {
                do { parts.append(try recognize(cg)) } catch { failures.append("ocr-failed") }
            }
            if !cancelled(), options.labels {
                do { parts.append(try classify(cg)) } catch { failures.append("labels-failed") }
            }
            result = ExtractedContent(text: parts.joined(separator: "\n"), category: "image", note: failures.joined(separator: ","))
        } else if ext == "pdf" {
            result = try pdf(url, key: stamp + "#" + options.fingerprint, ocr: options.images, cancelled: cancelled)
        } else if ["docx", "pptx", "xlsx", "odt", "ods", "odp"].contains(ext) {
            result = try office(url, cancelled: cancelled)
        } else if ContentFileFormats.imported.contains(ext) {
            result = try Self.importDocument(url, cancelled: cancelled)
        } else if ["rtf", "doc"].contains(ext) {
            let data = try Self.command("/usr/bin/textutil", ["-convert", "txt", "-stdout", url.path], maxOutput: Self.textBytes, cancelled: cancelled)
            result = ExtractedContent(text: String(decoding: data, as: UTF8.self), category: "document")
        } else {
            let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
            var data = Data()
            while data.count <= Self.textBytes {
                if cancelled() { throw ExtractionFailure.cancelled }
                let chunkSize = min(128 * 1024, Self.textBytes + 1 - data.count)
                guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
                data.append(chunk)
            }
            let limited = data.count > Self.textBytes
            let nextByte = limited ? data.removeLast() : nil
            var text: String
            if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
                // The even byte limit can fall between the halves of a surrogate pair.
                if limited {
                    let highByte = data[data.endIndex - (data.first == 0xff ? 1 : 2)]
                    if (0xd8...0xdb).contains(highByte) { data.removeLast(2) }
                }
                text = String(data: data, encoding: .utf16) ?? ""
            } else {
                // Only a continuation *after* the cap indicates a split UTF-8 scalar.
                if let nextByte, nextByte & 0xc0 == 0x80,
                   let lead = data.suffix(3).lastIndex(where: { $0 & 0xc0 != 0x80 }),
                   (0xc2...0xf4).contains(data[lead]) {
                    let width = data[lead] < 0xe0 ? 2 : (data[lead] < 0xf0 ? 3 : 4)
                    if data.endIndex - lead < width { data.removeSubrange(lead...) }
                }
                text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
            }
            if ["html", "htm"].contains(ext) {
                text = text.replacingOccurrences(of: "(?is)<(script|style)\\b[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
                    .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                    .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
                    .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            }
            result = ExtractedContent(text: text, category: "document", note: limited ? "text-byte-limit" : "")
        }
        if cancelled() { throw ExtractionFailure.cancelled }
        result.text = result.text.replacingOccurrences(of: "\0", with: " ").precomposedStringWithCanonicalMapping
        if result.text.count > Self.maxCharacters { result.text = String(result.text.prefix(Self.maxCharacters)); result.note = "text-limit" }
        if result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && result.note.isEmpty { result.note = "no-text" }
        let length = (result.text as NSString).length
        result.segments = result.segments.filter { $0.offset < length }.map { ContentTextSegment(offset: $0.offset, length: min($0.length, length - $0.offset), page: $0.page) }
        return result
    }
    private func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate; request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
    private func classify(_ image: CGImage) throws -> String {
        let request = VNClassifyImageRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        let aliases = ["cat": "猫", "dog": "狗", "food": "食物 美食", "flower": "花", "plant": "植物", "tree": "树",
                       "beach": "海滩", "ocean": "海洋", "mountain": "山", "sky": "天空", "car": "汽车", "building": "建筑",
                       "bird": "鸟", "person": "人物", "animal": "动物", "landscape": "风景", "city": "城市", "document": "文档"]
        return (request.results ?? []).filter { $0.confidence >= 0.2 }.prefix(12).map {
            let label = $0.identifier.replacingOccurrences(of: "_", with: " ")
            let chinese = label.split(separator: " ").compactMap { aliases[String($0)] }.joined(separator: " ")
            return label + (chinese.isEmpty ? "" : " " + chinese)
        }.joined(separator: " · ")
    }
    private func pdf(_ url: URL, key: String, ocr: Bool, cancelled: () -> Bool) throws -> ExtractedContent {
        guard let document = PDFDocument(url: url) else { throw ExtractionFailure.malformed }
        guard !document.isLocked else { throw ExtractionFailure.encrypted }
        let state = progress ?? PDFProgress(), total = min(Self.pdfPages, document.pageCount)
        if state.key != key || state.parts.count > total { state.reset(); state.key = key; state.limited = total < document.pageCount }
        for i in state.parts.count..<total {
            if cancelled() { throw ExtractionFailure.cancelled }
            let text: String = try autoreleasepool {
                guard let page = document.page(at: i) else { state.limited = true; return "" }
                var text = page.string ?? ""
                if ocr && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    guard state.scanned < 20 else { state.limited = true; return "" }
                    state.scanned += 1
                    let bounds = page.bounds(for: .mediaBox), scale = min(2, 2048 / max(1, max(bounds.width, bounds.height)))
                    let size = NSSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
                    let bitmap = page.thumbnail(of: size, for: .mediaBox)
                    guard let cg = bitmap.cgImage(forProposedRect: nil, context: nil, hints: nil) else { state.limited = true; return "" }
                    text = try recognize(cg)
                }
                return ContentNeedle.pdfText(text).replacingOccurrences(of: "\0", with: " ").precomposedStringWithCanonicalMapping
            }
            state.segments.append(ContentTextSegment(offset: state.offset, length: text.utf16.count, page: i + 1))
            state.offset += text.utf16.count + 2
            state.parts.append(text); state.length += text.count + (i > 0 ? 2 : 0)
            if state.length >= Self.maxCharacters { state.limited = true; break }
        }
        defer { state.reset() }
        // A blank line keeps wrapped Chinese words from spanning two physical pages.
        return ExtractedContent(text: state.parts.joined(separator: "\n\n"), category: "document", note: state.limited ? "pdf-limit" : "", segments: state.segments)
    }
    /// Use the system document importer in test mode, without adding the file to Spotlight.
    static func importDocument(_ url: URL, cancelled: () -> Bool) throws -> ExtractedContent {
        guard LocalFileAccess.metadata(url.path) != nil else { throw ExtractionFailure.unavailable }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pinfind-import-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appendingPathComponent("attributes.plist")
        _ = try command("/usr/bin/mdimport", ["-t", "-o", output.path, url.path], maxOutput: 65536, cancelled: cancelled)
        guard let metadata = LocalFileAccess.metadata(output.path), metadata.st_size <= 24 * 1024 * 1024,
              let attributes = try PropertyListSerialization.propertyList(from: Data(contentsOf: output), format: nil) as? [String: Any],
              let text = attributes["kMDItemTextContent"] as? String else { throw ExtractionFailure.unsupported }
        return ExtractedContent(text: text, category: "document")
    }
    private func office(_ url: URL, cancelled: () -> Bool) throws -> ExtractedContent {
        let names = String(decoding: try Self.command("/usr/bin/unzip", ["-Z1", url.path], maxOutput: 1024 * 1024, cancelled: cancelled), as: UTF8.self).split(separator: "\n").map(String.init)
        let members = names.filter {
            $0 == "word/document.xml" || $0.hasPrefix("word/header") || $0.hasPrefix("word/footer") ||
            $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") ||
            $0.hasPrefix("ppt/notesSlides/notesSlide") && $0.hasSuffix(".xml") ||
            $0 == "xl/sharedStrings.xml" || $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") || $0 == "content.xml"
        }.sorted { $0.compare($1, options: .numeric) == .orderedAscending }
        guard !members.isEmpty else { throw ExtractionFailure.malformed }
        var parts = [String](), total = 0, remaining = 64 * 1024 * 1024, limited = members.count > 512
        func escapeGlob(_ member: String) -> String {
            var escaped = ""
            escaped.reserveCapacity(member.count)
            for ch in member {
                if ch == "\\" || ch == "[" || ch == "]" || ch == "*" || ch == "?" { escaped.append("\\") }
                escaped.append(ch)
            }
            return escaped
        }
        for member in members.prefix(512) {
            if cancelled() { throw ExtractionFailure.cancelled }
            if remaining <= 0 { limited = true; break }
            do {
                let text = try withoutActuallyEscaping(cancelled) { check in
                    try autoreleasepool { () throws -> String in
                        let data = try Self.command("/usr/bin/unzip", ["-p", url.path, escapeGlob(member)], maxOutput: min(remaining, 32 * 1024 * 1024), cancelled: check)
                        remaining -= data.count
                        let delegate = OfficeXMLText(limit: Self.maxCharacters - total, cancelled: check), parser = XMLParser(data: data)
                        parser.shouldProcessNamespaces = true; parser.shouldResolveExternalEntities = false; parser.delegate = delegate
                        let success = parser.parse()
                        if check() { throw ExtractionFailure.cancelled }
                        guard success || delegate.length >= delegate.limit else { throw ExtractionFailure.malformed }
                        return delegate.output
                    }
                }
                parts.append(text); total += text.count
                if total >= Self.maxCharacters { limited = true; break }
            } catch ExtractionFailure.tooLarge {
                guard !parts.isEmpty else { throw ExtractionFailure.tooLarge }
                limited = true; break
            }
        }
        return ExtractedContent(text: parts.joined(separator: "\n"), category: "document", note: limited ? "office-limit" : "")
    }
    static func command(_ executable: String, _ arguments: [String], maxOutput: Int, cancelled: () -> Bool) throws -> Data {
        if cancelled() { throw ExtractionFailure.cancelled }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments
        process.standardInput = FileHandle.nullDevice; process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            if process.isRunning { kill(process.processIdentifier, SIGKILL); process.waitUntilExit() }
            try? pipe.fileHandleForReading.close()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 15
        var fd = pollfd(fd: pipe.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            if cancelled() { throw ExtractionFailure.cancelled }
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw ExtractionFailure.timeout }
            let ready = poll(&fd, 1, 100)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { throw ExtractionFailure.malformed }
            let length = Darwin.read(fd.fd, &buffer, 65536)
            if length == 0 { break }
            guard length > 0 else { throw ExtractionFailure.malformed }
            guard data.count + length <= maxOutput else { throw ExtractionFailure.tooLarge }
            data.append(contentsOf: buffer.prefix(length))
        }
        while process.isRunning {
            if cancelled() { throw ExtractionFailure.cancelled }
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw ExtractionFailure.timeout }
            Thread.sleep(forTimeInterval: 0.01)
        }
        guard process.terminationStatus == 0 else { throw ExtractionFailure.malformed }
        return data
    }
}

private final class OfficeXMLText: NSObject, XMLParserDelegate {
    var output = "", capture = 0, length = 0, events = 0
    let limit: Int, cancelled: () -> Bool
    init(limit: Int, cancelled: @escaping () -> Bool) { self.limit = limit; self.cancelled = cancelled }
    private func append(_ text: String, parser: XMLParser) {
        output += text; length += text.count
        if length >= limit { parser.abortParsing() }
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if ["t", "v", "p", "h", "span"].contains(name) { capture += 1 }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { if capture > 0 { append(string, parser: parser) } }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if ["t", "v", "p", "h", "span"].contains(name) { capture = max(0, capture - 1) }
        if ["p", "h", "row", "tr", "c", "si"].contains(name) { append("\n", parser: parser) }
        events += 1
        if events % 256 == 0 && cancelled() { parser.abortParsing() }
    }
}
