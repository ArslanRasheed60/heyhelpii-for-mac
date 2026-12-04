import Testing
@testable import HelpiiSound

private func classify(_ mark: MarkSoundInput) -> MarkSound? {
    var classifier = MarkSoundClassifier()
    return classifier.classify(mark)
}

private let cardBox = SoundBox(minX: 100, minY: 100, maxX: 200, maxY: 200)

private func box(centeredAt x: Double, _ y: Double) -> SoundBox {
    SoundBox(minX: x - 5, minY: y - 5, maxX: x + 5, maxY: y + 5)
}

@Suite("Mark sound classification")
struct MarkSoundClassifierTests {
    @Test("sfx plays its payload only from the accepted names", arguments: ["tada", "ding", "nope", "stamp", "sparkle", "whoosh", "boing", "page-turn"])
    func sfxAccepted(name: String) {
        #expect(classify(MarkSoundInput(kind: "dot", role: "sfx", payload: name)) == MarkSound(events: [MarkSoundEvent(id: name)]))
    }

    @Test("sfx with any other name is silent, whatever else the mark carries")
    func sfxRejected() {
        #expect(classify(MarkSoundInput(kind: "dot", role: "sfx", payload: "fanfare")) == nil)
        #expect(classify(MarkSoundInput(kind: "dot", role: "sfx")) == nil)
        #expect(classify(MarkSoundInput(kind: "line", role: "sfx", payload: "fanfare", sound: "tada")) == nil)
    }

    @Test("snd adds an event at 0, tape at 0.12")
    func sndField() {
        #expect(classify(MarkSoundInput(kind: "dot", sound: "photo-drop")) == MarkSound(events: [MarkSoundEvent(id: "photo-drop", at: 0)]))
        #expect(classify(MarkSoundInput(kind: "dot", sound: "tape")) == MarkSound(events: [MarkSoundEvent(id: "tape", at: 0.12)]))
    }

    @Test("Erase has the eraser texture and keeps earlier events")
    func erase() {
        #expect(classify(MarkSoundInput(kind: "edit", editOperation: "erase")) == MarkSound(texture: .eraser))
        #expect(classify(MarkSoundInput(kind: "edit", sound: "tada", editOperation: "erase")) == MarkSound(texture: .eraser, events: [MarkSoundEvent(id: "tada")]))
    }

    @Test("Move-like edits slide", arguments: ["move", "moveTo", "scale"])
    func slideEdits(operation: String) {
        #expect(classify(MarkSoundInput(kind: "edit", editOperation: operation)) == MarkSound(events: [MarkSoundEvent(id: "slide")]))
    }

    @Test("startOver clears the card list and plays page-clear")
    func startOver() {
        var classifier = MarkSoundClassifier()
        _ = classifier.classify(MarkSoundInput(kind: "rect", role: "paper", box: cardBox))
        #expect(classifier.drawnCardBoxes == [cardBox])
        #expect(classifier.classify(MarkSoundInput(kind: "edit", editOperation: "startOver")) == MarkSound(events: [MarkSoundEvent(id: "page-clear")]))
        #expect(classifier.drawnCardBoxes.isEmpty)
        #expect(classifier.classify(MarkSoundInput(kind: "line", box: box(centeredAt: 150, 150)))?.texture == .felt)
    }

    @Test("Highlight edit plays highlighter; any other edit is silent")
    func otherEdits() {
        #expect(classify(MarkSoundInput(kind: "edit", editOperation: "highlight")) == MarkSound(events: [MarkSoundEvent(id: "highlighter")]))
        #expect(classify(MarkSoundInput(kind: "edit", editOperation: "recolor")) == nil)
        #expect(classify(MarkSoundInput(kind: "edit")) == nil)
    }

    @Test("Roles add their event", arguments: [("type", "type-keys"), ("copy", "copy-tick"), ("target", "target-ping"), ("hover", "target-ping")])
    func roles(role: String, id: String) {
        #expect(classify(MarkSoundInput(kind: "dot", role: role)) == MarkSound(events: [MarkSoundEvent(id: id)]))
    }

    @Test("Button role adds nothing: the app plays it when the real button goes up")
    func buttonRole() {
        #expect(classify(MarkSoundInput(kind: "dot", role: "button")) == nil)
    }

    @Test("part3d and highlight kinds")
    func kinds() {
        #expect(classify(MarkSoundInput(kind: "part3d")) == MarkSound(events: [MarkSoundEvent(id: "build-3d")]))
        #expect(classify(MarkSoundInput(kind: "highlight")) == MarkSound(events: [MarkSoundEvent(id: "highlighter")]))
    }

    @Test("Written text has the writing texture")
    func writing() {
        #expect(classify(MarkSoundInput(kind: "text", text: "Hello")) == MarkSound(texture: .writing))
    }

    @Test("Pill roles write silently", arguments: ["label", "num", "cheer", "button"])
    func pillRoles(role: String) {
        #expect(classify(MarkSoundInput(kind: "text", role: role, text: "Hello")) == nil)
    }

    @Test("Blank text writes silently, by JavaScript's trim", arguments: [nil, "", "   ", "\n\t", "\u{00A0}", "\u{FEFF}", "\u{2003}"] as [String?])
    func blankText(text: String?) {
        #expect(classify(MarkSoundInput(kind: "text", text: text)) == nil)
    }

    @Test("U+0085 and a zero-width space are not trimmed by JavaScript", arguments: ["\u{0085}", "\u{200B}"])
    func notBlankText(text: String) {
        #expect(classify(MarkSoundInput(kind: "text", text: text))?.texture == .writing)
    }

    @Test("Text keeps events added before it")
    func textEvents() {
        #expect(classify(MarkSoundInput(kind: "text", role: "type", text: "abc")) == MarkSound(texture: .writing, events: [MarkSoundEvent(id: "type-keys")]))
        #expect(classify(MarkSoundInput(kind: "text", role: "label", sound: "gel-pop", text: "abc")) == MarkSound(events: [MarkSoundEvent(id: "gel-pop")]))
    }

    @Test("Stroke kinds are felt off a card", arguments: ["line", "circle", "ellipse", "rect", "poly", "path", "molecule"])
    func strokeKinds(kind: String) {
        #expect(classify(MarkSoundInput(kind: kind)) == MarkSound(texture: .felt))
    }

    @Test("Kinds that are not strokes are silent", arguments: ["dot", "image", "window", "marquee"])
    func nonStrokeKinds(kind: String) {
        #expect(classify(MarkSoundInput(kind: kind, role: "source")) == nil)
    }

    @Test("Stroke with outline false is silent, even an arrow")
    func outlineFalse() {
        #expect(classify(MarkSoundInput(kind: "rect", outlineDisabled: true)) == nil)
        #expect(classify(MarkSoundInput(kind: "arrow", outlineDisabled: true)) == nil)
        #expect(classify(MarkSoundInput(kind: "rect", sound: "whoosh", outlineDisabled: true)) == MarkSound(events: [MarkSoundEvent(id: "whoosh")]))
    }

    @Test("Arrows and heads flick 0.04 s before the end")
    func penFlick() {
        let flick = MarkSoundEvent(id: "pen-flick", at: -0.04, fromEnd: true)
        #expect(classify(MarkSoundInput(kind: "arrow")) == MarkSound(texture: .felt, events: [flick]))
        #expect(classify(MarkSoundInput(kind: "line", hasHead: true)) == MarkSound(texture: .felt, events: [flick]))
        #expect(classify(MarkSoundInput(kind: "dot", hasHead: true)) == nil)
    }

    @Test("Events keep the bridge's order")
    func eventOrder() {
        let sound = classify(MarkSoundInput(kind: "arrow", role: "target", sound: "whoosh"))
        #expect(sound?.events.map(\.id) == ["whoosh", "target-ping", "pen-flick"])
    }

    @Test("A stroke's middle within 12 units of a card is pencil", arguments: [
        (150.0, 150.0, DrawingSoundTexture.pencil),
        (88.0, 150.0, .pencil),
        (212.0, 212.0, .pencil),
        (87.99, 150.0, .felt),
        (150.0, 212.01, .felt),
        (400.0, 400.0, .felt),
    ])
    func onCard(x: Double, y: Double, texture: DrawingSoundTexture) {
        var classifier = MarkSoundClassifier()
        _ = classifier.classify(MarkSoundInput(kind: "image", box: cardBox))
        #expect(classifier.classify(MarkSoundInput(kind: "line", box: box(centeredAt: x, y)))?.texture == texture)
    }

    @Test("A card's own outline counts as on a card, because the box is recorded first")
    func ownOutline() {
        var classifier = MarkSoundClassifier()
        #expect(classifier.classify(MarkSoundInput(kind: "rect", role: "paper", box: cardBox))?.texture == .pencil)
    }

    @Test("A stroke with no box is felt even with cards drawn")
    func noBox() {
        var classifier = MarkSoundClassifier()
        _ = classifier.classify(MarkSoundInput(kind: "image", box: cardBox))
        #expect(classifier.classify(MarkSoundInput(kind: "line"))?.texture == .felt)
    }

    @Test("Silent card marks are still recorded")
    func silentCards() {
        var classifier = MarkSoundClassifier()
        #expect(classifier.classify(MarkSoundInput(kind: "image", box: cardBox)) == nil)
        #expect(classifier.drawnCardBoxes == [cardBox])
    }

    @Test("Card marks", arguments: [
        (MarkSoundInput(kind: "rect", role: "paper"), true),
        (MarkSoundInput(kind: "dot", role: "photo"), true),
        (MarkSoundInput(kind: "image"), true),
        (MarkSoundInput(kind: "image", role: "label"), true),
        (MarkSoundInput(kind: "image", role: "source"), false),
        (MarkSoundInput(kind: "scene3d"), true),
        (MarkSoundInput(kind: "part3d"), true),
        (MarkSoundInput(kind: "label3d"), true),
        (MarkSoundInput(kind: "stage3d"), false),
        (MarkSoundInput(kind: "line", hasStage: true), true),
        (MarkSoundInput(kind: "line"), false),
    ])
    func cardMarks(mark: MarkSoundInput, isCard: Bool) {
        #expect(mark.isCardMark == isCard)
    }

    @Test("Reset forgets the cards, as clear does")
    func reset() {
        var classifier = MarkSoundClassifier()
        _ = classifier.classify(MarkSoundInput(kind: "image", box: cardBox))
        classifier.reset()
        #expect(classifier.classify(MarkSoundInput(kind: "line", box: cardBox))?.texture == .felt)
    }
}

@Suite("Mark sound message")
struct MarkSoundMessageTests {
    private let sound = MarkSound(events: [MarkSoundEvent(id: "tada")])

    @Test("No placement yet means 0.02 and 0.4")
    func unplaced() {
        let message = MarkSoundMessage(sound: sound, startsIn: nil)
        #expect(message.delay == 0.02)
        #expect(message.duration == 0.4)
    }

    @Test("Delay and duration are clamped at 0")
    func clamped() {
        let message = MarkSoundMessage(sound: sound, startsIn: (delay: -1, duration: -2))
        #expect(message.delay == 0)
        #expect(message.duration == 0)
    }

    @Test("Parses the bridge's JSON")
    func fullJSON() throws {
        let json = #"{"texture":"pencil","events":[{"id":"tape","at":0.12},{"id":"pen-flick","at":-0.04,"end":true},{"id":"tada"}],"delay":0.5,"dur":1.25}"#
        let message = try #require(MarkSoundMessage(json: json))
        #expect(message.sound.texture == .pencil)
        #expect(message.sound.events == [
            MarkSoundEvent(id: "tape", at: 0.12),
            MarkSoundEvent(id: "pen-flick", at: -0.04, fromEnd: true),
            MarkSoundEvent(id: "tada"),
        ])
        #expect(message.delay == 0.5)
        #expect(message.duration == 1.25)
    }

    @Test("Null texture, missing fields and bad events are tolerated")
    func lenientJSON() throws {
        let message = try #require(MarkSoundMessage(json: #"{"texture":null,"events":[{"at":1},{"id":7},{"id":"ding"}]}"#))
        #expect(message.sound == MarkSound(events: [MarkSoundEvent(id: "ding")]))
        #expect(message.delay == 0)
        #expect(message.duration == 0)
    }

    @Test("An unknown texture is none, negative delay and duration clamp")
    func clampedJSON() throws {
        let message = try #require(MarkSoundMessage(json: #"{"texture":"crayon","delay":-3,"dur":-4}"#))
        #expect(message.sound.texture == nil)
        #expect(message.delay == 0)
        #expect(message.duration == 0)
    }

    @Test("Anything but a JSON object is ignored", arguments: ["", "not json", "[1,2]", "7"])
    func invalidJSON(json: String) {
        #expect(MarkSoundMessage(json: json) == nil)
    }
}
