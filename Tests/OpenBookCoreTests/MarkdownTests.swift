import Foundation
import Testing
@testable import OpenBookCore

@Suite struct MarkdownTests {
    @Test func emphasisLinksAndBareURLs() {
        let document = PostMarkdown("Ciao **mondo**, *corsivo*, ~~barrato~~ e [OpenBook](https://example.org).\n\nhttps://example.org/articolo")
        let first = document.blocks[0].text
        #expect(String(first.characters) == "Ciao mondo, corsivo, barrato e OpenBook.")
        #expect(first.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        #expect(first.runs.contains { $0.inlinePresentationIntent?.contains(.emphasized) == true })
        #expect(first.runs.contains { $0.inlinePresentationIntent?.contains(.strikethrough) == true })
        #expect(first.runs.contains { $0.link?.absoluteString == "https://example.org" })
        #expect(document.blocks[1].text.runs.contains { $0.link?.absoluteString == "https://example.org/articolo" })
    }

    @Test func paragraphsAndPostLineBreaksRemainReadable() {
        let document = PostMarkdown("Prima riga\nSeconda riga\n\nAltro paragrafo con  \ninterruzione esplicita")
        #expect(document.blocks.count == 2)
        #expect(String(document.blocks[0].text.characters) == "Prima riga\nSeconda riga")
        #expect(String(document.blocks[1].text.characters).contains("\n"))
    }

    @Test func headingsNestedListsQuotesAndRules() {
        let document = PostMarkdown("# Titolo\n\n7. Primo\n8. Secondo\n   - Interno\n\n> Citazione\n\n---")
        #expect(document.blocks[0].kind == .heading(1))
        #expect(document.blocks[1].listMarker == "7.")
        #expect(document.blocks[2].listMarker == "8.")
        #expect(document.blocks[3].listMarker == "•")
        #expect(document.blocks[3].listDepth == 2)
        #expect(document.blocks[4].isQuote)
        #expect(document.blocks.last?.kind == .rule)
    }

    @Test func codeAndEscapesStayLiteral() {
        let document = PostMarkdown("`https://example.org` e \\*letterale\\*\n\n```swift\nlet value = \"**testo**\"\n```" )
        #expect(document.blocks[0].text.runs.allSatisfy { $0.link == nil })
        #expect(String(document.blocks[0].text.characters).contains("*letterale*"))
        #expect(document.blocks[1].kind == .code)
        #expect(String(document.blocks[1].text.characters).contains("**testo**"))
    }

    @Test func relativeLinksResolveAndUnsafeSchemesAreRemoved() {
        let document = PostMarkdown("[relativo](/article) [email](mailto:alex@example.org) [script](javascript:alert) [file](file:///etc/passwd) [credenziali](https://user:secret@example.org)", baseURL: URL(string: "https://example.org/posts/123"))
        let links = document.blocks.flatMap { $0.text.runs.compactMap(\.link) }
        #expect(links.map(\.absoluteString) == ["https://example.org/article", "mailto:alex@example.org"])
        #expect(!PostMarkdown.allows(URL(string: "it.brancatelli.openbook.mobile://oauth/callback")!))
        #expect(!PostMarkdown.allows(URL(string: "data:text/plain,test")!))
    }

    @Test func fediverseMentionsAreNotEmailLinks() {
        let document = PostMarkdown("@alex@example.org e alex@example.org")
        let links = document.blocks[0].text.runs.compactMap(\.link)
        #expect(links.filter { $0.scheme == "mailto" }.map(\.absoluteString) == ["mailto:alex@example.org"])
        #expect(links.first.flatMap { document.destinations[$0] } == .mention(PostMention(username: "alex", domain: "example.org")))
        #expect(String(document.blocks[0].text.characters) == "@alex@example.org e alex@example.org")
    }

    @Test func fullMentionsLinkWithoutChangingPunctuationOrMarkdownStyles() {
        let document = PostMarkdown("👋 (**@Élea_2**@Social.Example), @blog.example@host.example.\nScrivi a elea@example.org e saluta @elea.")
        let text = document.blocks[0].text
        #expect(String(text.characters) == "👋 (@Élea_2@Social.Example), @blog.example@host.example.\nScrivi a elea@example.org e saluta @elea.")
        let elea = PostMarkdown.Destination.mention(PostMention(username: "Élea_2", domain: "Social.Example"))
        let blog = PostMarkdown.Destination.mention(PostMention(username: "blog.example", domain: "host.example"))
        #expect(Set(document.destinations.values) == [elea, blog])
        let emphasis = text.runs.first { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
        #expect(emphasis?.link.flatMap { document.destinations[$0] } == elea)
        let mentionRuns = text.runs.filter { $0.link.flatMap { document.destinations[$0] } != nil }
        #expect(mentionRuns.map { String(text[$0.range].characters) }.joined(separator: "|") == "@Élea_2|@Social.Example|@blog.example@host.example")
        #expect(text.runs.contains { $0.link?.absoluteString == "mailto:elea@example.org" })
    }

    @Test func mentionsSkipCodeExistingLinksURLsAndMalformedHandles() {
        let document = PostMarkdown("""
            `@code@example.org` [@linked@example.org](https://example.org/profile)
            ![@image@example.org](https://example.org/photo.png) https://example.org/@path@example.net
            [artefatto](openbook-link:0) @valid@example.org
            x@not@example.org @double@example..org @extra@example.org@tail @port@example.org:8080

            ```text
            @block@example.org
            ```
            """)
        #expect(Array(document.destinations.values) == [.mention(PostMention(username: "valid", domain: "example.org"))])
        let links = document.blocks.flatMap { $0.text.runs.compactMap(\.link) }
        #expect(links.filter { document.destinations[$0] != nil }.count == 1)
        #expect(links.map(\.absoluteString).contains("https://example.org/profile"))
        #expect(links.map(\.absoluteString).contains("https://example.org/photo.png"))
        #expect(links.map(\.absoluteString).contains("https://example.org/@path@example.net"))
        #expect(document.blocks.last?.text.runs.allSatisfy { $0.link == nil } == true)
    }

    @Test func hashtagsAndMentionsShareNavigationWithoutChangingVisibleLabels() throws {
        let document = PostMarkdown("Ciao @alex@example.org (**#Fotografía_2**), #OpenBook e [#Remote](https://social.example/tags/remote).")
        let text = try #require(document.blocks.first?.text)
        #expect(String(text.characters) == "Ciao @alex@example.org (#Fotografía_2), #OpenBook e #Remote.")
        let tag = try #require(PostHashtag(" #FOTOGRAFÍA_2 "))
        #expect(tag.name == "fotografía_2")
        #expect(tag.title == "#fotografía_2")
        #expect(Set(document.destinations.values) == [
            .mention(PostMention(username: "alex", domain: "example.org")), .hashtag(tag),
            .hashtag(try #require(PostHashtag("openbook"))), .hashtag(try #require(PostHashtag("remote")))
        ])
        let emphasized = text.runs.first { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
        #expect(emphasized?.link.flatMap { document.destinations[$0] } == .hashtag(tag))
    }

    @Test func hashtagsSkipCodeImageDescriptionsAndOrdinaryLinks() throws {
        let document = PostMarkdown("""
            `#codice` ![#foto](https://example.org/photo.png) [Leggi #articolo](https://example.org/article)
            https://example.org/doc#fragment [falso](openbook-link:0) x#interno ##doppio /#percorso #visibile

            ```text
            #blocco
            ```
            """)
        #expect(Array(document.destinations.values) == [.hashtag(try #require(PostHashtag("visibile")))])
        let links = document.blocks.flatMap { $0.text.runs.compactMap(\.link) }
        #expect(links.filter { document.destinations[$0] != nil }.count == 1)
        #expect(links.map(\.absoluteString).contains("https://example.org/photo.png"))
        #expect(links.map(\.absoluteString).contains("https://example.org/article"))
        #expect(links.map(\.absoluteString).contains("https://example.org/doc#fragment"))
    }

    @Test func hashtagNamesRejectUnsafePathsAndOverlongTags() {
        for invalid in ["", "#", "../posts", "#tag/other", "tag%2Fother", "##tag", "due parole", String(repeating: "é", count: 101)] {
            #expect(PostHashtag(invalid) == nil)
        }
        #expect(PostMarkdown("#" + String(repeating: "a", count: 101)).destinations.isEmpty)
        #expect(PostHashtag(String(repeating: "é", count: 100)) != nil)
    }

    @Test func literalModePreservesTextEmojiAndURLFragments() throws {
        let summary = "#Fotografía\n\n**Ciao** <b>mondo</b> :camera: @alex@example.org\nhttps://example.org/?q=#fragment e alex@example.org"
        let document = PostMarkdown(plainText: summary)
        let block = try #require(document.blocks.first)
        let tag = try #require(PostHashtag("fotografía"))
        #expect(document.blocks.count == 1 && block.kind == .paragraph)
        #expect(String(block.text.characters) == summary)
        #expect(Set(document.destinations.values) == [.hashtag(tag), .mention(PostMention(username: "alex", domain: "example.org"))])
        #expect(block.text.runs.compactMap(\.link).count == 2)
        #expect(block.text.runs.allSatisfy { $0.inlinePresentationIntent == nil })
        let emoji = try #require(URL(string: "https://example.org/camera.png"))
        #expect(CustomEmoji.parts(in: block.text, emojis: ["camera": emoji]).contains { part in
            if case .image(_, let url) = part { return url == emoji }
            return false
        })
    }

    @Test func profileBiographyRendersMarkdownLinksAndInAppNavigation() throws {
        let source = """
            🎨 Foto e fotografia
            Comunità di appassionati :camera:

            [Pixelfed](https://pixelfed.example/) e [Licenza (CC BY 4.0)](/licenses/by/4.0).

            Foto di @alex@example.org in #Fotografía. https://example.org/page#fragment
            """
        let fixture = try #require(Bundle.module.url(forResource: "person", withExtension: "json", subdirectory: "Fixtures"))
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [String: Any])
        var profile = try #require(object["personProfile"] as? [String: Any])
        profile["personSummary"] = source
        object["personProfile"] = profile
        let person = try JSONDecoder().decode(Person.self, from: JSONSerialization.data(withJSONObject: object))
        let document = PostMarkdown(try #require(person.personProfile.personSummary), baseURL: person.personUri)
        try #require(document.blocks.count == 3)
        #expect(String(document.blocks[0].text.characters) == "🎨 Foto e fotografia\nComunità di appassionati :camera:")
        #expect(String(document.blocks[1].text.characters) == "Pixelfed e Licenza (CC BY 4.0).")
        #expect(document.blocks[1].text.runs.compactMap(\.link).map(\.absoluteString) == [
            "https://pixelfed.example/", "https://social.example.org/licenses/by/4.0"
        ])
        #expect(document.blocks[2].text.runs.compactMap(\.link).map(\.absoluteString).contains("https://example.org/page#fragment"))
        #expect(Set(document.destinations.values) == [
            .mention(PostMention(username: "alex", domain: "example.org")),
            .hashtag(try #require(PostHashtag("fotografía")))
        ])
    }

    @Test func markdownImagesHaveReadableLinkedAltText() {
        let document = PostMarkdown("![Descrizione immagine](https://example.org/photo.png)")
        #expect(String(document.blocks[0].text.characters) == "Descrizione immagine")
        #expect(document.blocks[0].text.runs.first?.link?.absoluteString == "https://example.org/photo.png")
        #expect(document.blocks[0].text.runs.allSatisfy { $0.imageURL == nil })
    }
}

@Suite struct MarkdownFormatTests {
    @Test func socialLinksAndEmojiSurviveFormatting() throws {
        let draft = MarkdownDraft([
            .init("Ciao 🇫🇮 👩🏽‍💻 "), .init("#Helsinki", [.bold]), .init(" "),
            .init("@alex@example.org", [.italic]), .init(" "), .init(":wave:", [.strike])
        ])
        let doc = PostMarkdown(draft.markdown)
        let text = try #require(doc.blocks.first?.text)
        #expect(String(text.characters) == "Ciao 🇫🇮 👩🏽‍💻 #Helsinki @alex@example.org :wave:")
        let tag = try #require(PostHashtag("Helsinki"))
        #expect(Set(doc.destinations.values) == [.hashtag(tag), .mention(PostMention(username: "alex", domain: "example.org"))])
        let wave = try #require(URL(string: "https://example.org/wave.png"))
        #expect(CustomEmoji.imageURLs(in: CustomEmoji.parts(in: text, emojis: [":wave:": wave])) == [wave])
    }

    @Test func styledUnderscoresPreserveIdentityAndEmoji() throws {
        let source = "@_alex_@example.org #open_book :_wave_: :wave_hi:"
        let draft = MarkdownDraft([.init(source, [.bold])])
        #expect(draft.markdown.contains("#open_book :"))
        #expect(draft.markdown.contains(":wave_hi:"))
        let doc = PostMarkdown(draft.markdown)
        let text = try #require(doc.blocks.first?.text)
        #expect(String(text.characters) == source)
        #expect(doc.destinations.values.contains(.mention(PostMention(username: "_alex_", domain: "example.org"))))
        let wave = try #require(URL(string: "https://example.org/wave.png"))
        let parts = CustomEmoji.parts(in: text, emojis: [":_wave_:": wave])
        #expect(CustomEmoji.imageURLs(in: parts) == [wave])
    }

    @Test func codePreservesBackticksAndExcludesSocialLinks() throws {
        let source = "`a` + `` @alex@example.org #tag :wave:`"
        let doc = PostMarkdown(MarkdownDraft([.init(source, [.code])]).markdown)
        let text = try #require(doc.blocks.first?.text)
        #expect(String(text.characters) == source)
        #expect(text.runs.first?.inlinePresentationIntent?.contains(.code) == true)
        #expect(doc.destinations.isEmpty)
    }

    @Test func combinedStylesAndWhitespace() {
        let draft = MarkdownDraft([
            .init("  così ", [.bold]), .init("anche", [.bold, .italic]),
            .init(" qui\n\n👋  ", [.bold]), .init("[link](https://example.org)")
        ])
        #expect(draft.markdown == "  **così *anche* qui**\n\n**👋**  [link](https://example.org)")
        #expect(PostMarkdown(draft.markdown).blocks.map { String($0.text.characters) } == ["così anche qui", "👋  link"])
    }

    @Test func overlappingStylesKeepAllCharacters() {
        let draft = MarkdownDraft([.init("uno ", [.bold]), .init("due", [.italic, .bold]), .init(" tre", [.italic])])
        #expect(PostMarkdown(draft.markdown).blocks.map { String($0.text.characters) } == ["uno due tre"])
    }

    @Test func adjacentOverlappingStylesRoundTrip() throws {
        for (outer, inner) in [(MarkdownFormat.bold, MarkdownFormat.italic), (.italic, .bold)] {
            let draft = MarkdownDraft([.init("a", [outer]), .init("b", [outer, inner]), .init("c", [inner])])
            let text = try #require(PostMarkdown(draft.markdown).blocks.first?.text)
            #expect(String(text.characters) == "abc")
            let both: InlinePresentationIntent = [.stronglyEmphasized, .emphasized]
            #expect(text.runs.contains { $0.inlinePresentationIntent == both })
        }
    }

    @Test func styleChangesInsideWordsPreserveTextAndEveryStyle() throws {
        let formats: [(MarkdownFormat, InlinePresentationIntent)] = [
            (.bold, .stronglyEmphasized), (.italic, .emphasized), (.strike, .strikethrough), (.code, .code)
        ]
        var cases: [(Set<MarkdownFormat>, InlinePresentationIntent)] = [([], [])]
        for (format, intent) in formats {
            cases += cases.map { ($0.0.union([format]), $0.1.union(intent)) }
        }
        for (outer, outerIntent) in cases {
            for (inner, innerIntent) in cases {
                let draft = MarkdownDraft([.init("a", outer), .init("b", inner), .init("c", outer)])
                let text = try #require(PostMarkdown(draft.markdown).blocks.first?.text)
                #expect(String(text.characters) == "abc", "Source: \(draft.markdown)")
                let actual = text.runs.flatMap { run in
                    Array(repeating: run.inlinePresentationIntent ?? [], count: text[run.range].characters.count)
                }
                #expect(actual == [outerIntent, innerIntent, outerIntent], "Source: \(draft.markdown)")
            }
        }
    }

    @Test func pastedMarkdownAndLineEndingsArePreserved() {
        let source = "> 📷 [OpenBook](https://example.org/a_b)\r\n\r\n- #tag @anna@example.org :hello_world:"
        #expect(MarkdownDraft([.init(source)]).markdown.utf8.elementsEqual(source.utf8))
    }

    @MainActor @Test func draftAndWireRepresentationAreIndependent() throws {
        let composer = PostComposer()
        let draft = MarkdownDraft([.init("Caffè "), .init("a*b 👩🏽‍💻", [.bold])])
        composer.setDraft(draft)
        let id = UUID()
        let post = try NewPost(content: composer.content, visibility: .public, quotedPostID: id)
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(post)) as? [String: Any])
        #expect(json["postContent"] as? String == "Caffè **a\\*b 👩🏽‍💻**")
        #expect(json["postQuotedPostId"] as? String == id.uuidString.lowercased())
        #expect(composer.draft == draft)
        composer.reset()
        #expect(composer.draft.runs.isEmpty)
        #expect(!composer.hasDraft)
    }
}
