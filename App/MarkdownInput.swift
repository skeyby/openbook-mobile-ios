import SwiftUI
import OpenBookCore

#if os(iOS)
private typealias EditorFont = UIFont
private typealias EditorColor = UIColor
#else
private typealias EditorFont = NSFont
private typealias EditorColor = NSColor
#endif

private typealias Attributes = [NSAttributedString.Key: Any]
private typealias Styles = Set<MarkdownFormat>

@MainActor
final class MarkdownInputController: NSObject, ObservableObject {
    @Published private(set) var active: Set<MarkdownFormat> = []
    private weak var composer: PostComposer?
    private var updating = false
    private var displayed = MarkdownDraft([])

    #if os(iOS)
    weak var view: UITextView? { didSet { composer = nil } }
    private var storage: NSTextStorage? { view?.textStorage }
    private var selection: NSRange? { view?.selectedRange }
    private var composing: Bool { view?.markedTextRange != nil }
    func focus() { view?.becomeFirstResponder() }
    func blur() { view?.resignFirstResponder() }
    #else
    weak var view: NSTextView? { didSet { composer = nil } }
    private var storage: NSTextStorage? { view?.textStorage }
    private var selection: NSRange? { view?.selectedRanges.count == 1 ? view?.selectedRange() : nil }
    private var composing: Bool { view?.hasMarkedText() == true }
    func focus() { view?.window?.makeFirstResponder(view) }
    func blur() { view?.window?.makeFirstResponder(nil) }
    #endif

    private func attributes(_ styles: Styles) -> Attributes {
        let body = EditorFont.preferredFont(forTextStyle: .body)
        let base = styles.contains(.code) ? EditorFont.monospacedSystemFont(ofSize: body.pointSize, weight: .regular) : body
        var traits = base.fontDescriptor.symbolicTraits
        #if os(iOS)
        if styles.contains(.bold) { traits.insert(.traitBold) }
        if styles.contains(.italic) { traits.insert(.traitItalic) }
        let font = EditorFont(descriptor: base.fontDescriptor.withSymbolicTraits(traits) ?? base.fontDescriptor, size: 0)
        #else
        if styles.contains(.bold) { traits.insert(.bold) }
        if styles.contains(.italic) { traits.insert(.italic) }
        let font = EditorFont(descriptor: base.fontDescriptor.withSymbolicTraits(traits), size: 0) ?? base
        #endif
        var result: Attributes = [.font: font]
        #if os(iOS)
        result[.foregroundColor] = UIColor.label
        #else
        result[.foregroundColor] = NSColor.labelColor
        #endif
        if styles.contains(.strike) { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if styles.contains(.code) { result[.backgroundColor] = EditorColor.systemGray.withAlphaComponent(0.16) }
        return result
    }

    private func styles(_ attributes: Attributes) -> Styles {
        var styles: Styles = []
        if let traits = (attributes[.font] as? EditorFont)?.fontDescriptor.symbolicTraits {
            #if os(iOS)
            if traits.contains(.traitBold) { styles.insert(.bold) }
            if traits.contains(.traitItalic) { styles.insert(.italic) }
            if traits.contains(.traitMonoSpace) { styles.insert(.code) }
            #else
            if traits.contains(.bold) { styles.insert(.bold) }
            if traits.contains(.italic) { styles.insert(.italic) }
            if traits.contains(.monoSpace) { styles.insert(.code) }
            #endif
        }
        if (attributes[.strikethroughStyle] as? Int ?? 0) != 0 { styles.insert(.strike) }
        return styles
    }

    func sync(_ model: PostComposer, enabled: Bool) {
        guard let view, let storage, !updating else { return }
        updating = true
        defer { updating = false }
        if view.isEditable != enabled { view.isEditable = enabled }
        guard !composing, composer !== model || model.draft != displayed else { return }
        composer = model
        displayed = model.draft
        let text = NSMutableAttributedString(string: "")
        for run in displayed.runs {
            text.append(NSAttributedString(string: run.text, attributes: attributes(run.styles)))
        }
        storage.setAttributedString(text)
        view.typingAttributes = attributes(displayed.runs.first?.styles ?? [])
    }

    private func currentStyles() -> Styles {
        guard let range = selection, let storage, range.length > 0 else {
            return styles(view?.typingAttributes ?? [:])
        }
        var common = Styles(MarkdownFormat.allCases)
        storage.enumerateAttributes(in: range) { attrs, _, _ in common.formIntersection(styles(attrs)) }
        return common
    }

    func updateButtons() {
        guard !updating, !composing else { return }
        let current = currentStyles()
        if active != current { active = current }
    }

    func apply(_ format: MarkdownFormat) {
        guard let view, view.isEditable, !composing, let range = selection, let storage else { return }
        var next = currentStyles()
        let remove = next.contains(format)
        focus()
        if range.length == 0 {
            next.formSymmetricDifference([format])
            view.typingAttributes = attributes(next)
            updateButtons()
            return
        }
        let replacement = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        replacement.enumerateAttributes(in: NSRange(location: 0, length: replacement.length)) { attrs, span, _ in
            var value = styles(attrs)
            if remove { value.remove(format) } else { value.insert(format) }
            replacement.setAttributes(attributes(value), range: span)
        }
        replaceStyles(in: range, with: replacement)
    }

    private func replaceStyles(in range: NSRange, with replacement: NSAttributedString) {
        guard let storage, NSMaxRange(range) <= storage.length else { return }
        let previous = storage.attributedSubstring(from: range)
        guard previous.string == replacement.string else { return }
        view?.undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.replaceStyles(in: range, with: previous) }
        }
        updating = true
        storage.replaceCharacters(in: range, with: replacement)
        #if os(iOS)
        view?.selectedRange = range
        #else
        view?.setSelectedRange(range)
        #endif
        updating = false
        changed()
    }

    func changed() {
        guard !updating, let storage else { return }
        var runs: [MarkdownDraft.Run] = []
        let text = storage.string as NSString
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attrs, range, _ in
            runs.append(.init(text.substring(with: range), styles(attrs)))
        }
        displayed = MarkdownDraft(runs)
        composer?.setDraft(displayed)
        updateButtons()
    }
}

struct MarkdownInput {
    let composer: PostComposer
    let controller: MarkdownInputController
}

#if os(iOS)
extension MarkdownInputController: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) { changed() }
    func textViewDidChangeSelection(_ textView: UITextView) { updateButtons() }
}

extension MarkdownInput: UIViewRepresentable {
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.delegate = controller
        controller.view = view
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        controller.sync(composer, enabled: context.environment.isEnabled)
    }
}
#else
extension MarkdownInputController: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) { changed() }
    func textViewDidChangeSelection(_ notification: Notification) { updateButtons() }
    func textViewDidChangeTypingAttributes(_ notification: Notification) { updateButtons() }
}

extension MarkdownInput: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        if let view = scroll.documentView as? NSTextView {
            view.isRichText = true
            view.importsGraphics = false
            view.allowsUndo = true
            view.drawsBackground = false
            view.isAutomaticQuoteSubstitutionEnabled = false
            view.delegate = controller
            controller.view = view
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        controller.sync(composer, enabled: context.environment.isEnabled)
    }
}
#endif
