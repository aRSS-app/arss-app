import Foundation

/// An episode's description, reduced from its feed's HTML to text, lists and web links.
/// Feeds are untrusted, so anything else (scripts, images, forms) is left out rather than cleaned up.
struct ShowNotes: Equatable, Sendable {
    enum Target: Equatable, Sendable {
        case web(URL)
        /// A time in the episode, in seconds.
        case time(Double)
    }

    struct Span: Equatable, Sendable {
        var text: String
        var isBold = false
        var target: Target?
    }

    struct Line: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case text, heading
            /// How deep in lists it is, from 1, and its bullet or number if it's the start of an item.
            case item(Int, String?)
        }

        var kind = Kind.text
        var spans: [Span] = []
        /// Whether there's a gap above it, rather than only a new line.
        var startsParagraph = true

        var text: String { spans.map(\.text).joined() }
    }

    private(set) var lines: [Line] = []

    /// `duration` rules out times that can't be in the episode. Zero if it isn't known.
    init(_ source: String, duration: Double = 0) {
        var reader = Reader()
        reader.read(String(source.prefix(100_000)))
        lines = reader.lines.map { Self.shortened(Self.linked($0, duration)) }
    }

    /// Links written out in full lose the parts nobody reads.
    private static func shortened(_ line: Line) -> Line {
        var new = line
        for index in new.spans.indices {
            guard case .web = new.spans[index].target, let match = new.spans[index].text.wholeMatch(of: /https?:\/\/(?:www\.)?(\S+?)\/?/.ignoresCase()) else { continue }
            new.spans[index].text = String(match.output.1)
        }
        return new
    }

    // MARK: Links that are only written as text

    private static func linked(_ line: Line, _ duration: Double) -> Line {
        var new = line
        new.spans = line.spans.enumerated().flatMap { index, span -> [Span] in
            guard span.target == nil else { return [span] }
            let text = span.text
            var found: [(Range<String.Index>, Target)] = times(in: text, atStart: index == 0, duration).map { ($0, .time($1)) }
            let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
            for match in detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
                guard let url = match.url.flatMap(web), let range = Range(match.range, in: text), !found.contains(where: { $0.0.overlaps(range) }) else { continue }
                found.append((range, .web(url)))
            }
            var spans: [Span] = [], place = text.startIndex
            for (range, target) in found.sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
                if place < range.lowerBound { spans.append(Span(text: String(text[place..<range.lowerBound]), isBold: span.isBold)) }
                spans.append(Span(text: String(text[range]), isBold: span.isBold, target: target))
                place = range.upperBound
            }
            if place < text.endIndex { spans.append(Span(text: String(text[place...]), isBold: span.isBold)) }
            return spans
        }
        return new
    }

    /// Times that start a line or are in brackets, which is how shows list their chapters. Others are often the time of day.
    private static func times(in text: String, atStart: Bool, _ duration: Double) -> [(Range<String.Index>, Double)] {
        var found = text.matches(of: /[(\[]((?:\d{1,2}:)?\d{1,2}:\d{2})[)\]]/).map { $0.output.1 }
        if atStart, let first = text.firstMatch(of: /^\s*((?:\d{1,2}:)?\d{1,2}:\d{2})\b(?!\s*[ap]\.?m)/.ignoresCase()) { found.append(first.output.1) }
        return found.compactMap { time in
            let seconds = Feed.seconds(String(time))
            return duration == 0 || seconds < duration ? (time.startIndex..<time.endIndex, seconds) : nil
        }
    }

    fileprivate static func web(_ url: URL) -> URL? { ["http", "https"].contains(url.scheme?.lowercased()) && url.host() != nil ? url : nil }

    // MARK: Reading HTML

    private struct Reader {
        var lines: [Line] = []
        private var line = Line()
        private var bold = 0
        private var link: URL?
        /// The lists being read, each with the number of its next item. Nil for bullets.
        private var lists: [Int?] = []
        private var gap = true
        private var isAfterLink = false

        mutating func read(_ source: String) {
            var html = source
                .replacing(/(?s)<!--.*?-->/, with: "")
                .replacing(/(?s)<(script|style|iframe|head)\b.*?<\/\1\s*>/.ignoresCase(), with: "")
            // Without any layout tags, the line breaks are the layout.
            let isPlain = html.firstMatch(of: /<(p|br|div|li|h[1-6])\b/.ignoresCase()) == nil
            // A list of links is sometimes only addresses, one to a line.
            if !isPlain { html = html.replacing(/(https?:\/\/[^\s<>"']+)[^\S\n]*\n/) { "\($0.output.1)<br>" } }
            var place = html.startIndex
            for match in html.matches(of: /<(\/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>/) {
                add(html[place..<match.range.lowerBound], isPlain)
                tag(match.output.2.lowercased(), closes: !match.output.1.isEmpty, match.output.3)
                place = match.range.upperBound
            }
            add(html[place...], isPlain)
            end(paragraph: true)
        }

        private mutating func add(_ text: Substring, _ isPlain: Bool) {
            // Chapter lists sometimes rely on line breaks that HTML would ignore.
            let parts = isPlain
                ? text.split(separator: /\r?\n/, omittingEmptySubsequences: false)
                : text.split(separator: /\s*\n\s*(?=[(\[]?\d{1,2}:\d{2})/, omittingEmptySubsequences: false)
            // So do lists of links, one to a line.
            if isAfterLink, !isPlain, text.prefixMatch(of: /[^\S\n]*\n/) != nil { end(paragraph: false) }
            isAfterLink = false
            for (index, part) in parts.enumerated() {
                if index > 0 { end(paragraph: isPlain && part.allSatisfy(\.isWhitespace)) }
                var text = ShowNotes.decode(String(part)).replacing(/[\s\u{00A0}]+/, with: " ")
                if text.hasPrefix(" "), line.spans.last?.text.hasSuffix(" ") ?? true { text.removeFirst() }
                guard !text.isEmpty else { continue }
                line.spans.append(Span(text: text, isBold: bold > 0, target: link.map { .web($0) }))
            }
        }

        private mutating func tag(_ name: String, closes: Bool, _ attributes: Substring) {
            switch name {
            case "br": end(paragraph: false)
            case "b", "strong": bold = max(0, bold + (closes ? -1 : 1))
            case "a":
                let address = attributes.firstMatch(of: /href\s*=\s*(?:"([^"]*)"|'([^']*)')/.ignoresCase()).map { $0.output.1 ?? $0.output.2 ?? "" }
                isAfterLink = closes
                link = closes ? nil : address.flatMap { URL(string: ShowNotes.decode(String($0)).trimmingCharacters(in: .whitespacesAndNewlines)) }.flatMap(ShowNotes.web)
            case "h1", "h2", "h3", "h4", "h5", "h6":
                end(paragraph: true)
                if !closes { line.kind = .heading }
            case "ul", "ol":
                end(paragraph: lists.isEmpty)
                if !closes { lists.append(name == "ol" ? 1 : nil) } else if !lists.isEmpty { lists.removeLast() }
                // A closed list inside another carries on with the outer one's items.
                if closes, lists.isEmpty { gap = true }
                line.kind = lists.isEmpty ? .text : .item(lists.count, nil)
            case "li":
                end(paragraph: false)
                guard !closes else { break }
                if lists.isEmpty { lists.append(nil) }
                let number = lists[lists.count - 1]
                line.kind = .item(lists.count, number.map { "\($0)." } ?? "•")
                if let number { lists[lists.count - 1] = number + 1 }
            case "p", "div", "blockquote", "section", "article", "table", "tr", "hr", "pre":
                // Paragraphs inside a list item shouldn't push the list apart, or lose its bullet.
                if line.spans.isEmpty, !lists.isEmpty { break }
                end(paragraph: lists.isEmpty)
            default: break
            }
        }

        /// Finishes the current line. Empty ones only leave a gap.
        private mutating func end(paragraph: Bool) {
            if let last = line.spans.indices.last {
                while line.spans[last].text.last?.isWhitespace == true { line.spans[last].text.removeLast() }
            }
            line.spans.removeAll { $0.text.isEmpty }
            if line.spans.isEmpty {
                // Two breaks in a row are a gap.
                if !lines.isEmpty { gap = true }
            } else {
                line.startsParagraph = gap
                lines.append(line)
                gap = paragraph
            }
            line = Line(kind: lists.isEmpty ? .text : .item(lists.count, nil))
        }
    }

    private static let entities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "hellip": "…", "mdash": "—", "ndash": "–",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·", "copy": "©", "reg": "®", "trade": "™",
        "pound": "£", "euro": "€", "deg": "°", "times": "×", "eacute": "é", "egrave": "è", "agrave": "à", "uuml": "ü", "ouml": "ö", "auml": "ä", "ccedil": "ç", "ntilde": "ñ",
    ]

    fileprivate static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text.replacing(/&(?:#(\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|([a-zA-Z]+));/) { match in
            let (whole, decimal, hex, name) = match.output
            if let name { return entities[String(name)] ?? String(whole) }
            let code = decimal.flatMap { UInt32($0) } ?? hex.flatMap { UInt32($0, radix: 16) }
            return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(whole)
        }
    }
}
