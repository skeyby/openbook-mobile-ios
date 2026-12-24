import Foundation

public enum MarkdownFormat: String, CaseIterable, Sendable {
    case bold = "**"
    case italic = "*"
    case strike = "~~"
    case code = "`"
}

/// Keep the editable runs separate from the wire representation. Never reconstruct
/// a draft from rendered Markdown (which would discard links and other source).
public struct MarkdownDraft: Equatable, Sendable {
    public struct Run: Equatable, Sendable {
        public var text: String
        public let styles: Set<MarkdownFormat>

        public init(_ text: String, _ styles: Set<MarkdownFormat> = []) {
            self.text = text
            self.styles = styles
        }
    }

    public private(set) var runs: [Run] = []

    public init(_ input: [Run]) {
        for run in input where !run.text.isEmpty {
            if runs.last?.styles == run.styles {
                runs[runs.count - 1].text += run.text
            } else {
                runs.append(run)
            }
        }
    }

    public var markdown: String {
        var result = ""
        var stack: [(style: MarkdownFormat, marker: String)] = []
        var spaces = ""
        var previousHadCodeOrStrike = false

        func transition(to styles: Set<MarkdownFormat>) {
            // Close combined emphasis as a unit around code and after a strike.
            // Otherwise a star next to a backtick or tilde can become literal.
            let closeGroup = (previousHadCodeOrStrike || styles.contains(.code))
                && stack.prefix(2).map(\.style) == [.bold, .italic]
            let separateMarkers = previousHadCodeOrStrike || styles.contains(.strike)
            previousHadCodeOrStrike = styles.contains(.code) || styles.contains(.strike)
            while closeGroup || stack.contains(where: { !styles.contains($0.style) }), let last = stack.popLast() {
                result += last.marker
            }
            result += spaces
            spaces = ""
            for style in MarkdownFormat.allCases where style != .code && styles.contains(style) {
                guard !stack.contains(where: { $0.style == style }) else { continue }
                // Keep adjacent emphasis groups unambiguous in both Foundation
                // and the web renderer, especially around strikethrough.
                let adjacent = separateMarkers && stack.isEmpty && result.hasSuffix("*")
                var marker = style.rawValue
                if style == .bold || style == .italic, adjacent || result.hasSuffix("***") {
                    marker = String(repeating: "_", count: marker.count)
                }
                result += marker
                stack.append((style, marker))
            }
        }

        // CommonMark uses the characters on either side of a delimiter to
        // distinguish opening from closing. At ambiguous intraword boundaries,
        // encode just the adjacent letter as a character reference. This adds
        // no spaces or invisible characters to the rendered text.
        func needsBoundary(_ styles: Set<MarkdownFormat>, beside neighbor: Set<MarkdownFormat>) -> Bool {
            if neighbor.contains(.code) && neighbor.count > 1 { return true }
            if styles.isEmpty && neighbor.contains(.strike) && neighbor.count > 1 { return true }
            return neighbor.contains(.bold) && neighbor.contains(.italic)
                && styles.contains(.bold) != styles.contains(.italic)
        }

        for (index, run) in runs.enumerated() {
            let escapeFirst = index > 0 && needsBoundary(run.styles, beside: runs[index - 1].styles)
                && runs[index - 1].text.last?.isWhitespace == false
            let escapeLast = index + 1 < runs.count && needsBoundary(run.styles, beside: runs[index + 1].styles)
                && runs[index + 1].text.first?.isWhitespace == false
            func reference(at position: String.Index) -> String? {
                guard (escapeFirst && position == run.text.startIndex) ||
                        (escapeLast && run.text.index(after: position) == run.text.endIndex),
                      run.text[position].isWordCharacter else { return nil }
                return run.text[position].unicodeScalars.map { "&#\($0.value);" }.joined()
            }

            if run.styles.isEmpty {
                transition(to: [])
                if escapeFirst || escapeLast {
                    for position in run.text.indices {
                        result += reference(at: position) ?? String(run.text[position])
                    }
                } else {
                    result += run.text
                }
                continue
            }
            // Never span paragraph breaks or put whitespace next to an opening/closing marker.
            var rest = run.text[...]
            while !rest.isEmpty {
                let line = rest.prefix { !$0.isNewline }
                let leading = line.prefix(while: \.isWhitespace)
                spaces += leading
                let value = line.dropFirst(leading.count)
                if let last = value.lastIndex(where: { !$0.isWhitespace }) {
                    let end = value.index(after: last)
                    transition(to: run.styles)
                    let body = value[..<end]
                    if run.styles.contains(.code) {
                        let longest = body.split(whereSeparator: { $0 != "`" }).map(\.count).max() ?? 0
                        let fence = String(repeating: "`", count: longest + 1)
                        let pad = body.first == "`" || body.last == "`" ? " " : ""
                        result += fence + pad + body + pad + fence
                    } else {
                        // Keep ordinary snake_case intact, but protect Markdown
                        // emphasis delimiters in handles such as @_alex_@example.org.
                        for index in body.indices {
                            if let encoded = reference(at: index) {
                                result += encoded
                                continue
                            }
                            let character = body[index]
                            if character == "_" {
                                let next = body.index(after: index)
                                let insideWord = index != body.startIndex && next != body.endIndex
                                    && body[body.index(before: index)].isWordCharacter && body[next].isWordCharacter
                                if !insideWord { result += "\\" }
                            }
                            if "\\*~&<`".contains(character) { result += "\\" }
                            result.append(character)
                        }
                    }
                    spaces += value[end...]
                }
                rest = rest[line.endIndex...]
                if let newline = rest.first {
                    transition(to: [])
                    result.append(newline)
                    rest = rest.dropFirst()
                }
            }
        }
        transition(to: [])
        return result
    }
}

private extension Character {
    var isWordCharacter: Bool { isLetter || isNumber }
}
