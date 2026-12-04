import Foundation

/// The longer explanations behind the info buttons on Settings pages. Rows keep a short title and, at most, a few
/// words; anything more lives here.
public enum SettingsInfo {
    // General
    public static let glass = "See-through glass for the window and the notch. Off gives a solid dark look."
    public static let dock = "Off, HeyHelpii lives in the notch only."
    public static let contentProtection = "Hides HeyHelpii from screenshots, recordings and screen sharing."
    public static let reportBug = "Saves diagnostics to a folder on this Mac."
    public static let welcomeTour = "Run the guided tour and interview again. You keep your jobs, and HeyHelpii proposes three more."

    // Account
    public static let erase = "Erases your chats, agents and settings from this Mac. This can't be undone."

    // Agents
    public static let agentFolder = "Where agents work and save what they make."
    public static let autoApprove = "Long tasks keep running without asking. Uses more of your API key."
    public static let suggestTasks = "New suggestions every 24 hours, shown in the morning notch."
    public static let askBeforeCommands = "Shell commands and outside tool actions wait for your yes on a card. Off, they run right away."
    public static let askBeforeDriving = "Shows a Go ahead card before HeyHelpii takes over your mouse and keyboard. Off, it starts right away."
    public static let announcements = "HeyHelpii stays quiet during calls and screen sharing, and routines finish quietly in Do Not Disturb. Finished work waits in the chat."
    public static let speakUpdates = "HeyHelpii says when a job starts and what it got done."
    public static let cursorUpdates = "A finished job's reply streams in a bubble next to your cursor."
    public static let agentAccess = "macOS permissions agents inherit. Click one to review it in System Settings."
    public static let nothingGranted = "Agents ask when a task needs access to your data."

    // Routines
    public static let routines = "Routines only run while this Mac is awake and HeyHelpii is open."

    // Voice
    public static let captions = "Shows what HeyHelpii says at the bottom of the screen, word by word."
    public static let automaticLanguage = "Answers in the language you speak. Turn off to pick up to 5."
    public static let speechSpeed = "Applies from the next spoken reply."

    // Microphone
    public static let microphoneTest = "Speak normally. The bars move as HeyHelpii hears you."

    // Dictation
    public static let dictionary = "Up to 50 words. HeyHelpii leans toward these spellings for names and jargon."
    public static let dictationLanguage = "Auto-detect follows you across languages, even mid-sentence. Pick one language for the best accuracy."

    // Cursor
    public static let hideCursor = "The cursor companion disappears and no longer tags along."

    // Developer
    public static let freshSession = "Clears this session's earlier turns. Its note and memory are still written."
    public static let conversation = "A model and effort for the open conversation only. Others keep the one brain model."
    public static let skillsInNotch = "Pins active skill logos inside the notch."
    public static let upcomingMeetings = "A countdown notch before each Google Calendar event."
    public static let languageStep = "Asks which languages to speak before the color picker."
    public static let factoryReset = "Stops what's running, erases everything HeyHelpii keeps on this Mac, resets its permissions and starts from the first run."

    /// Every text above, for checks on their length.
    public static let all: [String] = [
        glass, dock, contentProtection, reportBug, welcomeTour, erase, agentFolder, autoApprove, suggestTasks,
        askBeforeCommands, askBeforeDriving, announcements, speakUpdates, cursorUpdates, agentAccess, nothingGranted, routines, captions,
        automaticLanguage, speechSpeed, microphoneTest, dictionary, dictationLanguage, hideCursor, freshSession,
        conversation, skillsInNotch, upcomingMeetings, languageStep, factoryReset,
    ]
}
