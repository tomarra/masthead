import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Words the system spell checker should accept: the site's cspell list, which CI already allows.
/// cspell ignores case, so each word is known lowercase, Capitalized and UPPERCASE.
enum KnownWords {
    static func variants(of words: Set<String>) -> Set<String> {
        Set(words.flatMap { word in [word.lowercased(), word.capitalized, word.uppercased()] })
    }

    #if os(macOS)
    /// Ignored for this text view's spelling only, so nothing leaks into the Mac's own dictionary.
    @MainActor
    static func apply(_ words: Set<String>, to textView: NSTextView) {
        NSSpellChecker.shared.setIgnoredWords(variants(of: words).sorted(), inSpellDocumentWithTag: textView.spellCheckerDocumentTag)
        // Recheck what's there, so words already underlined lose it now rather than on the next edit.
        if textView.isContinuousSpellCheckingEnabled {
            textView.isContinuousSpellCheckingEnabled = false
            textView.isContinuousSpellCheckingEnabled = true
        }
    }
    #else
    /// The words learned last time, so ones dropped from the list are unlearned. Learned words belong to
    /// this app alone.
    static let learnedKey = "EditorKit.knownWords.learned"

    @MainActor
    static func apply(_ words: Set<String>, defaults: UserDefaults = .standard) {
        let wanted = variants(of: words)
        let learned = Set(defaults.stringArray(forKey: learnedKey) ?? [])
        for word in learned.subtracting(wanted) where UITextChecker.hasLearnedWord(word) { UITextChecker.unlearnWord(word) }
        for word in wanted.subtracting(learned) where !UITextChecker.hasLearnedWord(word) { UITextChecker.learnWord(word) }
        defaults.set(wanted.sorted(), forKey: learnedKey)
    }
    #endif
}
