public enum DictationCopy {
    public static let dictatingLabel = "Dictating"
    public static let dictatingHandsFreeLabel = "Dictating (hands-free)"
    public static let transcribingLabel = "Transcribing"
    public static let failedFallbackLabel = "Dictation failed. Try again"

    public static let clipboardNoticeTitle = "Copied to your clipboard"
    public static let clipboardNoticeSubtitle = "Press ⌘V to paste"
    public static let learnedWordSmallLine = "Added to your dictionary"
    public static let learnedWordAction = "Remove"
    public static let learnedWordActionHelp = "Take this word out of your dictionary"

    public static let revealShortcutRefusal = "one sec, the shortcut is yours as soon as i finish!"

    public static let enableAccessibilityToUse = "Dictation needs Accessibility turned on for HeyHelpii."
    public static let microphoneNeeded = "Dictation needs access to your microphone."
    public static let enableAccessibilityToInsert = "Turn on Accessibility for HeyHelpii so it can type your dictation."
    public static let speechRecognitionNeeded = "Enable Speech Recognition in Settings → Permissions."

    public static let settingsLanguageSection = "Language"
    public static let settingsLanguageFootnote = "Auto-detect keeps up when you switch languages mid-sentence. Choose one language for the best accuracy."
    public static let settingsAutoDetectTitle = "Auto-detect language"
    public static let settingsAutoDetectSubtitle = "HeyHelpii works out your language while you talk."
    public static let settingsSearchPlaceholder = "Search languages"
    public static let settingsDictionarySection = "Dictionary"
    public static let settingsDictionaryFootnote = "Up to 50 words. HeyHelpii leans toward these spellings — names, jargon, product words."
    public static let settingsAddWordPlaceholder = "Add a word"
    public static let settingsAddWordButton = "Add"

    public static func settingsNoLanguagesMatch(_ query: String) -> String {
        "No languages match \"\(query)\""
    }

    public static let announcementTitle = "Introducing dictation"
    public static let announcementBody = "Hold your shortcut and speak. HeyHelpii cleans it up and types it in."
    public static let announcementShortcutRow = "Shortcut"
    public static let announcementNotSet = "Not set"
    public static let announcementChange = "Change"
    public static let announcementCancel = "Cancel"
    public static let announcementLanguageRow = "Language"
    public static let announcementAutoDetect = "Auto-detect"
    public static let announcementConflict = "Already used by another shortcut."
    public static let announcementGotIt = "Got it"
    public static let announcementClose = "Close"

    static func learnedWordAccessibility(_ word: String) -> String {
        "Added \(word) to your dictionary"
    }
}
