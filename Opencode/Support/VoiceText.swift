import Foundation

/// What dictation writes in the composer.
///
/// The recognizer returns what it heard with its own line breaks and its own
/// spacing, and it hears it in a single burst: this puts it together with what
/// was already written, without leaving a word stuck to the previous one and
/// without a trailing space. It is pure logic, so it is tested on its own.
enum VoiceText {
    /// The transcript written in the draft: trimmed, on one line and joined to
    /// what was already written. An empty transcript leaves the draft as it is.
    static func insert(_ transcript: String, into draft: String) -> String {
        let spoken = cleaned(transcript)
        guard !spoken.isEmpty else { return draft }
        guard !draft.isEmpty else { return spoken }

        // A word that ends the draft and the one that starts the transcript
        // are two words: a space goes between them unless one is already there.
        let joins = draft.hasSuffix(" ") || draft.hasSuffix("\n")
        return joins ? draft + spoken : draft + " " + spoken
    }

    /// The transcript on one line: its line breaks become spaces, the repeated
    /// spaces are collapsed and the ends are trimmed.
    static func cleaned(_ value: String) -> String {
        value
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }
}
