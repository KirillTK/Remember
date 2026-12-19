import Foundation

/// Lookups in the app's localizations from a test host that runs in English.
enum LocalizationTestSupport {
    static let uiLocales = ["en", "ru", "pl", "uk", "de", "es"]

    /// The app's `<code>.lproj` bundle (the unit-test host is the app, so `Bundle.main` is the app bundle).
    static func bundle(_ code: String) -> Bundle {
        guard let path = Bundle.main.path(forResource: code, ofType: "lproj"), let bundle = Bundle(path: path) else {
            fatalError("\(code).lproj is missing from the app bundle")
        }
        return bundle
    }

    /// Plain (non-plural) lookup by catalog key; returns a marker when nothing matches.
    static func lookup(_ key: String, _ code: String) -> String {
        bundle(code).localizedString(forKey: key, value: "\u{0}missing", table: nil)
    }

    /// Plural lookups need the locale as well as the bundle: the locale picks the plural category.
    static func words(_ n: Int, _ code: String) -> String {
        String(localized: "\(n) words", bundle: bundle(code), locale: Locale(identifier: code))
    }

    static func folders(_ n: Int, _ code: String) -> String {
        String(localized: "\(n) folders", bundle: bundle(code), locale: Locale(identifier: code))
    }

    static let ruLocale = Locale(identifier: "ru_RU")
    static let ruBundle = bundle("ru")
    static func ru(_ key: String) -> String { lookup(key, "ru") }
    static func ruWords(_ n: Int) -> String { words(n, "ru") }
    static func ruFolders(_ n: Int) -> String { folders(n, "ru") }

    /// Per UI locale, in the order of `Language.all`; forms follow `nameForms`.
    static let languageNames: [String: [(code: String, forms: [String])]] = [
        "ru": [
            ("pl", ["Польский", "польский", "Польском", "польского", "по-польски", "Польское слово"]),
            ("ru", ["Русский", "русский", "Русском", "русского", "по-русски", "Русское слово"]),
            ("uk", ["Украинский", "украинский", "Украинском", "украинского", "по-украински", "Украинское слово"]),
            ("en", ["Английский", "английский", "Английском", "английского", "по-английски", "Английское слово"]),
            ("de", ["Немецкий", "немецкий", "Немецком", "немецкого", "по-немецки", "Немецкое слово"]),
            ("fr", ["Французский", "французский", "Французском", "французского", "по-французски", "Французское слово"]),
            ("es", ["Испанский", "испанский", "Испанском", "испанского", "по-испански", "Испанское слово"]),
            ("it", ["Итальянский", "итальянский", "Итальянском", "итальянского", "по-итальянски", "Итальянское слово"]),
            ("cs", ["Чешский", "чешский", "Чешском", "чешского", "по-чешски", "Чешское слово"]),
            ("pt", ["Португальский", "португальский", "Португальском", "португальского", "по-португальски", "Португальское слово"]),
        ],
        "pl": [
            ("pl", ["Polski", "polski", "Polsku", "polski", "po polsku", "Polskie słowo"]),
            ("ru", ["Rosyjski", "rosyjski", "Rosyjsku", "rosyjski", "po rosyjsku", "Rosyjskie słowo"]),
            ("uk", ["Ukraiński", "ukraiński", "Ukraińsku", "ukraiński", "po ukraińsku", "Ukraińskie słowo"]),
            ("en", ["Angielski", "angielski", "Angielsku", "angielski", "po angielsku", "Angielskie słowo"]),
            ("de", ["Niemiecki", "niemiecki", "Niemiecku", "niemiecki", "po niemiecku", "Niemieckie słowo"]),
            ("fr", ["Francuski", "francuski", "Francusku", "francuski", "po francusku", "Francuskie słowo"]),
            ("es", ["Hiszpański", "hiszpański", "Hiszpańsku", "hiszpański", "po hiszpańsku", "Hiszpańskie słowo"]),
            ("it", ["Włoski", "włoski", "Włosku", "włoski", "po włosku", "Włoskie słowo"]),
            ("cs", ["Czeski", "czeski", "Czesku", "czeski", "po czesku", "Czeskie słowo"]),
            ("pt", ["Portugalski", "portugalski", "Portugalsku", "portugalski", "po portugalsku", "Portugalskie słowo"]),
        ],
        "uk": [
            ("pl", ["Польська", "польська", "Польською", "польська", "польською", "Польське слово"]),
            ("ru", ["Російська", "російська", "Російською", "російська", "російською", "Російське слово"]),
            ("uk", ["Українська", "українська", "Українською", "українська", "українською", "Українське слово"]),
            ("en", ["Англійська", "англійська", "Англійською", "англійська", "англійською", "Англійське слово"]),
            ("de", ["Німецька", "німецька", "Німецькою", "німецька", "німецькою", "Німецьке слово"]),
            ("fr", ["Французька", "французька", "Французькою", "французька", "французькою", "Французьке слово"]),
            ("es", ["Іспанська", "іспанська", "Іспанською", "іспанська", "іспанською", "Іспанське слово"]),
            ("it", ["Італійська", "італійська", "Італійською", "італійська", "італійською", "Італійське слово"]),
            ("cs", ["Чеська", "чеська", "Чеською", "чеська", "чеською", "Чеське слово"]),
            ("pt", ["Португальська", "португальська", "Португальською", "португальська", "португальською", "Португальське слово"]),
        ],
        "de": [
            ("pl", ["Polnisch", "Polnisch", "Polnisch", "Polnisch", "auf Polnisch", "Polnisches Wort"]),
            ("ru", ["Russisch", "Russisch", "Russisch", "Russisch", "auf Russisch", "Russisches Wort"]),
            ("uk", ["Ukrainisch", "Ukrainisch", "Ukrainisch", "Ukrainisch", "auf Ukrainisch", "Ukrainisches Wort"]),
            ("en", ["Englisch", "Englisch", "Englisch", "Englisch", "auf Englisch", "Englisches Wort"]),
            ("de", ["Deutsch", "Deutsch", "Deutsch", "Deutsch", "auf Deutsch", "Deutsches Wort"]),
            ("fr", ["Französisch", "Französisch", "Französisch", "Französisch", "auf Französisch", "Französisches Wort"]),
            ("es", ["Spanisch", "Spanisch", "Spanisch", "Spanisch", "auf Spanisch", "Spanisches Wort"]),
            ("it", ["Italienisch", "Italienisch", "Italienisch", "Italienisch", "auf Italienisch", "Italienisches Wort"]),
            ("cs", ["Tschechisch", "Tschechisch", "Tschechisch", "Tschechisch", "auf Tschechisch", "Tschechisches Wort"]),
            ("pt", ["Portugiesisch", "Portugiesisch", "Portugiesisch", "Portugiesisch", "auf Portugiesisch", "Portugiesisches Wort"]),
        ],
        "es": [
            ("pl", ["Polaco", "polaco", "Polaco", "polaco", "en polaco", "Palabra en polaco"]),
            ("ru", ["Ruso", "ruso", "Ruso", "ruso", "en ruso", "Palabra en ruso"]),
            ("uk", ["Ucraniano", "ucraniano", "Ucraniano", "ucraniano", "en ucraniano", "Palabra en ucraniano"]),
            ("en", ["Inglés", "inglés", "Inglés", "inglés", "en inglés", "Palabra en inglés"]),
            ("de", ["Alemán", "alemán", "Alemán", "alemán", "en alemán", "Palabra en alemán"]),
            ("fr", ["Francés", "francés", "Francés", "francés", "en francés", "Palabra en francés"]),
            ("es", ["Español", "español", "Español", "español", "en español", "Palabra en español"]),
            ("it", ["Italiano", "italiano", "Italiano", "italiano", "en italiano", "Palabra en italiano"]),
            ("cs", ["Checo", "checo", "Checo", "checo", "en checo", "Palabra en checo"]),
            ("pt", ["Portugués", "portugués", "Portugués", "portugués", "en portugués", "Palabra en portugués"]),
        ],
    ]

    static let nameForms = ["name", "inline", "inputOption", "genitive", "adverb", "wordPlaceholder"]
}
