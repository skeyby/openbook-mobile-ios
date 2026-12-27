import Foundation
import Testing
@testable import OpenBookCore

@Suite struct LocalizationTests {
    @Test func appPagesUseThePublishedLanguagePaths() {
        for (language, prefix) in [("it", "it/"), ("fi", "fi/"), ("it-IT", "it/"),
                                   ("fi_FI", "fi/"), ("en", ""), ("de", "")] {
            let root = "https://apps.brancatelli.it/\(prefix)openbook/"
            #expect(AppPage.privacy.url(for: language).absoluteString == root + "privacy/")
            #expect(AppPage.support.url(for: language).absoluteString == root + "support/")
        }
    }

    @Test func compiledCatalogIncludesEveryLanguage() throws {
        #expect(L10n.bundle.developmentLocalization == "en")
        let publishLabels = ["en": "Publish", "fi": "Julkaise", "it": "Pubblica"]
        #expect(publishLabels[L10n.language] == L10n.text("composer.publish"))
        for (language, publish, single, multiple) in [
            ("en", "Publish", "1 comment", "2 comments"),
            ("it", "Pubblica", "1 commento", "2 commenti"),
            ("fi", "Julkaise", "1 kommentti", "2 kommenttia")
        ] {
            let path = try #require(L10n.bundle.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            #expect(bundle.localizedString(forKey: "composer.publish", value: nil, table: nil) == publish)
            let format = bundle.localizedString(forKey: "post.comments", value: nil, table: nil)
            let locale = Locale(identifier: language)
            #expect(String(format: format, locale: locale, Int64(1)) == single)
            #expect(String(format: format, locale: locale, Int64(2)) == multiple)
        }
    }

    @Test func interpolatedContentIsNeverTreatedAsAFormatOrKey() {
        let name = "100% %@ %lld composer.publish 🐈"
        #expect(L10n.text("profile.openNamed", name).contains(name))
        #expect(L10n.text("comment.depthAuthor", name, 12).contains("12"))
        #expect(["2 comments", "2 commenti", "2 kommenttia"].contains(L10n.count("post.comments", 2)))
    }
}
