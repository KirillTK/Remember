import XCTest
@testable import Remember

final class LocalizationRuntimeTests: XCTestCase {
    private typealias Support = LocalizationTestSupport

    func testHostRunsInEnglishAndBundleHasEveryLocalization() {
        XCTAssertEqual(Bundle.main.preferredLocalizations.first, "en")
        XCTAssertTrue(Set(Bundle.main.localizations).isSuperset(of: Support.uiLocales))
        XCTAssertEqual(Bundle.main.developmentLocalization, "en")
    }

    func testPreferredLocalizationRule() {
        let available = Support.uiLocales
        for (preferences, expected) in [(["ru-RU"], "ru"), (["de-AT"], "de"), (["es-MX"], "es"), (["uk-UA"], "uk"),
                                        (["pl"], "pl"), (["ja", "ru"], "ru")] {
            XCTAssertEqual(Bundle.preferredLocalizations(from: available, forPreferences: preferences).first, expected,
                           "\(preferences)")
        }
        // The fallback to English for an unsupported language is covered by the E2E Japanese launch.
    }

    func testRussianWordPluralForms() {
        let expected: [(Int, String)] = [(0, "0 слов"), (1, "1 слово"), (3, "3 слова"), (5, "5 слов"),
                                         (11, "11 слов"), (12, "12 слов"), (21, "21 слово"), (248, "248 слов")]
        for (n, text) in expected {
            XCTAssertEqual(Support.ruWords(n), text)
        }
    }

    func testRussianFolderPluralForms() {
        XCTAssertEqual(Support.ruFolders(1), "1 папка")
        XCTAssertEqual(Support.ruFolders(4), "4 папки")
        XCTAssertEqual(Support.ruFolders(5), "5 папок")
    }

    func testPolishUkrainianGermanAndSpanishPluralForms() {
        for (n, text) in [(1, "1 słowo"), (2, "2 słowa"), (5, "5 słów"), (22, "22 słowa"), (12, "12 słów")] {
            XCTAssertEqual(Support.words(n, "pl"), text)
        }
        for (n, text) in [(1, "1 слово"), (2, "2 слова"), (5, "5 слів"), (21, "21 слово"), (11, "11 слів")] {
            XCTAssertEqual(Support.words(n, "uk"), text)
        }
        XCTAssertEqual(Support.words(1, "de"), "1 Wort")
        XCTAssertEqual(Support.words(5, "de"), "5 Wörter")
        XCTAssertEqual(Support.folders(5, "de"), "5 Ordner")
        XCTAssertEqual(Support.words(1, "es"), "1 palabra")
        XCTAssertEqual(Support.words(5, "es"), "5 palabras")
        XCTAssertEqual(Support.folders(1, "pl"), "1 folder")
        XCTAssertEqual(Support.folders(5, "uk"), "5 папок")
    }

    func testEnglishPluralForms() {
        XCTAssertEqual(WorkspaceLabels.wordCount(1), "1 word")
        XCTAssertEqual(WorkspaceLabels.wordCount(5), "5 words")
        XCTAssertEqual(WorkspaceLabels.folderCount(1), "1 folder")
        XCTAssertEqual(WorkspaceLabels.folderCount(2), "2 folders")
    }

    func testLanguageNameForms() {
        XCTAssertEqual(Set(Support.languageNames.keys), Set(Support.uiLocales).subtracting(["en"]))
        for (locale, table) in Support.languageNames {
            XCTAssertEqual(table.map(\.code), Language.all.map(\.code), locale)
            for entry in table {
                XCTAssertEqual(entry.forms.count, Support.nameForms.count)
                for (form, expected) in zip(Support.nameForms, entry.forms) {
                    XCTAssertEqual(Support.lookup("language.\(entry.code).\(form)", locale), expected,
                                   "\(locale) \(entry.code).\(form)")
                }
            }
        }
    }

    func testStartSentenceEmbedsLanguageNamesGrammatically() {
        let expected = ["pl": "Start: polski, tłumaczenie na rosyjski",
                        "uk": "Почати: польська, мова перекладу — російська",
                        "de": "Start: Polnisch, Übersetzung: Russisch", "es": "Empezar: polaco, traducido al ruso"]
        for (locale, text) in expected {
            let table = Dictionary(uniqueKeysWithValues: Support.languageNames[locale]!.map { ($0.code, $0.forms) })
            let format = Support.lookup("Start: %@, translated into %@", locale)
            XCTAssertEqual(String(format: format, table["pl"]![1], table["ru"]![1]), text, locale)
        }
    }

    func testEnglishLanguageNames() {
        let english = ["pl": "Polish", "ru": "Russian", "uk": "Ukrainian", "en": "English", "de": "German",
                       "fr": "French", "es": "Spanish", "it": "Italian", "cs": "Czech", "pt": "Portuguese"]
        XCTAssertEqual(Set(english.keys), Set(Language.all.map(\.code)))
        for (code, name) in english {
            let names = LanguageNames.of(code)
            XCTAssertEqual(names.name, name)
            XCTAssertEqual(names.inline, name)
            XCTAssertEqual(names.inputOption, name)
            XCTAssertEqual(names.genitive, name)
            XCTAssertEqual(names.adverb, "in \(name)")
            XCTAssertEqual(names.wordPlaceholder, "\(name) word")
        }
    }

    func testUnknownCodeFallsBackToTheCode() {
        XCTAssertEqual(LanguageNames.of("xx").name, "xx")
        XCTAssertEqual(LanguageNames.of("xx").adverb, "xx")
    }
}
