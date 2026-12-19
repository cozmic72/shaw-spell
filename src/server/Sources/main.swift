//
//  main.swift
//  Shavian Spell Server
//
//  NSSpellServer service for English in the Shavian and Latin scripts.
//
//  Users don't need to switch languages - the service detects each word's
//  script and checks it against that script's dictionary.
//

import Foundation
import SpellingCorrectionKit

private struct ServiceResources: ResourceLoading {
    func url(forResource name: String, withExtension ext: String) -> URL? {
        return Bundle.main.url(forResource: name, withExtension: ext)
    }
}

private func chosenShavianDialect() -> String {
    return ProcessInfo.processInfo.environment["SHAVIAN_DIALECT"]
        ?? UserDefaults.standard.string(forKey: "ShavianDialect")
        ?? "gb"
}

private func loadSpellChecker() -> ShavianSpellChecker {
    do {
        return try ShavianSpellChecker(shavianDialect: chosenShavianDialect(), resources: ServiceResources())
    } catch {
        NSLog("Shaw-Spell: Cannot load the dictionaries: \(error.localizedDescription)")
        exit(1)
    }
}

autoreleasepool {
    let server = NSSpellServer()
    let delegate = loadSpellChecker()

    let languages = [
        "English",
        "en_US",  // US English
        "en_GB"   // UK English (RP)
    ]

    var registered = false
    for lang in languages {
        if server.registerLanguage(lang, byVendor: "Shaw-Spell") {
            NSLog("Shaw-Spell: Registered \(lang) spell checker")
            registered = true
        } else {
            NSLog("Shaw-Spell: Failed to register \(lang) spell checker")
        }
    }

    if registered {
        // Set up our delegate to handle spell-checking requests for all variants
        server.delegate = delegate

        // Run the spell server (this blocks)
        NSLog("Shaw-Spell: Starting service...")
        server.run()

        NSLog("Shaw-Spell: Service stopped")
        exit(0)
    } else {
        NSLog("Shaw-Spell: Failed to register any spell checkers")
        exit(1)
    }
}
