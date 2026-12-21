import Foundation
import Testing
@testable import Moniturn

private func placeholders(_ text: String) -> Set<String> {
    Set(text.matches(of: /\{[a-z]+\}/).map { String($0.output) })
}

@Test func everyLanguageHasEveryString() {
    let english = Set(Strings.en.keys)
    for language in Language.allCases {
        let keys = Set((Strings.all[language] ?? [:]).keys)
        #expect(keys == english, "\(language.rawValue): \(keys.symmetricDifference(english).sorted())")
    }
}

// A translation that drops or misspells {version} would show the braces, or lose the number.
@Test func everyTranslationKeepsItsPlaceholders() {
    for language in Language.allCases {
        for (key, text) in Strings.all[language] ?? [:] {
            let english = Strings.en[key] ?? ""
            #expect(placeholders(text) == placeholders(english), "\(language.rawValue) \(key): \(text)")
        }
    }
}

@Test func missingStringsFallBackToEnglishThenTheKey() {
    #expect(tr("login", in: .it) == "Apri all’accesso")
    #expect(tr("not_a_key", in: .it) == "not_a_key")
    #expect(tr("version", ["version": "1.2.3"], in: .de) == "Version 1.2.3")
}

@Test func everyLanguageHasANameAndAFlag() {
    #expect(Language.allCases.count == 12)
    #expect(Set(Language.allCases.map(\.name)).count == 12 && Set(Language.allCases.map(\.flag)).count == 12)
    #expect(Language.pt.flag == "🇧🇷")
}
