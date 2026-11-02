import XCTest
@testable import CanvasKit

final class ScribeAlignmentTests: XCTestCase {
    private func dictionary(_ words: Set<String>) -> (String) -> Bool {
        { words.contains($0.lowercased()) }
    }

    /// Case-exact lexicon: `words` known in lowercase, `names` known only capitalized ("Ayush"),
    /// like a dictionary with proper nouns.
    private func lexicon(_ words: Set<String>, names: Set<String>) -> (String) -> Bool {
        { words.contains($0) || names.contains($0) }
    }

    func test_polish_singleLetterEdits_respectsPerWordBudgets() {
        do {
            let isWord = dictionary(["hello", "world", "friend", "there"])
            let cases = [
                ("helo", "hello"),       // missing letter
                ("helllo", "hello"),     // extra letter
                ("jello", "hello"),      // wrong letter
                ("wurld", "world"),      // wrong letter
            ]

            for (raw, polished) in cases {
                XCTAssertTrue(ScribePolish.accepts(polished: polished, raw: raw, isWord: isWord), "\(raw) → \(polished)")
            }
        }
        do {
            let isWord = dictionary(["hello", "world", "friend", "there"])
            XCTAssertTrue(ScribePolish.accepts(polished: "hello world", raw: "helo wurld", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "there friend", raw: "ther frend", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "there friend", raw: "therxx frend", isWord: isWord))
        }
        do {
            // The polisher is trusted with one-letter real-word fixes; larger edits and names are not.
            let isWord = dictionary(["i", "came", "from", "form", "home", "how", "hove", "cat", "bat", "met", "bill", "will"])
            XCTAssertTrue(ScribePolish.accepts(polished: "I came from home", raw: "I came form home", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "bat", raw: "cat", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "how", raw: "hove", isWord: isWord)) // two edits
            // A capital away from a sentence start is a name: its letters stay.
            XCTAssertFalse(ScribePolish.accepts(polished: "I met Bill", raw: "I met Will", isWord: isWord))
        }
        do {
            let isWord = dictionary(["the", "science", "received", "fried", "cat", "i", "have", "cats"])
            XCTAssertTrue(ScribePolish.accepts(polished: "the", raw: "teh", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "science", raw: "sceince", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "received", raw: "recieved", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "fried", raw: "frend", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "I have 2 cats!", raw: "I have 2 cats", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "I have 3 cats", raw: "I have 2 cats", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "I have cats", raw: "I have 2 cats", isWord: isWord))
        }
        do {
            let isWord = dictionary(["cat", "bat", "hello", "world"])
            XCTAssertTrue(ScribePolish.accepts(polished: "bat hello world", raw: "cat helloworld", isWord: isWord))
            // "wurld" is no word, so the split group is reverted and the real-word fix stays.
            XCTAssertEqual(ScribePolish.merge(polished: "bat hello wurld", raw: "cat helloworld", isWord: isWord),
                           "bat helloworld")
        }
    }


    func test_polish_spacingEdits_onlySplitUnknownWords() {
        do {
            let isWord = dictionary(["hello", "world", "how", "are", "you"])
            XCTAssertTrue(ScribePolish.accepts(polished: "hello world", raw: "helloworld", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "hello, world!", raw: "hellowrld", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "How are you?", raw: "howar you", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "How are you?", raw: "Howar you", isWord: isWord))
        }
        do {
            let isWord = dictionary(["into", "in", "to", "the", "room", "hello", "world"])
            XCTAssertFalse(ScribePolish.accepts(polished: "in to the room", raw: "into the room", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "hello, world!", raw: "helloworld", isWord: isWord))
        }
        do {
            let isWord = dictionary(["how", "are", "you"])
            XCTAssertTrue(ScribePolish.accepts(polished: "How are you", raw: "howar you", isWord: isWord))
            XCTAssertEqual(ScribePolish.merge(polished: "How are you", raw: "howar you", isWord: isWord), "How are you")
        }
        do {
            let isWord = dictionary(["into", "in", "to", "the", "room", "how", "are", "you"])
            XCTAssertEqual(ScribePolish.merge(polished: "in to the room", raw: "into the room", isWord: isWord),
                           "into the room")
            XCTAssertEqual(ScribePolish.merge(polished: "How are you", raw: "howar you", isWord: isWord), "How are you")
        }
    }


    func test_polish_largeEdits_revertsRejectedGroups() {
        do {
            let isWord = dictionary(["hello", "there", "friend", "red", "blue", "today"])
            let rejected = [
                ("hello", "goodbye"),
                ("there", "therxx"),
                ("hello there", "hello"),
                ("hello", "hello there"),
                ("blue red", "red blue"),
                ("hello today", "hello friend today"),
            ]

            for (polished, raw) in rejected {
                XCTAssertFalse(ScribePolish.accepts(polished: polished, raw: raw, isWord: isWord), "\(raw) → \(polished)")
            }
        }
        do {
            let isWord = dictionary(["how", "are", "you", "today", "my", "friend", "from", "form", "came", "i"])
            // "howar" → "how are" stays; the rewrite "friend" → "buddy" reverts.
            XCTAssertEqual(ScribePolish.merge(polished: "Hey how are you buddy", raw: "hey howar you friend", isWord: isWord),
                           "Hey how are you friend")
            XCTAssertEqual(ScribePolish.merge(polished: "How are you, buddy?", raw: "howar you friend", isWord: isWord),
                           "How are you, friend?")
            XCTAssertFalse(ScribePolish.accepts(polished: "How are you, buddy?", raw: "howar you friend", isWord: isWord))
            // A reverted first word keeps the polished sentence-start capital.
            XCTAssertEqual(ScribePolish.merge(polished: "Buddy how are you", raw: "friend howar you", isWord: isWord),
                           "Friend how are you")
            // Inserted words drop out, deleted words come back, a reordering reverts.
            XCTAssertEqual(ScribePolish.merge(polished: "How are you today", raw: "howar you", isWord: isWord), "How are you")
            XCTAssertEqual(ScribePolish.merge(polished: "How are.", raw: "howar you", isWord: isWord), "How are you.")
            XCTAssertEqual(ScribePolish.merge(polished: "you how", raw: "how you", isWord: isWord), "how you")
        }
        do {
            let isWord = dictionary(["hello", "goodbye"])
            XCTAssertNil(ScribePolish.merge(polished: "Goodbye", raw: "hello", isWord: isWord))
            XCTAssertNil(ScribePolish.merge(polished: "!!!", raw: "hello", isWord: isWord))
            XCTAssertNil(ScribePolish.merge(polished: "", raw: "hello", isWord: isWord))
            XCTAssertNil(ScribePolish.merge(polished: "hello", raw: "", isWord: isWord))
        }
    }


    func test_polish_numbers_preservesIdentifiers() {
        do {
            let isWord = dictionary(["build", "ticket", "release"])
            XCTAssertTrue(ScribePolish.accepts(polished: "Build v1.2.3!", raw: "Build v1.2.3", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "Build v1.2.4", raw: "Build v1.2.3", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "Ticket AB-123.", raw: "Ticket AB-123", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "Ticket AB-12", raw: "Ticket AB-123", isWord: isWord))
        }
        do {
            let isWord = dictionary(["i", "have", "cats", "dogs"])
            XCTAssertEqual(ScribePolish.merge(polished: "I have 3 cats", raw: "i have 2 cats", isWord: isWord), "I have 2 cats")
            XCTAssertEqual(ScribePolish.merge(polished: "I have cats", raw: "i have 2 cats", isWord: isWord), "I have 2 cats")
            XCTAssertEqual(ScribePolish.merge(polished: "I have 2 dogs", raw: "i have 2 dogs", isWord: isWord), "I have 2 dogs")
        }
    }

    func test_polish_names_preservesTheirLetters() {
        do {
            let isWord = lexicon(["hi", "how", "are", "you", "my", "name", "is"], names: ["Ayush"])

            XCTAssertFalse(ScribePolish.accepts(polished: "Ayu sh", raw: "Ayush", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "Hi Ayu, how are you", raw: "Hi Ayush howar you", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "Hi Ayush, how are you", raw: "Hi Ayush howar you", isWord: isWord))
            // The altered name reverts; the good "howar" → "how are" stays.
            XCTAssertEqual(ScribePolish.merge(polished: "Hi Ayu, how are you", raw: "Hi Ayush howar you", isWord: isWord),
                           "Hi Ayush, how are you")
            XCTAssertEqual(ScribePolish.merge(polished: "Hi Ayu sh, how are you", raw: "Hi Ayush howar you", isWord: isWord),
                           "Hi Ayush, how are you")
        }
        do {
            let known: Set<String> = ["my", "name", "is", "ayu", "how", "are", "you", "hi", "she", "a"]
            for isWord in [lexicon(known, names: []), lexicon(known, names: ["Ayush"])] {
                for raw in ["Ayush", "ayush"] {
                    for polished in ["Ayu sh", "Ayuah", "Ayus", "Ayu", "A yush"] {
                        XCTAssertNil(ScribePolish.merge(polished: polished, raw: raw, isWord: isWord), "\(raw) → \(polished)")
                        let sentence = ScribePolish.merge(polished: "My name is \(polished)", raw: "My name is \(raw)", isWord: isWord)
                        // Letters are kept; a reverted name may take the polished capital.
                        XCTAssertEqual(sentence?.lowercased(), "my name is \(raw.lowercased())", "\(raw) → \(polished)")
                    }
                }
            }
        }
        do {
            // Lowercase unknown names are indistinguishable from typos without this evidence.
            let isWord: (String) -> Bool = { word in
                word == "Vian" || ["my", "name", "is", "van"].contains(word.lowercased())
            }
            XCTAssertFalse(ScribePolish.accepts(polished: "my name is van", raw: "my name is vian", isWord: isWord))
        }
        do {
            let isWord = dictionary(["i", "met", "my", "name", "is", "and", "how", "are", "you"])
            XCTAssertTrue(ScribePolish.accepts(polished: "I met Zara", raw: "i met zara", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "My name is Ayush, and how are you?",
                                               raw: "My name is ayush and howar you", isWord: isWord))
            // Capitalizing is fine; changing the letters of an unknown word is not.
            XCTAssertFalse(ScribePolish.accepts(polished: "I met Zora", raw: "i met zara", isWord: isWord))
        }
    }


    func test_scribeAlignment_ordinaryCapitalizationAnd_punctuationRemainAllowed() {
        let isWord = dictionary(["hello", "there"])
        XCTAssertTrue(ScribePolish.accepts(polished: "Hello, there!", raw: "hello there", isWord: isWord))
        // Capitals the writer chose are kept: lowering one is not accepted as-is.
        XCTAssertFalse(ScribePolish.accepts(polished: "hello there", raw: "Hello there", isWord: isWord))
    }


}

final class ScribeCapitalTests: XCTestCase {
    private let isWord: (String) -> Bool = { ["i", "love", "apple", "pie", "meet", "me", "in", "paris", "the", "big",
                                              "hello", "there", "met", "came", "from", "home"].contains($0.lowercased()) }

    func test_scribeCapital_polish_neverLowercasesWrittenCapitals() {
        let cases = [("I love Apple pie", "I love apple pie", "I love Apple pie"),
                     ("Meet me in Paris", "Meet me in paris", "Meet me in Paris"),
                     ("I met Zorbith", "I met zorbith", "I met Zorbith"),
                     ("HELLO there", "Hello there", "HELLO there"),
                     ("The Big Apple", "The big apple", "The Big Apple"),
                     ("Hellp there", "hello there", "Hello there")]
        for (raw, polished, expected) in cases {
            XCTAssertEqual(ScribePolish.merge(polished: polished, raw: raw, isWord: isWord), expected, raw)
        }
    }

    func test_scribeCapital_polish_mayStillAddCapitals() {
        XCTAssertEqual(ScribePolish.merge(polished: "I met Zara.", raw: "i met zara", isWord: isWord), "I met Zara.")
    }

    func test_scribeCapital_mixedCase_wordsStayWhole() {
        let lexicon = ScribeLexicon(isCommon: { ["is", "great", "phone", "bay"].contains($0) })
        XCTAssertEqual(ScribeText.formattedPhrase(raw: "iPhone is great", context: "", lexicon: lexicon), "iPhone is great")
        XCTAssertEqual(ScribeSegmenter.segment("eBay", lexicon: lexicon), "eBay")
    }
}

#if DEBUG
import AppKit
import XCTest
@testable import CanvasKit

/// Document Scribe's viewport follow, driven through the real path: settings → enterScribe →
/// appendScribe → the chase. The chase is stepped by hand so the assertions don't race a
/// display link.
final class ScribeFollowTests: XCTestCase {
    private func scribedDocument(lines: Int, reduceMotion: Bool = false) throws -> (scroll: CanvasScrollView, canvas: CanvasView, body: TextBlockView) {
        _ = NSApplication.shared
        let model = CanvasModel(layout: .document)
        let settings = CanvasSettings()
        let scroll = CanvasScrollView(model: model, settings: settings, layout: .document)
        scroll.frame = CGRect(x: 0, y: 0, width: 560, height: 680)
        scroll.tile()
        let canvas = scroll.canvasView
        let body = try XCTUnwrap(canvas.documentBodyView)
        body.textView.insertText(String(repeating: "a line of text\n", count: lines),
                                 replacementRange: NSRange(location: 0, length: 0))
        canvas.syncDocumentBody()
        scroll.updateDocumentSize()
        // Set before Scribe starts: opening the panel grows the page, which already follows.
        canvas.reduceMotionForTesting = reduceMotion
        settings.handwritingToText = true
        settings.inputMode = .scribe
        XCTAssertEqual(canvas.settings.inputMode, .scribe)
        return (scroll, canvas, body)
    }

    /// The caret in page coordinates, the way the follow measures it.
    private func caret(_ body: TextBlockView) -> CGRect {
        body.selectedCaretRect().offsetBy(dx: body.frame.minX, dy: body.frame.minY)
    }

    private func chaseToRest(_ canvas: CanvasView) {
        for _ in 0..<600 {
            guard canvas.followOriginForTesting != nil else { return }
            canvas.followStepForTesting(dt: 1.0 / 60)
        }
        XCTFail("the chase never settled")
    }

    func test_scribeFollow_rapidCaretUpdates_settleOnOneTarget() throws {
        let (scroll, canvas, _) = try scribedDocument(lines: 60)
        var targets: [CGFloat] = []
        for _ in 0..<4 {
            canvas.appendScribeContentForTesting("word ")
            XCTAssertTrue(canvas.isFollowingForTesting)
            targets.append(try XCTUnwrap(canvas.followOriginForTesting).y)
        }
        // One target for the burst: the glide is retargeted in place, not restarted.
        XCTAssertEqual(Set(targets).count, 1)
        chaseToRest(canvas)
        XCTAssertFalse(canvas.isFollowingForTesting, "the glide stops when it arrives")
        XCTAssertEqual(scroll.contentView.bounds.origin.y, targets[0], accuracy: 0.5)
    }

    func test_scribeFollow_manualScroll_suspendsTheFollowUntilThePenIsDown() throws {
        let (scroll, canvas, _) = try scribedDocument(lines: 60)
        canvas.appendScribeContentForTesting("word ")
        chaseToRest(canvas)
        let parked = scroll.contentView.bounds.origin

        // Scrolling by hand takes the viewport away from the follow.
        canvas.suspendFollowForTesting()
        canvas.appendScribeContentForTesting("word ")
        chaseToRest(canvas)
        XCTAssertEqual(scroll.contentView.bounds.origin, parked, "a manual scroll is never fought")

        // The pen going down hands it back: the next line glides the viewport again.
        canvas.resumeFollowForTesting()
        canvas.appendScribeContentForTesting("\n")
        XCTAssertNotNil(canvas.followOriginForTesting, "the follow is live again")
        chaseToRest(canvas)
        XCTAssertGreaterThan(scroll.contentView.bounds.origin.y, parked.y)
    }

    func test_scribeFollow_reduceMotionJumpsTo_theTargetInsteadOfGliding() throws {
        let (scroll, canvas, body) = try scribedDocument(lines: 60, reduceMotion: true)
        canvas.appendScribeContentForTesting("word ")
        XCTAssertNil(canvas.followOriginForTesting, "arrived at once")
        XCTAssertFalse(canvas.isFollowingForTesting)
        let caret = caret(body)
        XCTAssertLessThanOrEqual(caret.maxY, canvas.scribeFreeRect().maxY, "the caret is clear of the panel")
        XCTAssertGreaterThan(scroll.contentView.bounds.origin.y, 0)
    }
}
#endif

import XCTest
@testable import CanvasKit

final class ScribeFormattingTests: XCTestCase {
    /// Knows no words beyond the segmenter's function words, so tokens are only split at those.
    private let bare = ScribeLexicon(isCommon: { _ in false })

    func test_phraseFormatting_text_preservesBoundaries() {
        do {
            let cases: [(raw: String, context: String, expected: String)] = [
                ("Ayush", "", "Ayush"),
                ("ayush", "", "Ayush"),
                ("My name is Ayush", "", "My name is Ayush"),
                ("Ayush", "Hi", " Ayush"),
                ("Alice and London", "", "Alice and London"),
            ]
            for test in cases {
                XCTAssertEqual(ScribeText.formattedPhrase(raw: test.raw, context: test.context, lexicon: bare),
                               test.expected, "raw=\(test.raw), context=\(test.context)")
            }
        }
        do {
            let words: Set<String> = ["how", "are", "you", "hello", "there", "my", "name", "is", "ayu", "sh"]
            let isWord: (String) -> Bool = { words.contains($0.lowercased()) }
            let cases: [(polished: String, raw: String, expected: Bool)] = [
                ("How are you", "howar you", true),
                ("Hello there", "helo ther", true),
                ("Hello there", "hello therxx", false),
                ("My name is Ayu sh", "My name is Ayush", false),
                ("My name is Ayush", "My name is Ayush", true),
            ]
            for test in cases {
                XCTAssertEqual(ScribePolish.accepts(polished: test.polished, raw: test.raw, isWord: isWord),
                               test.expected, "raw=\(test.raw), polished=\(test.polished)")
            }
        }
        do {
            let nameOnlyDictionary: (String) -> Bool = { $0 == "Ayush" || $0 == "Alice" }
            XCTAssertEqual(ScribePolish.protectedNames(in: "Ayush", isWord: nameOnlyDictionary), [true])
            XCTAssertFalse(ScribePolish.accepts(polished: "hi", raw: "Li",
                                               isWord: { $0 == "Li" || $0 == "hi" }))
            XCTAssertEqual(ScribePolish.protectedNames(in: "I met Alice", isWord: { _ in false }),
                           [false, false, true])

            // Context alone cannot distinguish common words that also appear as names.
            // Keep this characterization so a change to name protection gets an explicit review.
            for ambiguous in ["Will", "Rose", "May"] {
                XCTAssertEqual(ScribePolish.protectedNames(in: ambiguous, isWord: { _ in false }), [false], ambiguous)
            }
        }
        do {
            let cases: [(raw: String, expected: String)] = [
                ("hello , world !", "Hello, world!"),
                ("( hello )", "(Hello)"),
                ("don't stop", "Don't stop"),
                ("i'm ready", "I'm ready"),
                ("version 2.0!", "Version 2.0!"),
                ("café déjà", "Café déjà"),
                ("  \n\t", ""),
                ("", ""),
            ]
            for test in cases {
                XCTAssertEqual(ScribeText.formattedPhrase(raw: test.raw, context: "", lexicon: bare),
                               test.expected, "raw=\(test.raw)")
            }
        }
        do {
            let insertion = ScribeText.formattedPhrase(raw: "new", context: "Hello ", following: "world")
            XCTAssertEqual("Hello " + insertion + "world", "Hello new world")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "hello", context: "", following: ")"),
                           "Hello")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "hello", context: "", following: " world"),
                           "Hello")
        }
        do {
            let words: Set<String> = ["thank", "you", "so", "much", "hello", "world"]
            let lexicon = ScribeLexicon(isCommon: { words.contains($0) })
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "thankyou so much", context: "", lexicon: lexicon),
                           "Thank you so much")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "Thankyousomuch", context: "Hi.", lexicon: lexicon),
                           " Thank you so much")
            // Complete words in the last token are split at once; an unknown tail stays whole.
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "thankyou Ayush", context: "",
                                                      lexicon: lexicon), "Thank you Ayush")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "thankyouso", context: "",
                                                      lexicon: lexicon), "Thank you so")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "helloworl", context: "",
                                                      lexicon: lexicon), "Hello worl")
            // A short unfinished fragment is never split off.
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "helloworldwo", context: "",
                                                      lexicon: lexicon), "Hello worldwo")
        }
        do {
            let words: Set<String> = ["cat", "tail", "ca", "ttail"]
            let lexicon = ScribeLexicon(isCommon: { words.contains($0) })
            var pauses = Array(repeating: 0.2, count: 7)
            pauses[2] = 1.2
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "cattail", context: "", lexicon: lexicon), "Cat tail")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "cattail", context: "", lexicon: lexicon, pauses: pauses),
                           "Ca ttail")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "cattail", context: "", lexicon: lexicon, pauses: [1, 1]),
                           "Cat tail")
        }
    }


}

final class ScribeNameCapitalTests: XCTestCase {
    private let lexicon = ScribeLexicon(isCommon: { ["hi", "my", "name", "is", "will", "met", "today"].contains($0) },
                                        isKnownName: { $0.lowercased() == "ayush" }, personalNames: ["zorbith"])

    func test_nameCapitalization_knownAndUnknownWords_appliesLexicon() {
        do {
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "hi ayush", context: "", lexicon: lexicon), "Hi Ayush")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "himynameisayush", context: "", lexicon: lexicon), "Hi my name is Ayush")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "met zorbith today", context: "I", lexicon: lexicon), " met Zorbith today")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "(ayush)", context: "Hi", lexicon: lexicon), " (Ayush)")
        }
        do {
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "will", context: "I", lexicon: lexicon), " will")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "howar", context: "I", lexicon: lexicon), " howar")
        }
    }


}

import XCTest
@testable import CanvasKit

final class ScribeMathToggleTests: XCTestCase {
    func test_scribeMathToggle_math_keepsScribeLifecycleActive() throws {
        try XCTSkipUnless(InputMode.scribe.isAvailable, "PencilKit handwriting recognition requires macOS 27 and a supported SDK.")
        XCTAssertEqual(CanvasSettings.effectiveMode(.write, handwritingToText: true), .scribe)
        XCTAssertEqual(CanvasSettings.effectiveMode(.write, handwritingToText: true, math: true), .scribe)
        XCTAssertEqual(CanvasSettings.effectiveMode(.scribe, handwritingToText: true, math: true), .scribe)
        XCTAssertEqual(CanvasSettings.effectiveMode(.pen, handwritingToText: true, math: true), .pen)
        XCTAssertTrue(CanvasSettings.offersScribeZones(.write, handwritingToText: true))
        XCTAssertFalse(CanvasSettings.offersScribeZones(.write, handwritingToText: false))
        XCTAssertFalse(CanvasSettings.offersScribeZones(.tablet, handwritingToText: true))
    }

    func test_scribeZones_tapsAndDrags_routeInput() {
        do {
            let r = CGRect(x: 0, y: 0, width: 100, height: 50)
            func rounded(_ zone: CGRect) -> [CGFloat] {
                let w = WritingLayout.worldRect(ofZone: zone, in: r)
                return [w.minX, w.minY, w.width, w.height].map { $0.rounded() }
            }
            XCTAssertEqual(rounded(WritingLayout.scribeAdvanceZone), [75, 0, 25, 50])
            XCTAssertEqual(rounded(WritingLayout.scribeDeleteZone), [0, 0, 25, 50])
        }
        do {
            let (s, sink, taps) = source()
            s.penChanged(.down, timestamp: 0)
            s.touchesChanged(touch(0.97, 0.5), timestamp: 1)
            s.touchesChanged(touch(0.98, 0.5), timestamp: 1.1)
            s.touchesChanged([], timestamp: 1.2)
            s.touchesChanged(touch(0.02, 0.2, id: 2), timestamp: 2)
            s.touchesChanged([], timestamp: 2.1)
            XCTAssertEqual(taps(), [0, 1])
            XCTAssertTrue(sink.events.isEmpty)
        }
        do {
            let (s, _, taps) = source()
            s.touchesChanged(touch(0.02, 0.8), timestamp: 1)
            s.touchesChanged([], timestamp: 1.1)
            XCTAssertEqual(taps(), [1])
        }
        do {
            let (s, sink, taps) = source()
            s.penChanged(.down, timestamp: 0)
            s.touchesChanged(touch(0.97, 0.5), timestamp: 1)
            s.touchesChanged([], timestamp: 2)
            s.touchesChanged(touch(0.97, 0.5, id: 2), timestamp: 3)
            s.touchesChanged(touch(0.3, 0.5, id: 2), timestamp: 3.1)
            s.touchesChanged([], timestamp: 3.2)
            XCTAssertEqual(taps(), [])
            XCTAssertTrue(sink.events.isEmpty)
        }
        do {
            let (s, sink, taps) = source()
            s.penChanged(.down, timestamp: 0)
            s.touchesChanged(touch(0.5, 0.05), timestamp: 1)
            s.touchesChanged([], timestamp: 1.1)
            XCTAssertEqual(taps(), [])
            XCTAssertEqual(sink.phases, [.began, .ended])
        }
    }

    // MARK: Zone taps

    private func source() -> (TabletInputSource, RecordingSink, () -> [Int]) {
        let source = TabletInputSource(mapping: TabletMapping(visibleWorldRect: CGRect(x: 0, y: 0, width: 160, height: 100), inset: 0))
        let sink = RecordingSink()
        source.sink = sink
        source.buttonZones = WritingLayout.scribeZones
        var taps: [Int] = []
        source.onZoneTap = { taps.append($0) }
        return (source, sink, { taps })
    }

    private func touch(_ x: CGFloat, _ y: CGFloat, id: Int = 1) -> [TouchSample] {
        [TouchSample(id: AnyHashable(id), normalized: CGPoint(x: x, y: y))]
    }


}

import XCTest
@testable import CanvasKit

final class MockPolisher: TextPolisher {
    var isAvailable = true
    var reply: String?
    private(set) var calls: [(raw: String, context: String)] = []
    init(reply: String?) { self.reply = reply }
    func polish(_ raw: String, context: String) async -> String? {
        calls.append((raw, context))
        return reply
    }
}

final class ScribePolishTests: XCTestCase {
    /// Lowercase words known; `names` known only capitalized, like a dictionary with proper nouns.
    private func lexicon(_ words: Set<String>, names: Set<String> = []) -> (String) -> Bool {
        { words.contains($0) || names.contains($0) }
    }

    private let common: Set<String> = ["hello", "there", "world", "how", "are", "you", "my", "name", "is", "hi",
                                       "beautiful", "day", "what", "a", "i", "met", "came", "from", "form", "home"]

    func test_scribePolish_edits_respectWordAndNameBoundaries() {
        do {
            let isWord = lexicon(common)
            XCTAssertTrue(ScribePolish.accepts(polished: "Hello, world!", raw: "hello world", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "It's 5 o'clock.", raw: "its 5 oclock", isWord: isWord))
        }
        do {
            let isWord = lexicon(common, names: ["Ayush"])
            XCTAssertTrue(ScribePolish.accepts(polished: "Hello there", raw: "helo ther", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "Ayuah arrived", raw: "Ayush arrived", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "Hello there", raw: "hello therxx", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "Hello there my friend", raw: "hello there", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "Goodbye", raw: "hello", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "!!!", raw: "hello", isWord: isWord))
        }
        do {
            XCTAssertTrue(ScribePolish.accepts(polished: "hello world", raw: "hillo wurld", isWord: lexicon(["hello", "world"])))
            XCTAssertFalse(ScribePolish.accepts(polished: "ayous", raw: "ayush", isWord: { _ in false }))
            XCTAssertFalse(ScribePolish.accepts(polished: "aaaaaaaaaaaaaaaa", raw: String(repeating: "a", count: 20), isWord: { _ in true }))
            XCTAssertEqual(ScribePolish.distance(Array("kitten"), Array("sitting")), 3)
        }
        do {
            let isWord = lexicon(common, names: ["Ayush"])
            XCTAssertTrue(ScribePolish.accepts(polished: "How are you", raw: "howar you", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "How are you?", raw: "howar you", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "How are you?", raw: "Howar you", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "Hello world", raw: "Helloworld", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "Beautiful day", raw: "Bea utiful day", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "Hi Ayush, how are you?", raw: "Hi Ayush howar you", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "Hello, world!", raw: "helloworld", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "What a beautiful day", raw: "what a beautif ul day", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "I came from home", raw: "I came form home", isWord: isWord))
            // Correct words are not re-spaced, and splits must be real words.
            XCTAssertFalse(ScribePolish.accepts(polished: "in to the room", raw: "into the room",
                                                isWord: lexicon(["into", "in", "to", "the", "room"])))
            XCTAssertFalse(ScribePolish.accepts(polished: "How are you doing", raw: "howar you", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "How were you", raw: "howar you", isWord: isWord))
        }
        do {
            // A mock dictionary that does not know the name at all.
            let isWord = lexicon(["my", "name", "is", "ayu", "how", "are", "you", "hi", "she"])
            XCTAssertFalse(ScribePolish.accepts(polished: "My name is ayu sh", raw: "My name is ayush", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "Hi Ayu, how are you", raw: "Hi Ayush howar you", isWord: isWord))
            XCTAssertFalse(ScribePolish.accepts(polished: "Hi a yush", raw: "Hi ayush", isWord: isWord))
            XCTAssertTrue(ScribePolish.accepts(polished: "Hi ayush, how are you", raw: "hi ayush howar you", isWord: isWord))
            // Without name evidence an unknown lowercase word may still be capitalized as a name.
            XCTAssertTrue(ScribePolish.accepts(polished: "Hi Ayush, how are you", raw: "hi ayush howar you", isWord: isWord))
        }
        do {
            let isWord = lexicon(common, names: ["Ayush"])
            for name in ["Ayush", "ayush"] {
                XCTAssertFalse(ScribePolish.accepts(polished: "Ayu sh", raw: name, isWord: isWord))
                XCTAssertFalse(ScribePolish.accepts(polished: "My name is Ayu sh", raw: "My name is \(name)", isWord: isWord))
                XCTAssertTrue(ScribePolish.accepts(polished: "My name is \(name).", raw: "My name is \(name)", isWord: isWord))
            }
            XCTAssertFalse(ScribePolish.accepts(polished: "My name is Ayush", raw: "My name is Ayu sh", isWord: isWord))
        }
    }


    /// The only test that depends on this Mac's spell checker.


    func test_scribeProcess_repair_preservesNamesAndAcceptedGroups() async {
        do {
            let none: (String, String) -> String = { $1 }
            let isWord = lexicon(common, names: ["Ayush"])
            var r = await ScribePolish.process(raw: "howar you", context: "", polisher: MockPolisher(reply: "How are you"),
                                               isWord: isWord, autocorrect: none)
            XCTAssertTrue(r.accepted)
            XCTAssertEqual(r.final, "How are you")
            r = await ScribePolish.process(raw: ScribeText.formattedPhrase(raw: "howar you", context: ""), context: "",
                                           polisher: MockPolisher(reply: "How are you?"), isWord: isWord, autocorrect: none)
            XCTAssertTrue(r.accepted)
            XCTAssertEqual(r.final, "How are you?")
            // The altered name reverts; nothing else was wrong.
            r = await ScribePolish.process(raw: "My name is ayush", context: "",
                                           polisher: MockPolisher(reply: "My name is Ayu sh"), isWord: isWord, autocorrect: none)
            XCTAssertEqual(r.final, "My name is ayush")
            r = await ScribePolish.process(raw: "My name is ayush", context: "",
                                           polisher: MockPolisher(reply: "My name is Ayush."), isWord: isWord, autocorrect: none)
            XCTAssertTrue(r.accepted)
            XCTAssertEqual(r.final, "My name is Ayush.")
        }
        do {
            let isWord = lexicon(common.union(["friend"]), names: ["Ayush"])
            let r = await ScribePolish.process(raw: "hi ayush howar you friend", context: "",
                                               polisher: MockPolisher(reply: "Hi Ayu, how are you buddy?"),
                                               isWord: isWord, autocorrect: { $1 })
            XCTAssertTrue(r.accepted)
            XCTAssertEqual(r.polished, "Hi Ayu, how are you buddy?")
            XCTAssertEqual(r.final, "Hi Ayush, how are you friend?")
        }
    }


    func test_scribePolish_sentenceStart_capitalizes() {
        do {
            XCTAssertTrue(ScribePolish.startsSentence(after: ""))
            XCTAssertTrue(ScribePolish.startsSentence(after: "Hi there. "))
            XCTAssertTrue(ScribePolish.startsSentence(after: "Done!"))
            XCTAssertTrue(ScribePolish.startsSentence(after: "Why?"))
            XCTAssertTrue(ScribePolish.startsSentence(after: "line\n"))
            XCTAssertFalse(ScribePolish.startsSentence(after: "Hi there"))
            XCTAssertFalse(ScribePolish.startsSentence(after: "Hi,"))
        }
        do {
            XCTAssertEqual(ScribePolish.fallback(raw: "hello world", context: ""), "Hello world")
            XCTAssertEqual(ScribePolish.fallback(raw: "next one", context: "Done. "), "Next one")
            XCTAssertEqual(ScribePolish.fallback(raw: "and more", context: "Hello"), "and more")
        }
    }


    func test_scribePolish_edits_ignoresInvalidRanges() {
        do {
            // "Hi. helo wrld" with piece "helo wrld" at 4...
            let full = "Hi. helo wrld"
            let piece = NSRange(location: 4, length: 9)
            let edits: [(range: NSRange, replacement: String)] = [
                (NSRange(location: 4, length: 4), "hello"), (NSRange(location: 9, length: 4), "world!")]
            XCTAssertEqual(ScribePolish.applying(edits, to: full, within: piece), "hello world!")
        }
        do {
            let full = "Hi. helo wrld"
            let piece = NSRange(location: 4, length: 9)
            let edits: [(range: NSRange, replacement: String)] = [
                (NSRange(location: 0, length: 2), "Yo"),          // in the context
                (NSRange(location: 2, length: 4), "xx"),          // straddles the piece start
                (NSRange(location: 4, length: 4), "hello"),
                (NSRange(location: 4, length: 4), "other"),       // same range, later: skipped
                (NSRange(location: 6, length: 5), "zzzzz"),       // overlaps accepted
                (NSRange(location: 11, length: 5), "nope"),       // past the end
                (NSRange(location: NSNotFound, length: 0), "x")]
            XCTAssertEqual(ScribePolish.applying(edits, to: full, within: piece), "hello wrld")
            XCTAssertEqual(ScribePolish.applying([], to: full, within: piece), "helo wrld")
        }
    }


    func test_scribePolish_context_isLastCharacters() {
        let long = String(repeating: "a", count: 500) + "end"
        XCTAssertEqual(ScribePolish.context(from: long).count, ScribePolish.contextLimit)
        XCTAssertTrue(ScribePolish.context(from: long).hasSuffix("end"))
    }

    func test_scribePolish_separator_beforePiece() {
        XCTAssertEqual(ScribeText.separator(before: "hi", piece: "there"), " ")
        XCTAssertEqual(ScribeText.separator(before: "hi", piece: ", there"), "")
        XCTAssertEqual(ScribeText.separator(before: "hi", piece: "."), "")
        XCTAssertEqual(ScribeText.separator(before: "", piece: "hi"), "")
        XCTAssertEqual(ScribeText.separator(before: "hi\n", piece: "there"), "")
    }

    func test_scribeProcess_polisherResult_acceptsOrFallsBack() async {
        do {
            let polisher = MockPolisher(reply: "Hello, world.")
            let r = await ScribePolish.process(raw: "hello world", context: "", polisher: polisher,
                                               isWord: lexicon(common), autocorrect: { $1 })
            XCTAssertEqual(r.final, "Hello, world.")
            XCTAssertTrue(r.accepted)
            XCTAssertEqual(polisher.calls.first?.context, "")
        }
        do {
            var seen: [(String, String)] = []
            let fix: (String, String) -> String = { seen.append(($0, $1)); return $1.replacingOccurrences(of: "Helo", with: "Hello") }
            let r = await ScribePolish.process(raw: "helo", context: "Hi. ", polisher: nil, autocorrect: fix)
            XCTAssertEqual(seen.first?.0, "Hi. ")
            XCTAssertEqual(seen.first?.1, "Helo")
            XCTAssertEqual(r.final, "Hello")
            XCTAssertEqual(r.autocorrected, "Hello")
        }
        do {
            let none: (String, String) -> String = { $1 }
            let rewrite = MockPolisher(reply: "Something else entirely")
            var r = await ScribePolish.process(raw: "hello world", context: "", polisher: rewrite, isWord: lexicon(common), autocorrect: none)
            XCTAssertEqual(r.final, "Hello world")
            XCTAssertFalse(r.accepted)
            XCTAssertEqual(r.polished, "Something else entirely")

            r = await ScribePolish.process(raw: "hello", context: "Hi ", polisher: MockPolisher(reply: nil), autocorrect: none)
            XCTAssertEqual(r.final, "hello")

            let off = MockPolisher(reply: "Hello")
            off.isAvailable = false
            r = await ScribePolish.process(raw: "hello", context: "", polisher: off, autocorrect: none)
            XCTAssertEqual(r.final, "Hello")
            XCTAssertTrue(off.calls.isEmpty)

            r = await ScribePolish.process(raw: "hello", context: "", polisher: nil, autocorrect: none)
            XCTAssertEqual(r.final, "Hello")
        }
    }


    func test_scribePolish_systemAutocorrect_preservesLowercaseName() {
        XCTAssertEqual(ScribePolish.systemAutocorrect("I met", "ayush"), "ayush")
    }


    func test_scribePolish_queuePop_readyLimit() {
        var q = ScribeQueue()
        let a = q.enqueuePending(), b = q.enqueuePending()
        q.complete(b, text: "two")
        XCTAssertTrue(q.popReady(limit: 1).isEmpty) // a still pending: order kept
        q.complete(a, text: "one")
        XCTAssertEqual(q.popReady(limit: 1), ["one"])
        XCTAssertEqual(q.popReady(limit: 1), ["two"])
    }

    func test_scribePolish_writingLayout_freeRect() {
        let free = WritingLayout.freeRect(visible: CGRect(x: 100, y: 200, width: 1000, height: 800), magnification: 2,
                                          top: 60, bottom: 200, left: 48)
        XCTAssertEqual(free, CGRect(x: 124, y: 230, width: 976, height: 670))
    }

    func test_scribePolish_blockOriginClearOf_chromeAndBelowContent() {
        let free = CGRect(x: 48, y: 60, width: 900, height: 500)
        let size = CGSize(width: 300, height: 28)
        var r = ScribeText.blockOrigin(free: free, size: size, content: [], gap: 28)
        XCTAssertEqual(r.origin, CGPoint(x: 48, y: 60))
        XCTAssertFalse(r.needsScroll)
        // Content behind the toolbar (above `free`) doesn't count; content in `free` does.
        r = ScribeText.blockOrigin(free: free, size: size, content: [CGRect(x: 60, y: 0, width: 200, height: 50)], gap: 28)
        XCTAssertEqual(r.origin.y, 60)
        r = ScribeText.blockOrigin(free: free, size: size, content: [CGRect(x: 60, y: 100, width: 200, height: 100)], gap: 28)
        XCTAssertEqual(r.origin.y, 228)
        r = ScribeText.blockOrigin(free: free, size: size, content: [CGRect(x: 60, y: 400, width: 200, height: 150)], gap: 28)
        XCTAssertEqual(r.origin.y, 578)
        XCTAssertTrue(r.needsScroll)
    }
}

final class ScribeSentenceRangeTests: XCTestCase {
    func test_scribeSentenceRange_recent_sentence() {
        let text = "Hello there. how are you"
        let r = ScribePolish.recentSentenceRange(in: text)!
        XCTAssertEqual((text as NSString).substring(with: r), "how are you")
        XCTAssertEqual((("One\ntwo three" as NSString)).substring(with: ScribePolish.recentSentenceRange(in: "One\ntwo three")!), "two three")
        XCTAssertNil(ScribePolish.recentSentenceRange(in: "  "))
    }

    func test_scribeSentenceRange_formatted_smartInsert() {
        let id: (String, String) -> String = { $1 }
        func f(_ raw: String, _ ctx: String) -> String { ScribeText.formatted(raw: raw, context: ctx, autocorrect: id) }
        XCTAssertEqual(f("hello", ""), "Hello")
        XCTAssertEqual(f("world", "Hello"), " world")
        XCTAssertEqual(f(".", "Hello"), ".")
        XCTAssertEqual(f(",", "Hello"), ",")
        XCTAssertEqual(f("next", "Hello."), " Next")
        XCTAssertEqual(f("next", "Hello.\n"), "Next")
        XCTAssertEqual(f("word", "(") , "Word")
        XCTAssertEqual(f(")", "(word"), ")")
        XCTAssertEqual(f("i", "so"), " I")
        XCTAssertEqual(f("i'm", "so,"), " I'm")
        XCTAssertEqual(f("hi", "Ok"), " hi")
        XCTAssertEqual(f("  ", "Ok"), "")
    }

    // MARK: Segmenter

    private let words: Set<String> = ["hello", "world", "how", "are", "you", "the", "cat", "into", "in", "to", "this", "is", "a", "test", "write", "writing", "i", "am"]
    private func seg(_ s: String) -> String { ScribeText.segmented(s, isWord: { self.words.contains($0) }) }

    func test_scribeSegmenter_input_preservesUnknownsAndPunctuation() {
        do {
            XCTAssertEqual(seg("helloworld"), "hello world")
            XCTAssertEqual(seg("howareyou"), "how are you")
            XCTAssertEqual(seg("thecatintothe"), "the cat into the")
            XCTAssertEqual(seg("thisisatest"), "this is a test")
        }
        do {
            XCTAssertEqual(seg("hello worldhow"), "hello world how")
            XCTAssertEqual(seg("helloworld,howareyou?"), "hello world,how are you?")
            XCTAssertEqual(seg("test123thecat"), "test123the cat")
        }
        do {
            XCTAssertEqual(seg("xqzt"), "xqzt")
            XCTAssertEqual(seg("teh"), "teh")
            XCTAssertEqual(seg("helloworl"), "hello worl")
            let names: Set<String> = ["hi", "my", "name", "is"]
            XCTAssertEqual(ScribeText.segmented("himynameisayush", isWord: { names.contains($0) }), "hi my name is ayush")
            XCTAssertEqual(seg("hello"), "hello")
            XCTAssertEqual(seg(""), "")
        }
    }


    func test_scribeFormatting_recognizedPhrase_preservesTokenBoundaries() {
        do {
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "hello world i am", context: ""), "Hello world I am")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "how are you", context: "Hello."), " How are you")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "hello , world !", context: ""), "Hello, world!")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "  ", context: ""), "")
        }
        do {
            // The real spell checker accepts "ayu" but rejects "ayush" on this Mac.
            // These exercise the production formatter rather than a mock dictionary.
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "Ayush", context: ""), "Ayush")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "ayush", context: ""), "Ayush")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "My name is Ayush", context: ""), "My name is Ayush")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "ayush", context: "My name is"), " Ayush")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "Ayus", context: ""), "Ayus")
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "hi ayush", context: ""), "Hi Ayush")
        }
        do {
            // Mock lexicon with known words for testing ScribeSegmenter behavior.
            let common: Set<String> = ["thank", "you", "so", "much", "how", "are"]
            let names: Set<String> = ["ayush"]
            let lexicon = ScribeLexicon(isCommon: { common.contains($0) },
                                        isKnownName: { names.contains($0.lowercased()) })

            // Complete known words are split immediately by the segmenter.
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "thankyou so much", context: "", lexicon: lexicon),
                           "Thank you so much")

            // With minimal lexicon, segmenter splits based on the system spell checker for unknown pieces.
            let minimal: Set<String> = ["so"]
            let lexiconMinimal = ScribeLexicon(isCommon: { minimal.contains($0) })
            let result = ScribeText.formattedPhrase(raw: "so thankyou", context: "", lexicon: lexiconMinimal)
            // The segmenter finds "than" and "kyou" or keeps "thankyou" whole depending on spell checker
            XCTAssertTrue(result == "So thankyou" || result == "So than kyou", "Got: \(result)")

            // howar and you are known; howar is not a real word and stays whole.
            let howarKnown: Set<String> = ["how", "are", "you", "howar"]
            let lexiconHowar = ScribeLexicon(isCommon: { howarKnown.contains($0) })
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "howar you", context: "", lexicon: lexiconHowar),
                           "Howar you")

            // Names are never split, and a known name is capitalized at once.
            let lexiconNames = ScribeLexicon(isCommon: { _ in false },
                                             isKnownName: { names.contains($0.lowercased()) })
            XCTAssertEqual(ScribeText.formattedPhrase(raw: "ayush", context: "Hi", lexicon: lexiconNames),
                           " Ayush")
        }
    }


}

final class ScribeLockTests: XCTestCase {
    private let words: Set<String> = ["hello", "world", "how", "are", "you", "there", "goodbye"]
    private func isWord(_ word: String) -> Bool { words.contains(word) }

    func test_scribeLocks_repairConfidence_controlsRetention() {
        do {
            let merged = ScribePolish.merge(polished: "Hello world", raw: "helo world", isWord: isWord)!
            let locks = ScribePolish.confidentLocks(raw: "helo world", merged: merged, isWord: isWord)
            XCTAssertEqual(locks, [ScribeLock(range: NSRange(location: 0, length: 5), text: "Hello")])

            // Words are appended after the lock: it still matches, and the open part skips it.
            let later = "Hello world how ar"
            let valid = ScribePolish.validLocks(locks, in: later)
            XCTAssertEqual(valid, locks)
            let open = ScribePolish.openRange(in: later, locks: valid)!
            XCTAssertEqual((later as NSString).substring(with: open), "world how ar")
            XCTAssertNil(ScribePolish.openRange(in: "Hello", locks: ScribePolish.validLocks(locks, in: "Hello")))
        }
        do {
            let lock = ScribeLock(range: NSRange(location: 0, length: 5), text: "Hello")
            XCTAssertEqual(ScribePolish.validLocks([lock], in: "Hello there").count, 1)
            XCTAssertTrue(ScribePolish.validLocks([lock], in: "Help there").isEmpty)
            XCTAssertTrue(ScribePolish.validLocks([lock], in: "Hi").isEmpty)
        }
        do {
            let text = "Goodbye. Hello world how"
            let open = ScribePolish.openRange(in: text, locks: [])!
            XCTAssertEqual((text as NSString).substring(with: open), "Hello world how")
        }
        do {
            // A rewrite, an inserted word, and a protected name are never locked.
            XCTAssertTrue(ScribePolish.confidentLocks(raw: "xqz world", merged: "Goodbye world", isWord: isWord).isEmpty)
            XCTAssertTrue(ScribePolish.confidentLocks(raw: "hello", merged: "hello there", isWord: isWord).isEmpty)
            let names: (String) -> Bool = { $0 == "Ayush" || self.isWord($0) }
            XCTAssertTrue(ScribePolish.confidentLocks(raw: "Ayush arrived", merged: "Ayuah arrived", isWord: names).isEmpty)
        }
    }


}

import XCTest
@testable import CanvasKit

final class ScribeSegmenterTests: XCTestCase {
    private let common: Set<String> = [
        "hi", "my", "name", "is", "met", "today", "how", "are", "you", "thank", "so", "much", "went", "to", "the",
        "store", "can", "help", "me", "no", "where", "nowhere", "together", "note", "book", "notebook", "said",
        "hello", "world", "got", "her", "ther", "here", "version", "cat", "tail", "a", "i", "go",
    ]
    private let names: Set<String> = ["ayush"]
    /// "ayu" and "sh" are accepted as words by the system spell checker; the mock does too, as a trap.
    private let junk: Set<String> = ["ayu", "sh", "bea", "ul"]

    private func lexicon(personal: Set<String> = []) -> ScribeLexicon {
        ScribeLexicon(isCommon: { self.common.contains($0) }, isKnownName: { self.names.contains($0.lowercased()) },
                      personalNames: personal)
    }

    private func seg(_ s: String, pauses: [Double]? = nil) -> String {
        ScribeSegmenter.segment(s, lexicon: lexicon(), pauses: pauses)
    }

    func test_segmenter_words_preservesBoundaries() {
        do {
            XCTAssertEqual(seg("HimynameisAyush"), "Hi my name is Ayush")
            XCTAssertEqual(seg("himynameisayush"), "hi my name is ayush")
            XCTAssertEqual(seg("Imetayushtoday"), "I met ayush today")
            XCTAssertEqual(seg("howareyou"), "how are you")
            XCTAssertEqual(seg("thankyousomuch"), "thank you so much")
            XCTAssertEqual(seg("iwenttothestore"), "i went to the store")
            XCTAssertEqual(seg("canyouhelpme"), "can you help me")
        }
        do {
            for word in ["nowhere", "together", "notebook", "Ayush", "ayush"] { XCTAssertEqual(seg(word), word) }
        }
        do {
            XCTAssertEqual(seg("howar"), "howar")
            XCTAssertEqual(seg("Zorbith"), "Zorbith")
            XCTAssertEqual(seg("Zorbithsaidhi"), "Zorbith said hi")
            XCTAssertEqual(seg("Zorbithsaidhi".lowercased()), "zorbith said hi")
            XCTAssertEqual(seg("xyzq"), "xyzq")
        }
        do {
            // A mock where only a bare checker would accept the fragments: they are not in the lexicon.
            XCTAssertFalse(junk.contains { common.contains($0) })
            XCTAssertEqual(seg("Ayush"), "Ayush")
            let unknownName = ScribeLexicon(isCommon: { self.common.contains($0) })
            XCTAssertEqual(ScribeSegmenter.segment("Ayush", lexicon: unknownName), "Ayush")
            XCTAssertEqual(ScribeSegmenter.segment("himynameisAyush", lexicon: unknownName), "hi my name is Ayush")
            XCTAssertEqual(ScribeSegmenter.segment("hisayush", lexicon: unknownName), "his ayush")
            XCTAssertEqual(ScribeSegmenter.segment("Isabel", lexicon: unknownName), "Isabel")
        }
        do {
            let lex = lexicon(personal: ["zorbith"])
            XCTAssertEqual(ScribeSegmenter.segment("Zorbith", lexicon: lex), "Zorbith")
            XCTAssertEqual(ScribeSegmenter.segment("hizorbithtoday", lexicon: lex), "hi zorbith today")
        }
        do {
            XCTAssertEqual(seg("MynameisZorbith"), "My name is Zorbith")
            XCTAssertEqual(seg("GotZorbithToday"), "Got Zorbith Today")
            // All caps has no inner boundaries.
            XCTAssertEqual(seg("NASA"), "NASA")
        }
        do {
            XCTAssertEqual(seg("hello,worldhowareyou!"), "hello,world how are you!")
            XCTAssertEqual(seg("version2.0"), "version2.0")
            XCTAssertEqual(seg("thankyou   so\nmuch"), "thank you so much")
            XCTAssertEqual(seg("don'tgo"), "don't go")
            XCTAssertEqual(seg(""), "")
        }
        do {
            XCTAssertEqual(seg("hellowo"), "hellowo")
            XCTAssertEqual(seg("hellowor"), "hellowor")
            XCTAssertEqual(seg("helloworl"), "hello worl")
            XCTAssertEqual(seg("thankyou"), "thank you")
            XCTAssertEqual(seg("hello"), "hello")
        }
    }


    func test_scribeSegmenter_candidatesAre_distinctAndOrdered() {
        let c = ScribeSegmenter.candidates("hereto", lexicon: lexicon(), limit: 3)
        XCTAssertGreaterThanOrEqual(c.count, 2)
        XCTAssertEqual(Set(c.map(\.text)).count, c.count)
        XCTAssertEqual(c.map(\.cost), c.map(\.cost).sorted())
        XCTAssertEqual(c.first?.text, "here to")
        XCTAssertEqual(ScribeSegmenter.candidates("howareyou", lexicon: lexicon(), limit: 1).count, 1)
        XCTAssertEqual(ScribeSegmenter.candidates("ab cd", lexicon: lexicon(), limit: 3).first?.text, "ab cd")
    }

    func test_scribeSegmenter_pausePrior_movesBoundaryBetweenEquallyPlausibleSplits() {
        // Both "ab cd" and "abc d"-style splits are unknown-chunk costs; known pieces make a tie.
        let lex = ScribeLexicon(isCommon: { ["cat", "tail", "cattail", "ca", "ttail"].contains($0) && $0 != "cattail" })
        // "cattail" has two parses: "cat tail" (9.7+9.6) and "ca ttail" (9.8+9.4): "cat tail" is slightly cheaper.
        XCTAssertEqual(ScribeSegmenter.segment("cattail", lexicon: lex), "cat tail")
        // A long pause before the second "t" (index 3 is 't' of tail; index 2 is the 't' of cat's end)
        // pulls the boundary to index 2.
        var pauses = Array(repeating: 0.2, count: 7)
        pauses[2] = 1.2
        XCTAssertEqual(ScribeSegmenter.segment("cattail", lexicon: lex, pauses: pauses), "ca ttail")
        // Mismatched counts are ignored.
        XCTAssertEqual(ScribeSegmenter.segment("cattail", lexicon: lex, pauses: [0.2, 1.2]), "cat tail")
    }

    func test_scribeSegmenter_personalNames_fromText() {
        let names = ScribeSegmenter.personalNames(in: ["Hello. Ayush met Zorbith on Monday. We saw Bob", "Fine\nBeth is here"])
        XCTAssertTrue(names.contains("zorbith"))
        XCTAssertTrue(names.contains("monday"))
        XCTAssertFalse(names.contains("ayush"))   // sentence start
        XCTAssertFalse(names.contains("hello"))
        XCTAssertFalse(names.contains("al"))      // too short
        XCTAssertFalse(names.contains("beth"))    // line start
    }

    /// Uses this Mac's embedding and spell checker; the names are the whole point of the segmenter.
}

import XCTest
@testable import CanvasKit

final class ScribeTextTests: XCTestCase {
    func test_scribeText_normalized_collapsesWhitespace() {
        XCTAssertEqual(ScribeText.normalized("  hello \n world "), "hello world")
        XCTAssertNil(ScribeText.normalized("  \n"))
        XCTAssertNil(ScribeText.normalized(nil))
    }

    func test_scribeText_separator_behavior() {
        XCTAssertEqual(ScribeText.separator(before: ""), "")
        XCTAssertEqual(ScribeText.separator(before: "hi"), " ")
        XCTAssertEqual(ScribeText.separator(before: "hi\n"), "")
        XCTAssertEqual(ScribeText.separator(before: "hi "), "")
    }

    func test_scribeText_append_preservesOrDefaultsAttributes() {
        do {
            let bold = [NSAttributedString.Key.font: NSFont.boldSystemFont(ofSize: 20)]
            let base = NSMutableAttributedString(string: "a", attributes: TextFormatting.defaultAttributes)
            base.append(NSAttributedString(string: "b", attributes: bold))
            let result = ScribeText.appending(" c", to: base)
            XCTAssertEqual(result.string, "ab c")
            let font = result.attribute(.font, at: 3, effectiveRange: nil) as? NSFont
            XCTAssertEqual(font, bold[.font])
        }
        do {
            let result = ScribeText.appending("hi", to: NSAttributedString())
            XCTAssertEqual(result.string, "hi")
            XCTAssertEqual(result.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, TextFormatting.font(for: .body))
        }
    }


    func test_scribeText_removing_lastWord() throws {
        func removed(_ text: String) -> String? {
            ScribeText.removingLastWord(from: NSAttributedString(string: text))?.string
        }
        XCTAssertEqual(removed("hello world"), "hello")
        XCTAssertEqual(removed("hello"), "")
        XCTAssertEqual(removed("hello, world."), "hello,")
        XCTAssertEqual(removed("hello   world"), "hello")
        XCTAssertEqual(removed("hello world  "), "hello")
        XCTAssertEqual(removed("hello world\n"), "hello world")
        XCTAssertEqual(removed("hello\nworld"), "hello\n")
        XCTAssertEqual(removed("hello\r\n"), "hello")
        XCTAssertEqual(removed("  "), "")
        XCTAssertNil(removed(""))
        let styled = NSAttributedString(string: "a bc", attributes: [.underlineStyle: 1])
        let rest = try XCTUnwrap(ScribeText.removingLastWord(from: styled))
        XCTAssertEqual(rest.string, "a")
        XCTAssertNotNil(rest.attribute(.underlineStyle, at: 0, effectiveRange: nil))
    }

    func test_scribeText_tail_behavior() {
        XCTAssertEqual(ScribeText.tail(of: "a b c", words: 5), "a b c")
        XCTAssertEqual(ScribeText.tail(of: "a b\nc d e", words: 3), "…c d e")
        XCTAssertNil(ScribeText.tail(of: " \n", words: 3))
    }

    func test_scribeText_newBlockOrigin_avoidsObstacles() {
        let visible = CGRect(x: 100, y: 200, width: 800, height: 600)
        let size = CGSize(width: 240, height: 28)
        XCTAssertEqual(ScribeText.newBlockOrigin(visible: visible, inset: 24, size: size, obstacles: [], gap: 12),
                       CGPoint(x: 124, y: 224))
        let blocks = [CGRect(x: 100, y: 210, width: 300, height: 50), CGRect(x: 120, y: 270, width: 300, height: 40)]
        let origin = ScribeText.newBlockOrigin(visible: visible, inset: 24, size: size, obstacles: blocks, gap: 12)
        XCTAssertEqual(origin, CGPoint(x: 124, y: 322))
        let far = [CGRect(x: 2000, y: 0, width: 10, height: 10)]
        XCTAssertEqual(ScribeText.newBlockOrigin(visible: visible, inset: 24, size: size, obstacles: far, gap: 12).y, 224)
    }

    func test_scribeQueue_pendingLines_preservesOrderAndDeletion() {
        do {
            var q = ScribeQueue()
            let a = q.enqueuePending()
            let b = q.enqueuePending()
            q.enqueueDone("\n")
            q.complete(b, text: "world")
            XCTAssertTrue(q.popReady().isEmpty, "b waits for a")
            q.complete(a, text: nil)
            XCTAssertEqual(q.popReady(), [nil, "world", "\n"])
            XCTAssertTrue(q.isEmpty)
        }
        do {
            var q = ScribeQueue()
            XCTAssertFalse(q.dropLast())
            let a = q.enqueuePending()
            let b = q.enqueuePending()
            XCTAssertTrue(q.dropLast())
            q.complete(b, text: "late") // ignored
            q.complete(a, text: "first")
            XCTAssertEqual(q.popReady(), ["first"])
            XCTAssertTrue(q.isEmpty)
        }
        do {
            var q = ScribeQueue()
            let earlier = q.enqueuePending()
            let cancelled = q.enqueuePending()
            q.enqueueDone("\n", afterPendingID: cancelled)
            XCTAssertTrue(q.dropLastPendingLine())
            XCTAssertEqual(q.count, 1)
            q.complete(cancelled, text: "late result")
            q.complete(earlier, text: "keep")
            XCTAssertEqual(q.popReady(), ["keep"])

            _ = q.enqueuePending()
            let finished = q.enqueuePending()
            q.enqueueDone("\n", afterPendingID: finished)
            q.complete(finished, text: "recognized but blocked")
            XCTAssertTrue(q.dropLastPendingLine())
            XCTAssertEqual(q.count, 1)

            var returnsOnly = ScribeQueue()
            returnsOnly.enqueueDone("\n")
            XCTAssertFalse(returnsOnly.dropLastPendingLine())
            XCTAssertEqual(returnsOnly.popReady(), ["\n"])

            var idleLineThenReturn = ScribeQueue()
            let idle = idleLineThenReturn.enqueuePending()
            idleLineThenReturn.complete(idle, text: "keep this line")
            idleLineThenReturn.enqueueDone("\n") // Return had no line buffered to commit.
            XCTAssertFalse(idleLineThenReturn.dropLastPendingLine())
            XCTAssertEqual(idleLineThenReturn.count, 2)
        }
        do {
            var q = ScribeQueue()
            let earlier = q.enqueuePending()
            let id = q.enqueuePending()
            q.enqueueDone("\n", afterPendingID: id)

            XCTAssertTrue(q.dropLastForDelete())
            q.complete(id, text: "deleted line")
            q.complete(earlier, text: "keep this line")
            XCTAssertEqual(q.popReady(), ["keep this line"])
        }
    }


    func test_scribeText_modes_behavior() {
        XCTAssertTrue(InputMode.scribe.usesTabletInput)
        XCTAssertTrue(InputMode.scribe.usesLetterCell)
        XCTAssertFalse(InputMode.tablet.usesLetterCell)
        XCTAssertNotNil(InputMode.scribe.hint(penKey: .space, activation: .hold))
    }
}

import XCTest
@testable import CanvasKit

final class ScribeWidthTests: XCTestCase {
    func test_scribeWidth_defaultWidth_andPersistence() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = CanvasSettings()
        XCTAssertEqual(settings.scribeDefaultWidth, 10)
        let persistence = SettingsPersistence(settings: settings, defaults: defaults)
        settings.scribeDefaultWidth = 12.5
        let restored = CanvasSettings()
        let restoredPersistence = SettingsPersistence(settings: restored, defaults: defaults)
        XCTAssertEqual(restored.scribeDefaultWidth, 12.5)
        withExtendedLifetime((persistence, restoredPersistence)) {}
    }

    func test_scribeWidth_invalidStored_widthsKeepDefault() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for value in [-10.0, 0.0, 101.0, Double.nan, Double.infinity] {
            defaults.set(value, forKey: "settings.scribeDefaultWidth")
            let settings = CanvasSettings()
            let persistence = SettingsPersistence(settings: settings, defaults: defaults)
            XCTAssertEqual(settings.scribeDefaultWidth, 10)
            withExtendedLifetime(persistence) {}
        }
    }

    func test_scribeWidth_scribe_startsAtDefaultAndRestoresDrawingWidth() throws {
        try XCTSkipUnless(InputMode.scribe.isAvailable, "PencilKit handwriting recognition requires macOS 27 and a supported SDK.")
        let settings = CanvasSettings()
        settings.width = 3
        settings.handwritingToText = true
        let view = CanvasView(model: CanvasModel(), settings: settings)
        settings.inputMode = .write // Write toolbar choice enters Scribe with conversion on.
        defer { settings.inputMode = .pen; withExtendedLifetime(view) {} }
        XCTAssertEqual(settings.width, 10)
        settings.width = 15 // An in-session adjustment doesn't overwrite the default.
        settings.inputMode = .pen
        XCTAssertEqual(settings.width, 3)
        XCTAssertEqual(settings.scribeDefaultWidth, 10)
        settings.scribeDefaultWidth = 12.5
        settings.inputMode = .scribe
        XCTAssertEqual(settings.width, 12.5)
        settings.inputMode = .pen
        XCTAssertEqual(settings.width, 3)
    }
}
