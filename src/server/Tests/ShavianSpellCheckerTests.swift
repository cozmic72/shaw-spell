//
//  ShavianSpellCheckerTests.swift
//  Shavian Spell Server
//
//  Drives the checking and guessing logic against the real tries, without
//  registering a spell server. `make test-server` builds the tries first.
//

import Foundation
import SpellingCorrectionKit
import XCTest
@testable import Shaw_Spell

private struct DirectoryResources: ResourceLoading {
    let directory: URL

    static let engineTries = DirectoryResources(
        directory: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../../external/shaw-spell-engine/Resources")
            .standardizedFileURL
    )

    func url(forResource name: String, withExtension ext: String) -> URL? {
        let file = directory.appendingPathComponent("\(name).\(ext)")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}

final class ShavianSpellCheckerTests: XCTestCase {
    private static var checkers: [String: ShavianSpellChecker] = [:]

    private func checker(shavianDialect: String = "gb") throws -> ShavianSpellChecker {
        if let loaded = Self.checkers[shavianDialect] { return loaded }
        let checker = try ShavianSpellChecker(shavianDialect: shavianDialect, resources: DirectoryResources.engineTries)
        Self.checkers[shavianDialect] = checker
        return checker
    }

    /// The first word flagged in `text`, or nil.
    private func flagged(
        _ text: String,
        language: String = "en_GB",
        shavianDialect: String = "gb",
        learned: Set<String> = []
    ) throws -> String? {
        var wordCount = 0
        let range = try checker(shavianDialect: shavianDialect).findMisspelledWord(
            in: text + " ", language: language, wordCount: &wordCount, countOnly: false,
            isLearned: learned.contains
        )
        return range.location == NSNotFound ? nil : ((text + " ") as NSString).substring(with: range)
    }

    private func assertAccepted(_ words: [String], language: String = "en_GB", line: UInt = #line) throws {
        for word in words {
            XCTAssertNil(try flagged(word, language: language), word, line: line)
        }
    }

    private func assertFlagged(_ words: [String], language: String = "en_GB", line: UInt = #line) throws {
        for word in words {
            XCTAssertEqual(try flagged(word, language: language), word, line: line)
        }
    }

    private func guesses(_ word: String, language: String = "en_GB", shavianDialect: String = "gb") throws -> [String] {
        return try checker(shavianDialect: shavianDialect).guesses(for: word, language: language)
    }

    // MARK: - Capitals

    func testAWordMayBeCapitalised() throws {
        try assertAccepted(["dog", "Dog", "Dog's", "Don't"])
    }

    func testANameNeedsItsCapital() throws {
        try assertAccepted(["London"])
        try assertFlagged(["london"])
        XCTAssertEqual(try guesses("london").first, "London")
        XCTAssertEqual(try guesses("ann").first, "Ann", "ahead of commoner words such as \"and\"")
    }

    func testAllCapitalsAreAcceptedForWordsAndNames() throws {
        try assertAccepted(["ELEPHANTS", "EDINBURGH", "ELEPHANT'S"])
        try assertFlagged(["ELEPHNATS"])
    }

    func testGuessesFollowTheTypedCapitals() throws {
        XCTAssertEqual(try guesses("teh").first, "the")
        XCTAssertEqual(try guesses("Teh").first, "The")
        XCTAssertEqual(try guesses("TEH").first, "THE")
        XCTAssertEqual(try guesses("lodnon").first, "London")
    }

    func testDeliberateInnerCapitalsAreAccepted() throws {
        try assertAccepted(["PhD", "PhDs", "iPhone", "iPhones"])
    }

    func testSlipsOfTheShiftKeyAreFlagged() throws {
        try assertFlagged(["tHe", "THe", "dOG", "LOndon", "iNto"])
    }

    // MARK: - Dialects

    func testLatinFollowsTheLanguage() throws {
        try assertAccepted(["colour"], language: "en_GB")
        try assertFlagged(["color"], language: "en_GB")
        try assertAccepted(["color"], language: "en_US")
        try assertFlagged(["colour"], language: "en_US")
        XCTAssertEqual(try guesses("colr", language: "en_US").first, "color")
        XCTAssertFalse(try guesses("colr", language: "en_GB").contains("color"))
    }

    func testEveryNameForUSEnglishIsAmerican() throws {
        for language in ["en", "English"] {
            try assertAccepted(["color"], language: language)
            try assertFlagged(["colour"], language: language)
        }
    }

    func testShavianFollowsItsSettingAndNotTheLanguage() throws {
        let british = "𐑐𐑮𐑪𐑚𐑤𐑩𐑥", american = "𐑐𐑮𐑭𐑚𐑤𐑩𐑥"
        for language in ["en_GB", "en_US"] {
            XCTAssertNil(try flagged(british, language: language))
            XCTAssertEqual(try flagged(american, language: language), american)
            XCTAssertNil(try flagged(american, language: language, shavianDialect: "us"))
        }
    }

    // MARK: - Namer dot

    private let london = "𐑤𐑳𐑯𐑛𐑩𐑯"

    func testTheNamerDotIsOptional() throws {
        XCTAssertNil(try flagged("·" + london))
        XCTAssertNil(try flagged(london))
        XCTAssertNil(try flagged("·𐑛𐑪𐑜"))
    }

    func testGuessesForANameAreNames() throws {
        let misspelled = "·𐑤𐑳𐑯𐑛𐑯"
        XCTAssertEqual(try flagged(misspelled), misspelled)
        let names = try guesses(misspelled)
        XCTAssertEqual(names.first, "·" + london)
        XCTAssertTrue(names.allSatisfy { $0.hasPrefix("·") })
    }

    func testShavianMisspellingsAreCorrected() throws {
        let splitCompoundLetter = "𐑣𐑨𐑥𐑩𐑮"
        XCTAssertEqual(try flagged(splitCompoundLetter), splitCompoundLetter)
        XCTAssertEqual(try guesses(splitCompoundLetter).first, "𐑣𐑨𐑥𐑼")
    }

    // MARK: - Learned words

    func testLearnedWordsAreAcceptedButNotOffered() throws {
        try assertFlagged(["frobnicate"])
        XCTAssertNil(try flagged("frobnicate", learned: ["frobnicate"]))
        XCTAssertFalse(try guesses("frobnicat").contains("frobnicate"))
    }

    func testLearnedWordsMatchInEitherStoredForm() throws {
        XCTAssertNil(try flagged("frob\u{00AD}nicate", learned: ["frobnicate"]))
        XCTAssertNil(try flagged("frob\u{00AD}nicate", learned: ["frob\u{00AD}nicate"]))
        XCTAssertNil(try flagged("frobnicate\u{2019}s", learned: ["frobnicate's"]))
    }

    // MARK: - Characters that are not letters of the word

    func testSoftHyphensAreIgnored() throws {
        try assertAccepted(["co\u{00AD}lour"])
        XCTAssertTrue(try guesses("col\u{00AD}uor").contains("colour"))
    }

    func testLigatureCharactersSpellTheirLetters() throws {
        try assertAccepted(["\u{FB01}nd", "e\u{FB00}ort", "o\u{FB03}ce", "\u{FB02}at", "ba\u{FB04}e"])
        try assertFlagged(["\u{FB01}nnd"])
        XCTAssertTrue(try guesses("\u{FB01}nnd").contains("find"))
    }

    func testCurlyApostrophesAreAcceptedAndKept() throws {
        try assertAccepted(["doesn\u{2019}t"])
        XCTAssertEqual(try guesses("doens\u{2019}t").first, "doesn\u{2019}t")
    }

    func testSingleLettersAreAccepted() throws {
        try assertAccepted(["b", "B", "x", "Z"])
    }

    // MARK: - Text that is not words

    func testNumbersAcronymsAndIdentifiersAreAccepted() throws {
        try assertAccepted(["42", "3.14", "1st", "H2O", "NHS", "URLs", "foo_bar2"])
    }

    func testAddressesAreAccepted() throws {
        try assertAccepted(["https://exampel.com/teh", "joro@exmaple.com", "exampel.com"])
    }

    func testDottedAbbreviationsAreAccepted() throws {
        try assertAccepted(["e.g.", "i.e. the", "5 a.m.", "p.m. today", "U.S.", "U.K.", "D.C.", "U.S.A."])
        try assertFlagged(["e.gg"])
    }

    func testWordsMayBeJoinedByAnd() throws {
        try assertAccepted(["rock'n'roll", "Rock\u{2019}n\u{2019}roll"])
        try assertFlagged(["rokc'n'roll"])
    }

    func testOnlyTheLastPartOfAHyphenatedWordIsChecked() throws {
        XCTAssertNil(try flagged("colour-bar"))
        XCTAssertEqual(try flagged("colour-brr"), "brr")
        XCTAssertNil(try flagged("teh-dog"), "a misspelling before a hyphen is missed")
    }

    func testAHyphenatedEntryIsAcceptedWhole() throws {
        try assertAccepted(["cul-de-sac", "Alma-Ata", "(Alma-Ata)"])
        XCTAssertEqual(try flagged("Ata"), "Ata")
    }

    // MARK: - Positions in the text

    func testTheEndOfShavianTextIsChecked() throws {
        let misspelled = "𐑣𐑨𐑥𐑩𐑮"
        let text = String(repeating: "𐑐𐑮𐑪𐑚𐑤𐑩𐑥 ", count: 200) + misspelled
        XCTAssertEqual(try flagged(text), misspelled)
    }

    func testTheEndOfTextWithEmojiIsChecked() throws {
        let emoji = String(repeating: "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} ", count: 50)
        XCTAssertEqual(try flagged(emoji + "teh"), "teh")
    }

    func testAWordStillBeingTypedIsNotFlagged() throws {
        var wordCount = 0
        let range = try checker().findMisspelledWord(
            in: "the elephnat", language: "en_GB", wordCount: &wordCount, countOnly: false, isLearned: { _ in false }
        )
        XCTAssertEqual(range.location, NSNotFound)
    }

    // MARK: - Guesses

    func testGuessesAreLimitedAndDistinct() throws {
        let offered = try guesses("Ths")
        XCTAssertEqual(offered.count, 10)
        XCTAssertEqual(Set(offered).count, offered.count)
        XCTAssertFalse(offered.contains("Ths"))
    }

    // MARK: - Broken installations

    func testAMissingTrieIsAnError() throws {
        for present in ["shavian-trie.bin", "latin-trie.bin"] {
            let directory = try temporaryDirectory()
            try FileManager.default.copyItem(
                at: DirectoryResources.engineTries.directory.appendingPathComponent(present),
                to: directory.appendingPathComponent(present)
            )
            XCTAssertThrowsError(try load(from: directory), "with only \(present)")
        }
    }

    func testADamagedTrieIsAnError() throws {
        for damaged in ["shavian-trie.bin", "latin-trie.bin"] {
            let directory = try temporaryDirectory()
            for name in ["shavian-trie.bin", "latin-trie.bin"] {
                let trie = try Data(contentsOf: DirectoryResources.engineTries.directory.appendingPathComponent(name))
                try (name == damaged ? trie.prefix(trie.count / 2) : trie)
                    .write(to: directory.appendingPathComponent(name))
            }
            XCTAssertThrowsError(try load(from: directory), "with \(damaged) cut short")
        }
    }

    func testAnUnknownShavianDialectIsAnError() {
        XCTAssertThrowsError(
            try ShavianSpellChecker(shavianDialect: "au", resources: DirectoryResources.engineTries)
        )
    }

    private func load(from directory: URL) throws -> ShavianSpellChecker {
        return try ShavianSpellChecker(shavianDialect: "gb", resources: DirectoryResources(directory: directory))
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }
}
