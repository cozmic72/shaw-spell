//
//  ShavianSpellChecker.swift
//  Shavian Spell Server
//
//  Implements spell-checking for English with both Latin and Shavian scripts.
//

import Foundation
import os.log
import SpellingCorrectionKit

private let performanceLog = OSLog(subsystem: "io.joro.Shaw-Spell", category: "Performance")

// Performance instrumentation signpost IDs
private let signpostWordExtraction = OSSignpostID(log: performanceLog)
private let signpostDictionaryLookup = OSSignpostID(log: performanceLog)

// MARK: - False-positive heuristics
//
// These run ONLY on tokens the dictionary has already rejected, so clean prose pays
// nothing. Each rule is an independent pattern; we compose them with `|` and
// compile once. A token matching any branch is treated as correctly spelled.
//
// Rules (in order of the union):
//   1. All non-letter junk: no Latin, no Shavian letters. Catches "42",
//      "---", "(&*)!", "3.14", etc. — stray punctuation / number tokens
//      that the dictionary would otherwise reject.
//   2. Acronyms: 2–6 uppercase ASCII letters, optional plural `s`. "URL",
//      "NASA", "URLs". We cap at 6 to avoid accepting e.g.
//      all-caps shouting of real misspellings.
//   3. Alphanumeric identifiers: contains at least one letter AND one
//      digit. Catches "H2O", "CO2", "iPhone15", "foo_bar2", variable
//      names, chemical formulas, SKU codes.
//   4. Dotted abbreviations: single letters with dots between, as "e.g." and
//      "U.S.A." arrive from the tokeniser, which leaves off the last dot.
private let tokenAcceptPatterns: [String] = [
    // 1. Contains no Latin (A-Z/a-z) and no Shavian letter.
    "^[^A-Za-z\u{10450}-\u{1047F}]+$",
    // 2. Acronym, possibly pluralised.
    "^[A-Z]{2,6}s?$",
    // 3. Alphanumeric mix (letter + digit, any order).
    #"^(?=.*[A-Za-z])(?=.*\d)[A-Za-z0-9_]+$"#,
    // 4. Dotted abbreviation, without its last dot.
    #"^(?:[A-Za-z]\.)+[A-Za-z]$"#,
]

private let tokenAcceptRegex: NSRegularExpression = {
    let combined = tokenAcceptPatterns.map { "(?:\($0))" }.joined(separator: "|")
    return try! NSRegularExpression(pattern: combined, options: [])
}()

// Full-string scan for spans that should never be spell-checked as words.
// CFStringTokenizer splits "https://example.com" into ["https", "example",
// "com"] before we see them, so a per-token regex can't catch URIs. We scan
// the whole input once and remember the ranges; any token overlapping a
// skip-range is accepted on the failure path.
//
// Rough-and-ready — aims for ~95% recall on real-world URIs/emails without
// trying to be an RFC-conformant parser.
private let skipSpanPatterns: [String] = [
    // Email: anything@anything.anything (one dot minimum after @).
    #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#,
    // URI with explicit scheme (http, https, ftp, mailto, file, etc.)
    // or a leading www. — eat everything up to whitespace.
    #"(?:[a-zA-Z][a-zA-Z0-9+\-.]*://|www\.)\S+"#,
    // Bare domain: at least one dot, ends in a known-ish TLD. This is the
    // sloppy one — covers foo.com, example.co.uk, news.bbc.co.uk, etc.
    // Case-insensitive via (?i).
    #"(?i)\b(?:[a-z0-9\-]+\.)+(?:com|org|net|edu|gov|mil|io|co|uk|us|de|fr|jp|cn|ru|br|in|au|ca|nz|ch|nl|se|no|dk|fi|es|it|pl|be|at|ie|info|biz|name|pro|dev|app|ai|xyz|co\.uk|co\.nz|co\.jp|ac\.uk|gov\.uk|org\.uk|com\.au)\b(?:/\S*)?"#,
]

private let skipSpanRegex: NSRegularExpression = {
    let combined = skipSpanPatterns.map { "(?:\($0))" }.joined(separator: "|")
    return try! NSRegularExpression(pattern: combined, options: [])
}()

class ShavianSpellChecker: NSObject, NSSpellServerDelegate {
    private let shavian: SpellingDictionary
    private let britishLatin: SpellingDictionary
    private let americanLatin: SpellingDictionary

    // Trace logging is gated on SHAW_SPELL_TRACE=1 in the environment, read
    // once at init. When off, the trace branches are dead and incur no
    // string-formatting or allocation cost in the hot path.
    private let traceEnabled = ProcessInfo.processInfo.environment["SHAW_SPELL_TRACE"] == "1"

    /// - Parameter shavianDialect: "gb" or "us", as the `ShavianDialect` setting spells it.
    init(shavianDialect: String, resources: ResourceLoading) throws {
        let selection = try TrieSelection(resourceName: "shavian-\(shavianDialect)")
        shavian = try ShavianDictionary(dialect: selection.dialect, resources: resources)
        britishLatin = try LatinDictionary(dialect: .gb, resources: resources)
        americanLatin = try LatinDictionary(dialect: .us, resources: resources)
        super.init()
    }

    // MARK: - Choosing a Dictionary

    private func dictionary(for word: String, language: String) -> SpellingDictionary {
        if word.unicodeScalars.contains(where: ShavianCharacters.isShavianLetter) {
            return shavian
        }
        return Self.usesAmericanSpelling(language) ? americanLatin : britishLatin
    }

    /// The names macOS has for U.S. English: `en` is Apple's own, and "English" its
    /// older form. Any other English gets the British dictionary.
    private static let namesOfUSEnglish: Set<String> = ["en_US", "en", "English"]

    private static func usesAmericanSpelling(_ language: String) -> Bool {
        return namesOfUSEnglish.contains(language)
    }

    // MARK: - Word Boundary Detection

    private func isShavianOrLatinLetter(_ codepoint: UInt32) -> Bool {
        // Latin letters (a-z, A-Z)
        if (codepoint >= 0x0041 && codepoint <= 0x005A) ||  // A-Z
           (codepoint >= 0x0061 && codepoint <= 0x007A) {   // a-z
            return true
        }
        // Shavian letters (𐑐-𐑿)
        if ShavianCharacters.letterRange.contains(codepoint) {
            return true
        }
        // Hyphen (part of compound words like colour-bar)
        if codepoint == 0x002D {  // HYPHEN-MINUS
            return true
        }
        // Namer dot (· U+00B7) - marks proper nouns in Shavian
        if codepoint == 0x00B7 {  // MIDDLE DOT
            return true
        }
        return false
    }

    // Check if a word is complete (followed by whitespace/punctuation, not at end of string)
    private func isWordComplete(at range: NSRange, in string: String) -> Bool {
        let nsString = string as NSString
        let wordEnd = NSMaxRange(range)

        // Word at the very end of the string is incomplete (user might still be typing)
        if wordEnd >= nsString.length {
            return false
        }

        // Check the character immediately after the word
        let nextCharRange = nsString.rangeOfComposedCharacterSequence(at: wordEnd)
        let nextChar = nsString.substring(with: nextCharRange)

        guard let scalar = nextChar.unicodeScalars.first else {
            return false
        }
        let codepoint = scalar.value

        // Mid-typing email: 'joro@' should not be flagged before the user
        // finishes typing the domain (otherwise autocorrect kicks in on @
        // and rewrites the local part to a real word — e.g. joro→jorum).
        if codepoint == 0x40 {  // @
            return false
        }

        // Mid-typing bare URL: 'example.c' (period followed by a letter
        // with no whitespace) probably means the user is in the middle of
        // typing example.com. Hold off until they finish; the URI/email
        // pre-scan will then accept the whole span. We only fire this
        // when a letter follows the dot, so sentence-ending periods like
        // 'fine.' or 'fine. Next' still complete normally.
        if codepoint == 0x2E && wordEnd + nextCharRange.length < nsString.length {  // .
            let afterDotIdx = wordEnd + nextCharRange.length
            let afterDotRange = nsString.rangeOfComposedCharacterSequence(at: afterDotIdx)
            let afterDot = nsString.substring(with: afterDotRange)
            if let nextScalar = afterDot.unicodeScalars.first,
               isShavianOrLatinLetter(nextScalar.value) {
                return false
            }
        }

        // Otherwise: not-a-letter means word boundary (complete word). A hyphen counts
        // as a letter here, so "teh-dog" is missed: checking the part before a hyphen
        // mostly flags correct prefixes, as in "Indo-European".
        return !isShavianOrLatinLetter(codepoint)
    }

    // Optimized word extraction using CFStringTokenizer - incremental
    private func findNextWord(in string: String, startingAt start: Int) -> NSRange {
        os_signpost(.begin, log: performanceLog, name: "Word Extraction", signpostID: signpostWordExtraction)
        defer {
            os_signpost(.end, log: performanceLog, name: "Word Extraction", signpostID: signpostWordExtraction)
        }

        let nsString = string as NSString
        guard start < nsString.length else {
            return NSRange(location: NSNotFound, length: 0)
        }

        let stringRange = CFRange(location: start, length: nsString.length - start)

        // Create tokenizer starting from the given position
        guard let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            nsString as CFString,
            stringRange,
            kCFStringTokenizerUnitWordBoundary,
            nil
        ) else {
            return NSRange(location: NSNotFound, length: 0)
        }

        // Get the first word token at or after start position
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        while tokenType != CFStringTokenizerTokenType(rawValue: 0) {
            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let range = NSRange(location: tokenRange.location, length: tokenRange.length)
            let word = nsString.substring(with: range)

            // Only return words that contain Shavian or Latin letters
            var containsLetter = false
            for scalar in word.unicodeScalars {
                if isShavianOrLatinLetter(scalar.value) {
                    containsLetter = true
                    break
                }
            }

            if containsLetter {
                // Only return complete words (not currently being typed)
                if isWordComplete(at: range, in: string) {
                    // Check if word is preceded by namer dot (·)
                    var finalRange = range
                    if range.location > 0 {
                        let beforeRange = NSRange(location: range.location - 1, length: 1)
                        let charBefore = nsString.substring(with: beforeRange)
                        if charBefore == "·" {  // U+00B7 MIDDLE DOT
                            // Include the namer dot in the word
                            finalRange = NSRange(location: range.location - 1, length: range.length + 1)
                        }
                    }
                    return finalRange
                }
            }

            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }

        return NSRange(location: NSNotFound, length: 0)
    }

    // MARK: - Spell Checking

    private func strippingSoftHyphens(_ word: String) -> String {
        return word.replacingOccurrences(of: "\u{00AD}", with: "")
    }

    // The learned words are compared with this form, so it folds the curly
    // apostrophe of smart quotes although the engine would do so itself.
    private func normalizeWord(_ word: String) -> String {
        return strippingSoftHyphens(word).replacingOccurrences(of: "\u{2019}", with: "'")
    }

    private func checkWord(_ word: String,
                           in text: NSString,
                           language: String,
                           tokenRange: NSRange,
                           skipRanges: [NSRange],
                           isLearned: (String) -> Bool) -> Bool {
        let normalizedWord = normalizeWord(word)

        os_signpost(.begin, log: performanceLog, name: "Dictionary Lookup", signpostID: signpostDictionaryLookup)
        let dictionary = dictionary(for: normalizedWord, language: language)
        let isInDictionary = dictionary.accepts(normalizedWord)
        os_signpost(.end, log: performanceLog, name: "Dictionary Lookup", signpostID: signpostDictionaryLookup)

        // macOS stores learned words with their soft hyphens, which normalisation
        // strips, so ask for both forms.
        return isInDictionary
            || isLearned(word)
            || isLearned(normalizedWord)
            || isAcceptableFalsePositive(normalizedWord, tokenRange: tokenRange, skipRanges: skipRanges)
            || hyphenatedWord(around: tokenRange, in: text).map { dictionary.acceptsHyphenated(normalizeWord($0)) } == true
    }

    private static let notInHyphenatedWord = CharacterSet.letters
        .union(CharacterSet(charactersIn: "-'\u{2019}\u{00AD}\u{00B7}"))
        .inverted

    /// The whole of "Alma-Ata", given the range of "Ata", or nil if the word has no
    /// hyphen. Its last part need not be a word by itself.
    private func hyphenatedWord(around tokenRange: NSRange, in text: NSString) -> String? {
        let before = text.rangeOfCharacter(from: Self.notInHyphenatedWord, options: .backwards,
                                           range: NSRange(location: 0, length: tokenRange.location))
        let after = text.rangeOfCharacter(from: Self.notInHyphenatedWord, options: [],
                                          range: NSRange(location: NSMaxRange(tokenRange),
                                                         length: text.length - NSMaxRange(tokenRange)))
        let start = before.location == NSNotFound ? 0 : NSMaxRange(before)
        let end = after.location == NSNotFound ? text.length : after.location
        let word = text.substring(with: NSRange(location: start, length: end - start))
            .trimmingCharacters(in: CharacterSet(charactersIn: "-'\u{2019}"))
        return word.contains("-") ? word : nil
    }

    // Full-string pass to locate URI/email spans. Returns the ranges we
    // treat as off-limits for per-token spell-checking.
    private func nonSpellcheckableRanges(in string: String) -> [NSRange] {
        let ns = string as NSString
        let full = NSRange(location: 0, length: ns.length)
        let matches = skipSpanRegex.matches(in: string, options: [], range: full)
        return matches.map { $0.range }
    }

    // Decide whether a token the dictionary rejects should be accepted anyway.
    // See tokenAcceptPatterns / skipSpanPatterns at top of file for rules.
    private func isAcceptableFalsePositive(_ word: String,
                                           tokenRange: NSRange,
                                           skipRanges: [NSRange]) -> Bool {
        // Inside a URI/email span? Accept.
        for span in skipRanges {
            if NSIntersectionRange(span, tokenRange).length > 0 {
                return true
            }
        }

        // Per-token pattern union (no-letters / acronym / alphanumeric).
        let ns = word as NSString
        let full = NSRange(location: 0, length: ns.length)
        if tokenAcceptRegex.firstMatch(in: word, options: [], range: full) != nil {
            return true
        }

        return false
    }

    // MARK: - NSSpellServerDelegate

    func spellServer(_ sender: NSSpellServer,
                    findMisspelledWordIn stringToCheck: String,
                    language: String,
                    wordCount: UnsafeMutablePointer<Int>,
                    countOnly: Bool) -> NSRange {
        return findMisspelledWord(in: stringToCheck, language: language, wordCount: wordCount, countOnly: countOnly) {
            sender.isWord(inUserDictionaries: $0, caseSensitive: false)
        }
    }

    /// - Parameter isLearned: Whether macOS says the user taught it this word.
    func findMisspelledWord(in stringToCheck: String,
                            language: String,
                            wordCount: UnsafeMutablePointer<Int>,
                            countOnly: Bool,
                            isLearned: (String) -> Bool) -> NSRange {

        let t0 = traceEnabled ? DispatchTime.now().uptimeNanoseconds : 0
        if traceEnabled {
            fputs("[findMisspelledWordIn] language=\(language) countOnly=\(countOnly) wordCount.in=\(wordCount.pointee) stringToCheck=\(stringToCheck.debugDescription)\n", stderr)
            fflush(stderr)
        }

        // One scan per request to find URI/email spans we should never
        // flag. Cheap on clean text (no matches) and lets checkWord skip
        // tokens that CFStringTokenizer has already split out of a URI.
        let skipRanges = countOnly ? [] : nonSpellcheckableRanges(in: stringToCheck)

        let text = stringToCheck as NSString

        // Incremental word-by-word checking - only check from current position forward
        var position = 0
        var count = 0

        while position < text.length {
            let wordRange = findNextWord(in: stringToCheck, startingAt: position)

            if wordRange.location == NSNotFound {
                break  // No more words
            }

            count += 1

            if !countOnly {
                let word = text.substring(with: wordRange)

                if !checkWord(word,
                              in: text,
                              language: language,
                              tokenRange: wordRange,
                              skipRanges: skipRanges,
                              isLearned: isLearned) {
                    // Found misspelled word
                    wordCount.pointee = count
                    if traceEnabled {
                        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0
                        fputs("[findMisspelledWordIn] -> wordCount=\(count) range=loc:\(wordRange.location) len:\(wordRange.length)  [\(String(format: "%.2f", elapsedMs))ms]\n", stderr)
                        fflush(stderr)
                    }
                    return wordRange
                }
            }

            // Move to next word
            position = NSMaxRange(wordRange)
        }

        wordCount.pointee = count
        if traceEnabled {
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0
            fputs("[findMisspelledWordIn] -> wordCount=\(count) range=NSNotFound  [\(String(format: "%.2f", elapsedMs))ms]\n", stderr)
            fflush(stderr)
        }
        return NSRange(location: NSNotFound, length: 0)  // No misspelled words found
    }

    func spellServer(_ sender: NSSpellServer,
                    suggestGuessesForWord word: String,
                    inLanguage language: String) -> [String]? {
        return guesses(for: word, language: language)
    }

    func guesses(for word: String, language: String) -> [String] {
        let t0 = traceEnabled ? DispatchTime.now().uptimeNanoseconds : 0

        // The engine folds curly apostrophes itself, and answers in the style typed.
        let letters = strippingSoftHyphens(word)
        let results = dictionary(for: letters, language: language).guesses(for: letters)

        if traceEnabled {
            let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000.0
            fputs("[suggestGuessesForWord] language=\(language) word=\(word.debugDescription) -> \(results)  [\(String(format: "%.2f", elapsedMs))ms]\n", stderr)
            fflush(stderr)
        }

        return results
    }
}
