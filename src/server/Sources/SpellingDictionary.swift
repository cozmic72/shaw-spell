//
//  SpellingDictionary.swift
//  Shavian Spell Server
//
//  What the spell server accepts and suggests, per script, on top of the
//  engine's dictionaries.
//

import Foundation
import SpellingCorrectionKit

private let maximumGuesses = 10

protocol SpellingDictionary {
    func accepts(_ word: String) -> Bool

    /// Whether `word`, which has a hyphen, is itself an entry.
    func acceptsHyphenated(_ word: String) -> Bool

    /// Replacements for `word`, best first.
    func guesses(for word: String) -> [String]
}

private func loadTrie(_ selection: TrieSelection, from resources: ResourceLoading) throws -> AutocompleteTrie {
    let trie = AutocompleteTrie(resources: resources)
    try trie.build(from: selection.script, dialect: selection.dialect)
    return trie
}

private extension LookupResult {
    /// The dictionary's own spellings of the typed letters, which differ from what was
    /// typed only in capitals or a namer dot, ahead of words with other letters.
    var candidates: [String] {
        exactMatches.map(\.word) + (composedStem?.composedWords ?? []) + corrections.map(\.word)
    }
}

private func bestGuesses(_ candidates: [String], for typedWord: String) -> [String] {
    var offered: Set<String> = [typedWord]
    return Array(candidates.filter { offered.insert($0).inserted }.prefix(maximumGuesses))
}

// MARK: - Shavian

struct ShavianDictionary: SpellingDictionary {
    private let trie: AutocompleteTrie

    init(dialect: Dialect, resources: ResourceLoading) throws {
        trie = try loadTrie(.shavian(dialect), from: resources)
    }

    func accepts(_ word: String) -> Bool {
        return trie.isValidWord(word) || trie.isValidWord(togglingNamerDot(word))
    }

    func acceptsHyphenated(_ word: String) -> Bool {
        return accepts(word)
    }

    func guesses(for word: String) -> [String] {
        let namerDot = ShavianCharacters.namerMarker
        let isName = word.hasPrefix(namerDot)
        let result = trie.lookUp(
            isName ? String(word.dropFirst()) : word,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:],
            maxResults: .max,
            preferring: isName ? { $0.hasPrefix(namerDot) } : nil
        )
        guard isName else { return bestGuesses(result.candidates, for: word) }

        let names = result.candidates
            .filter { !$0.hasPrefix(ShavianCharacters.acrophonyMarker) }
            .map { $0.hasPrefix(namerDot) ? $0 : namerDot + $0 }
        return bestGuesses(names, for: word)
    }

    /// The namer dot is optional in running text: a name typed without it is accepted,
    /// and so is any other word typed with it.
    private func togglingNamerDot(_ word: String) -> String {
        let namerDot = ShavianCharacters.namerMarker
        return word.hasPrefix(namerDot) ? String(word.dropFirst()) : namerDot + word
    }
}

// MARK: - Latin

struct LatinDictionary: SpellingDictionary {
    private let trie: AutocompleteTrie

    init(dialect: Dialect, resources: ResourceLoading) throws {
        trie = try loadTrie(.latin(dialect), from: resources)
    }

    func accepts(_ word: String) -> Bool {
        let letters = expandingLigatures(word)
        return isSingleLetter(letters)
            || trie.isValidWord(letters)
            || trie.isValidWord(lowercasingFirstLetter(letters))
            || (areCapitalsFree(in: letters) && isSpelledInAnyCase(letters))
            || isJoinedByAnd(letters)
    }

    /// In any capitals, as the dictionary stores place names such as
    /// "Barton-upon-humber" with only their first.
    func acceptsHyphenated(_ word: String) -> Bool {
        return isSpelledInAnyCase(expandingLigatures(word))
    }

    func guesses(for word: String) -> [String] {
        let letters = expandingLigatures(word)
        if isAllCapitals(letters) {
            return bestGuesses(lookUp(letters.lowercased()).candidates.map { $0.uppercased() }, for: word)
        }
        let result = lookUp(lowercasingFirstLetter(letters))
        let startsWithCapital = letters.first?.isUppercase == true
        return bestGuesses(startsWithCapital ? result.candidates.map(capitalizingFirstLetter) : result.candidates,
                           for: word)
    }

    private func lookUp(_ word: String) -> LookupResult {
        return trie.lookUp(
            word,
            rules: LatinSpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.latinLengthPenaltyExponent,
            reachableLigatures: [:],
            maxResults: .max
        )
    }

    /// Costs a full search, unlike `isValidWord`, which answers only for the exact
    /// capitals given and so cannot find "London" from "LONDON".
    private func isSpelledInAnyCase(_ word: String) -> Bool {
        let result = lookUp(word)
        return !result.exactMatches.isEmpty || result.composedStem != nil
    }

    private func isSingleLetter(_ word: String) -> Bool {
        return word.count == 1 && word.first!.isASCII && word.first!.isLetter
    }

    /// Whether capitals the dictionary does not store are deliberate rather than a slip
    /// of the Shift key, as in "tHe" or "THe".
    private func areCapitalsFree(in word: String) -> Bool {
        return isAllCapitals(word) || isAbbreviation(word) || hasProductCapital(word)
    }

    /// "PhD": having no vowels, it is not read as a word.
    private func isAbbreviation(_ word: String) -> Bool {
        return !word.lowercased().contains(where: "aeiouy".contains)
    }

    /// "iPhone": an i before a capitalised word. Slips such as "iNto" leave no word.
    private func hasProductCapital(_ word: String) -> Bool {
        let rest = String(word.dropFirst())
        return word.hasPrefix("i") && rest.first?.isUppercase == true
            && trie.isValidWord(lowercasingFirstLetter(rest))
    }

    /// "rock'n'roll": two words either side of 'n'.
    private func isJoinedByAnd(_ word: String) -> Bool {
        let words = word.components(separatedBy: "'n'")
        return words.count == 2 && words.allSatisfy(accepts)
    }

    private func isAllCapitals(_ word: String) -> Bool {
        let letters = word.filter(\.isLetter)
        return letters.count > 1 && letters.allSatisfy(\.isUppercase)
    }

    private func lowercasingFirstLetter(_ word: String) -> String {
        return word.prefix(1).lowercased() + word.dropFirst()
    }

    private func capitalizingFirstLetter(_ word: String) -> String {
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    private static let ligatures: [Character: String] = [
        "\u{FB00}": "ff", "\u{FB01}": "fi", "\u{FB02}": "fl", "\u{FB03}": "ffi", "\u{FB04}": "ffl",
    ]

    /// Text pasted from a PDF can hold these as single characters.
    private func expandingLigatures(_ word: String) -> String {
        return word.map { Self.ligatures[$0] ?? String($0) }.joined()
    }
}
