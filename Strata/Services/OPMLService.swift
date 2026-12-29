import Foundation

enum OPMLService {
    private static let maxPrettyPrintIndent = 64

    enum ParseError: LocalizedError {
        case invalidXML
        case invalidOutline
        case emptyImport

        var errorDescription: String? {
            switch self {
            case .invalidXML: return "The XML is incomplete or malformed."
            case .invalidOutline: return "Expected an OPML document with a body containing outline items."
            case .emptyImport: return "This export contains no outline items."
            }
        }
    }

    enum ParseMode {
        case standard
        case workflowy
    }

    // MARK: - Parse

    static func parse(data: Data) throws -> OutlineNode {
        try parse(data: data, mode: .standard)
    }

    static func parse(data: Data, mode: ParseMode) throws -> OutlineNode {
        let parser = OPMLParser(data: data, mode: mode)
        return try parser.parse()
    }

    // MARK: - Serialize

    static func serialize(root: OutlineNode) -> Data {
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        xml.reserveCapacity(max(4_096, estimatedSerializedSize(root: root)))
        xml += "<opml version=\"2.0\">\n"
        xml += "  <head>\n"
        xml += "    <title>\(escapeXML(root.text))</title>\n"
        xml += "  </head>\n"
        xml += "  <body>\n"
        serializeChildren(root.children, indent: 2, into: &xml)
        xml += "  </body>\n"
        xml += "</opml>\n"
        return xml.data(using: .utf8) ?? Data()
    }

    private static func estimatedSerializedSize(root: OutlineNode) -> Int {
        var total = 160 + root.text.utf8.count

        var stack = root.children.reversed().map { (node: $0, depth: 2) }
        while let item = stack.popLast() {
            total += 64 + (min(item.depth, maxPrettyPrintIndent) * 4) + item.node.text.utf8.count + item.node.note.utf8.count
            total += item.node.formatting.count * 80
            for child in item.node.children.reversed() {
                stack.append((child, item.depth + 1))
            }
        }

        return total
    }

    private enum SerializeEvent {
        case node(OutlineNode, Int)
        case close(Int)
    }

    private static func serializeChildren(_ children: [OutlineNode], indent: Int, into xml: inout String) {
        var stack = children.reversed().map { SerializeEvent.node($0, indent) }

        while let event = stack.popLast() {
            switch event {
            case let .node(node, depth):
                let pad = String(repeating: "  ", count: min(depth, maxPrettyPrintIndent))
                let attrs = outlineAttributes(for: node)

                if node.children.isEmpty {
                    xml += "\(pad)<outline \(attrs)/>\n"
                } else {
                    xml += "\(pad)<outline \(attrs)>\n"
                    stack.append(.close(depth))
                    for child in node.children.reversed() {
                        stack.append(.node(child, depth + 1))
                    }
                }
            case let .close(depth):
                let pad = String(repeating: "  ", count: min(depth, maxPrettyPrintIndent))
                xml += "\(pad)</outline>\n"
            }
        }
    }

    private static func outlineAttributes(for node: OutlineNode) -> String {
        var attrs = "text=\"\(escapeXML(node.text))\""

        let formatting = node.formatting.normalized(forTextLength: (node.text as NSString).length)
        if !formatting.isEmpty,
           let data = try? JSONEncoder().encode(formatting),
           let json = String(data: data, encoding: .utf8) {
            attrs += " _strata_formatting=\"\(escapeXML(json))\""
        }
        if !node.note.isEmpty {
            attrs += " _note=\"\(escapeXML(node.note))\""
        }
        if node.isDone {
            attrs += " _complete=\"true\""
        }
        if !node.isExpanded && !node.children.isEmpty {
            attrs += " _collapsed=\"true\""
        }

        return attrs
    }

    private static func escapeXML(_ string: String) -> String {
        guard string.rangeOfCharacter(from: xmlEscapedCharacters) != nil else {
            return string
        }

        return string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
            .replacingOccurrences(of: "\n", with: "&#10;")
            .replacingOccurrences(of: "\r", with: "&#13;")
            .replacingOccurrences(of: "\t", with: "&#9;")
    }

    private static let xmlEscapedCharacters = CharacterSet(charactersIn: "&<>\"'\n\r\t")
}

// MARK: - XML Parser

private class OPMLParser: NSObject, XMLParserDelegate {
    private let data: Data
    private let mode: OPMLService.ParseMode
    private var root: OutlineNode
    private var nodeStack: [OutlineNode] = []
    private var depth = 0
    private var sawBody = false
    private var invalidStructure = false
    private var inBody = false
    private var inHead = false
    private var inTitle = false
    private var sawTitle = false
    private var titleBuffer = ""

    init(data: Data, mode: OPMLService.ParseMode) {
        self.data = data
        self.mode = mode
        self.root = OutlineNode(text: "Home")
        super.init()
    }

    func parse() throws -> OutlineNode {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldResolveExternalEntities = false
        let success = parser.parse()
        guard !invalidStructure else { throw OPMLService.ParseError.invalidOutline }
        guard success, parser.parserError == nil, depth == 0 else {
            throw OPMLService.ParseError.invalidXML
        }
        guard sawBody else { throw OPMLService.ParseError.invalidOutline }
        if mode == .workflowy && root.children.isEmpty { throw OPMLService.ParseError.emptyImport }
        if sawTitle {
            root.text = titleBuffer
        }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes attributeDict: [String: String] = [:]) {
        depth += 1
        if (depth == 1 && elementName != "opml") ||
            (elementName == "body" && (depth != 2 || sawBody)) ||
            (elementName == "outline" && (!inBody || depth != nodeStack.count + 2)) ||
            (mode == .workflowy && inBody && elementName != "outline") {
            invalidStructure = true
            parser.abortParsing()
            return
        }
        if depth == 2 && elementName == "head" {
            inHead = true
            return
        }
        if depth == 3 && inHead && elementName == "title" {
            sawTitle = true
            inTitle = true
            titleBuffer = ""
            return
        }
        if elementName == "body" {
            sawBody = true
            inBody = true
            nodeStack = [root]
            return
        }

        guard inBody, elementName == "outline" else { return }

        if mode == .workflowy && attributeDict["text"] == nil && attributeDict["title"] == nil &&
            attributeDict["_note"] == nil && attributeDict["note"] == nil {
            invalidStructure = true
            parser.abortParsing()
            return
        }
        let rawText = attributeDict["text"] ?? attributeDict["title"] ?? ""
        let importedNodeText = importedText(from: rawText)
        let text = importedNodeText.text
        var formatting: [TextFormattingSpan]
        if let json = attributeDict["_strata_formatting"],
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([TextFormattingSpan].self, from: data) {
            formatting = decoded.normalized(forTextLength: (text as NSString).length)
        } else {
            formatting = importedNodeText.formatting
        }
        let rawNote = attributeDict["_note"] ?? attributeDict["note"] ?? ""
        let note = importedText(from: rawNote, isNote: true).text
        let isDone = isTruthy(attributeDict["_complete"]) ||
            isTruthy(attributeDict["complete"]) ||
            isTruthy(attributeDict["completed"]) ||
            isTruthy(attributeDict["_completed"])
        let isCollapsed = isTruthy(attributeDict["_collapsed"])

        let node = OutlineNode(
            text: text,
            formatting: formatting,
            note: note,
            isDone: isDone,
            isExpanded: !isCollapsed
        )

        if let currentParent = nodeStack.last {
            node.parent = currentParent
            currentParent.children.append(node)
        }

        nodeStack.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inTitle {
            titleBuffer += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        defer { depth -= 1 }
        if depth == 3 && elementName == "title" && inHead {
            inTitle = false
            return
        }
        if depth == 2 && elementName == "head" {
            inHead = false
            return
        }
        if elementName == "body" {
            inBody = false
            return
        }
        if inBody && elementName == "outline" {
            if nodeStack.count > 1 { nodeStack.removeLast() }
        }
    }

    private func importedText(from rawText: String, isNote: Bool = false) -> (text: String, formatting: [TextFormattingSpan]) {
        switch mode {
        case .standard:
            return (rawText, [])
        case .workflowy:
            return parseInlineHTMLMarkup(rawText, isNote: isNote)
        }
    }

    private func isTruthy(_ value: String?) -> Bool {
        guard let value else { return false }
        switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "yes", "1", "done", "completed":
            return true
        default:
            return false
        }
    }

    private struct ParsedTag {
        let name: String
        let isClosing: Bool
        let isSelfClosing: Bool
        let attributes: [String: String]
    }

    // XMLParser has already decoded the XML layer. Tokenize first, then decode
    // entities in text runs so a literal "&lt;b&gt;" never becomes markup.
    private static let tagPattern = try! NSRegularExpression(
        pattern: #"</?(?:b|strong|i|em|u|mark|span|a|br|time|code|s|strike|del|mention)(?=[\s/>])(?:[^<>"']|"[^"]*"|'[^']*')*>"#,
        options: .caseInsensitive
    )
    private static let entityPattern = try! NSRegularExpression(
        pattern: #"&(?:lt|gt|amp|quot|apos|nbsp|#[0-9]{1,8}|#[xX][0-9a-fA-F]{1,8});"#
    )

    private func decodeEntities(_ string: String) -> String {
        guard string.contains("&") else { return string }
        let source = string as NSString
        var output = ""
        var start = 0
        Self.entityPattern.enumerateMatches(in: string, range: NSRange(location: 0, length: source.length)) { match, _, _ in
            guard let range = match?.range else { return }
            let entity = source.substring(with: range)
            let replacement: String
            switch entity {
            case "&lt;": replacement = "<"
            case "&gt;": replacement = ">"
            case "&amp;": replacement = "&"
            case "&quot;": replacement = "\""
            case "&apos;": replacement = "'"
            case "&nbsp;": replacement = "\u{00a0}"
            default:
                let digits = entity.dropFirst(2).dropLast()
                let hex = digits.first == "x" || digits.first == "X"
                guard let value = UInt32(digits.dropFirst(hex ? 1 : 0), radix: hex ? 16 : 10),
                      let scalar = UnicodeScalar(value),
                      value == 9 || value == 10 || value == 13 || (value >= 32 && value != 0xfffe && value != 0xffff)
                else { return }
                replacement = String(scalar)
            }
            output += source.substring(with: NSRange(location: start, length: range.location - start))
            output += replacement
            start = NSMaxRange(range)
        }
        return output + source.substring(from: start)
    }

    private func parseInlineHTMLMarkup(_ source: String, isNote: Bool) -> (text: String, formatting: [TextFormattingSpan]) {
        guard source.contains("<") else { return (decodeEntities(source), []) }
        let input = source as NSString
        var text = ""
        var formatting: [TextFormattingSpan] = []
        var openTags: [(tag: ParsedTag, start: Int)] = []
        var cursor = 0

        func close(_ tag: ParsedTag, from start: Int) {
            let length = text.utf16.count - start
            let href = tag.attributes["href"]
            if tag.name == "mention", let id = tag.attributes["id"], start <= text.utf16.count,
               (text as NSString).substring(from: start).trimmingCharacters(in: .whitespaces).isEmpty {
                text = (text as NSString).substring(to: start) + "@" + id
                return
            }
            guard length > 0 else { return }
            if isNote {
                // Strata notes are plain text. Keep a labeled link's destination.
                if tag.name == "a", let href, !href.isEmpty, (text as NSString).substring(from: start) != href {
                    text += " (\(href))"
                }
                return
            }
            for kind in formattingKinds(for: tag.name, attributes: tag.attributes) {
                formatting.append(TextFormattingSpan(kind: kind, location: start, length: length,
                                                     url: kind == .link ? href : nil))
            }
        }

        for match in Self.tagPattern.matches(in: source, range: NSRange(location: 0, length: input.length)) {
            let range = match.range
            text += decodeEntities(input.substring(with: NSRange(location: cursor, length: range.location - cursor)))
            cursor = NSMaxRange(range)
            let raw = input.substring(with: range).dropFirst().dropLast()
            guard let tag = parseTag(raw) else { continue }
            if tag.name == "br" {
                text += "\n"
            } else if tag.isClosing {
                if let index = openTags.lastIndex(where: { $0.tag.name == tag.name }) {
                    let opening = openTags.remove(at: index)
                    close(opening.tag, from: opening.start)
                }
            } else if !tag.isSelfClosing {
                openTags.append((tag, text.utf16.count))
            }
        }
        text += decodeEntities(input.substring(from: cursor))
        for opening in openTags.reversed() { close(opening.tag, from: opening.start) }
        return (text, formatting.filter { !isWorkflowyTagLink($0, in: text) }
            .normalized(forTextLength: text.utf16.count))
    }

    private func parseTag(_ rawTag: Substring) -> ParsedTag? {
        var content = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty,
              !content.hasPrefix("!"),
              !content.hasPrefix("?") else { return nil }

        let isClosing = content.hasPrefix("/")
        if isClosing {
            content.removeFirst()
            content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let isSelfClosing = content.hasSuffix("/")
        if isSelfClosing {
            content.removeLast()
            content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let nameEnd = content.firstIndex(where: { $0.isWhitespace || $0 == "/" }) else {
            return ParsedTag(name: content.lowercased(), isClosing: isClosing, isSelfClosing: isSelfClosing, attributes: [:])
        }

        let name = String(content[..<nameEnd]).lowercased()
        let attributeSource = String(content[nameEnd...])
        return ParsedTag(
            name: name,
            isClosing: isClosing,
            isSelfClosing: isSelfClosing,
            attributes: parseAttributes(attributeSource)
        )
    }

    private func parseAttributes(_ source: String) -> [String: String] {
        var attributes: [String: String] = [:]
        var index = source.startIndex

        func skipWhitespace() {
            while index < source.endIndex, source[index].isWhitespace {
                index = source.index(after: index)
            }
        }

        while index < source.endIndex {
            skipWhitespace()
            let keyStart = index
            while index < source.endIndex,
                  !source[index].isWhitespace,
                  source[index] != "=" {
                index = source.index(after: index)
            }
            guard keyStart < index else { break }
            let key = String(source[keyStart..<index]).lowercased()
            skipWhitespace()
            guard index < source.endIndex, source[index] == "=" else {
                attributes[key] = ""
                continue
            }
            index = source.index(after: index)
            skipWhitespace()
            guard index < source.endIndex else {
                attributes[key] = ""
                break
            }

            let value: String
            if source[index] == "\"" || source[index] == "'" {
                let quote = source[index]
                index = source.index(after: index)
                let valueStart = index
                while index < source.endIndex, source[index] != quote {
                    index = source.index(after: index)
                }
                value = String(source[valueStart..<index])
                if index < source.endIndex {
                    index = source.index(after: index)
                }
            } else {
                let valueStart = index
                while index < source.endIndex, !source[index].isWhitespace {
                    index = source.index(after: index)
                }
                value = String(source[valueStart..<index])
            }
            attributes[key] = decodeEntities(value)
        }

        return attributes
    }

    private func formattingKinds(for tagName: String, attributes: [String: String]) -> [TextFormattingKind] {
        switch tagName {
        case "b", "strong":
            return [.bold]
        case "i", "em":
            return [.italic]
        case "u":
            return [.underline]
        case "mark":
            let classes = attributes["class"]?.split(separator: " ") ?? []
            return classes.contains(where: { $0.hasPrefix("c-") }) ? [] : [.highlight]
        case "span":
            let style = attributes["style"]?.lowercased() ?? ""
            let cssClass = attributes["class"]?.lowercased() ?? ""
            var kinds: [TextFormattingKind] = []
            if style.contains("font-weight") && (style.contains("bold") || style.contains("700")) {
                kinds.append(.bold)
            }
            if style.contains("font-style") && style.contains("italic") {
                kinds.append(.italic)
            }
            if style.contains("text-decoration") && style.contains("underline") {
                kinds.append(.underline)
            }
            if style.contains("background") || cssClass.contains("highlight") {
                kinds.append(.highlight)
            }
            return kinds
        case "a":
            return attributes["href"] == nil ? [] : [.link]
        default:
            return []
        }
    }

    private func isWorkflowyTagLink(_ span: TextFormattingSpan, in text: String) -> Bool {
        guard span.kind == .link else { return false }
        let textLength = (text as NSString).length
        guard span.location >= 0,
              span.length > 1,
              span.location + span.length <= textLength else { return false }

        let value = (text as NSString).substring(with: NSRange(location: span.location, length: span.length))
        guard value.first == "#" || value.first == "@" else { return false }
        return value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
    }

}
