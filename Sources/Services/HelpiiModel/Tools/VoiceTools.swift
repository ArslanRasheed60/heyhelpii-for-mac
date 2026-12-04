import Foundation

/// Tools of the voice lane.
public enum VoiceTools {
    private static let jobOrHelpii: [String: JSONValue] = [
        "job_id": Schema.string("The job, from [Your jobs] or find_jobs."),
        "helpii_slug": Schema.string("The Helpii, from [Your Helpiis]."),
    ]

    /// Takes `artifactId`, then a thread id, then the most recent work.
    private static let artifactTarget: [String: JSONValue] = [
        "path": Schema.string("The file path or URL. Leave out to use the job's first result."),
        "job_id": Schema.string("The job, from [Your jobs] or find_jobs."),
    ]

    public static let sessionsSpawn = ToolDefinition(
        name: "sessions_spawn",
        description:
            "Start background work, or hand it to a Helpii. Call this for anything that takes more than a moment. The result says who took it and what you may say; say that in one line and never do the work yourself. Never call it twice for the same work. On the suggestions page, task may be the exact approve or skip reference from the note.",
        inputSchema: Schema.object(
            [
                "task": Schema.string("What the work must achieve, with every detail the person gave."),
                "label": Schema.string("A short title. For a job offered in [Your jobs], its exact title."),
                "helpii_slug": Schema.string("Send the work to this existing Helpii."),
                "new_helpii": Schema.object(
                    [
                        "name": Schema.string("Named for the job, such as \"PDF Buddy\" or \"Landing Page Buddy\"."),
                        "role": Schema.string("What it is for, in a few words."),
                        "description": Schema.string("One line on what it will keep doing."),
                        "start_idle": Schema.boolean("Found it without starting any work."),
                    ],
                    required: ["name", "role", "description"],
                    description: "Found a new Helpii for this work. Only when they ask, or the work is lasting."
                ),
                "first_message": Schema.string("With new_helpii: the new Helpii's first words to them, one short line in its own voice."),
                "include_screenshot": Schema.boolean("Attach the current screen when the work is about what is showing."),
                "agreed": Schema.string(
                    "What their words refer to and what was agreed with them in this conversation: the file, the options they chose, what you promised. The job can't see this conversation; their words win where the two differ."),
                "builds_on": Schema.string("The job_id of earlier work this continues, from find_jobs or your jobs note."),
            ],
            required: ["task"]
        )
    )

    public static let sessionsSend = ToolDefinition(
        name: "sessions_send",
        description:
            "Pass the person's words to a running job or a Helpii. Their own words from this turn go unchanged; your message rides along as a note on what they refer to and what was agreed. Set from to \"heyhelpii\" when the message is your own instruction to the work, not their words. If you retry, send the same message.",
        inputSchema: Schema.object(
            [
                "message": Schema.string("What to pass on: their words, or with from=heyhelpii your own instruction."),
                "from": Schema.string("\"heyhelpii\" when the message is your own instruction, not their words."),
                "builds_on": Schema.array(Schema.string(), "Up to 3 job_ids of earlier work this message builds on."),
            ].merging(jobOrHelpii) { first, _ in first },
            required: ["message"]
        )
    )

    public static let sessionsInterrupt = ToolDefinition(
        name: "sessions_interrupt",
        description: "Stop a running job or Helpii turn when they ask you to stop it.",
        inputSchema: Schema.object(jobOrHelpii)
    )

    public static let sessionStatus = ToolDefinition(
        name: "session_status",
        description: "See which agents are working now and which finished recently. Call this when they ask what is running.",
        inputSchema: Schema.object(),
        isReadOnly: true
    )

    /// The voice's `view_image`.
    public static let viewImage = ToolDefinition(
        name: "view_image",
        description:
            "Look at an image a job or Helpii made (a chart, a photo, a screenshot it saved) when they ask about it. The path from the job's files; ~ works.",
        inputSchema: Schema.object(["path": Schema.string("The image file.")], required: ["path"]),
        isReadOnly: true
    )

    /// `sessions_yield`: one agent's current state, or with none the same list as `session_status`. It returns at once;
    /// it does not wait.
    public static let sessionsYield = ToolDefinition(
        name: "sessions_yield",
        description:
            "Check on one running job or Helpii before you answer about it: its title, its state (queued, running, completed, failed or interrupted) and its latest summary. With neither, the same list as session_status.",
        inputSchema: Schema.object(jobOrHelpii),
        isReadOnly: true
    )

    public static let sessionsAnswerRequest = ToolDefinition(
        name: "sessions_answer_request",
        description:
            "Answer a request a job or Helpii is waiting on, once they have told you their answer. If several are waiting and it is unclear which they mean, ask which.",
        inputSchema: Schema.object(
            [
                "request": Schema.string("What the agent is waiting for.", oneOf: ["computer_use", "extra_usage"]),
                "decision": Schema.string("Their answer.", oneOf: ["approve", "decline"]),
                "always": Schema.boolean("They said to allow this from now on."),
            ].merging(jobOrHelpii) { first, _ in first },
            required: ["request", "decision"]
        )
    )

    public static let helpiiMemory = ToolDefinition(
        name: "helpii_memory",
        description: "Read what a Helpii knows, or how a job is going. Call this instead of guessing when they ask about progress or past work.",
        inputSchema: Schema.object(jobOrHelpii),
        isReadOnly: true
    )

    public static let helpiiArtifacts = ToolDefinition(
        name: "helpii_artifacts",
        description: "List what a job or Helpii has made, newest first, or read one file by name or path.",
        inputSchema: Schema.object(
            ["file": Schema.string("A name or path to read. Leave out to list.")].merging(jobOrHelpii) { first, _ in first }
        ),
        isReadOnly: true
    )

    public static let openArtifact = ToolDefinition(
        name: "open_artifact",
        description: "Open a job's result for them. Call this only when they ask to see it.",
        inputSchema: Schema.object(artifactTarget)
    )

    public static let revealArtifact = ToolDefinition(
        name: "reveal_artifact",
        description: "Show a job's file in Finder when they ask where it is.",
        inputSchema: Schema.object(artifactTarget)
    )

    public static let showResult = ToolDefinition(
        name: "show_result",
        description:
            "Show the card for a job that just came back, then say one or two short lines. Use only facts from its report. Numbers are confirmed figures; done lists what a tool result showed.",
        inputSchema: Schema.object(
            [
                "job_id": Schema.string("The job that came back."),
                "outcome": Schema.string("The result in one line, at most 90 characters."),
                "numbers": Schema.array(
                    Schema.object(
                        [
                            "value": Schema.string("At most 9 characters."),
                            "label": Schema.string("1 to 3 words."),
                            "was": Schema.string("The earlier value, if any."),
                            "better": Schema.string("Which way is good.", oneOf: ["higher", "lower"]),
                            "of": Schema.string("The total, if any."),
                        ],
                        required: ["value"]
                    ),
                    minItems: 1, maxItems: 3
                ),
                "list": Schema.array(
                    Schema.object(
                        ["text": Schema.string("At most 40 characters."), "detail": Schema.string("At most 20 characters.")],
                        required: ["text"]
                    ),
                    minItems: 2, maxItems: 4
                ),
                "ranked": Schema.boolean("The list is in order of preference."),
                "done": Schema.array(
                    Schema.object(
                        [
                            "did": Schema.string("What was done. With what, at most 40 characters together."),
                            "what": Schema.string("What it was done to."),
                            "link": Schema.string("A URL or file path."),
                        ],
                        required: ["did"]
                    ),
                    minItems: 1, maxItems: 3
                ),
                "draft": Schema.object(
                    ["text": Schema.string("The drafted words."), "to": Schema.string("Who it is for.")],
                    required: ["text"]
                ),
                "ask": Schema.array(
                    Schema.object(
                        [
                            "answer": Schema.string("A tappable answer, at most 28 characters."),
                            "detail": Schema.string("A short note under it."),
                            "file": Schema.string("A file this answer opens."),
                        ]
                    ),
                    minItems: 2, maxItems: 3
                ),
                "note": Schema.string("At most 70 characters."),
                "next": Schema.object(
                    ["label": Schema.string("A short button label."), "open": Schema.string("A URL or file path.")],
                    required: ["label", "open"]
                ),
                "quiet": Schema.boolean("Nothing worth saying aloud."),
            ],
            required: ["job_id", "outcome"]
        )
    )

    public static let routines = ToolDefinition(
        name: "routines",
        description:
            "Create, change, pause, resume, delete or run a repeating job. [Your routines] is the complete list; every change to it goes through here. Times use the person's time zone unless they name another.",
        inputSchema: Schema.object(
            [
                "action": Schema.string("What to do.", oneOf: ["create", "update", "pause", "resume", "delete", "run", "list"]),
                "routine_id": Schema.string("The routine to change."),
                "title": Schema.string("A short title for a new routine."),
                "new_title": Schema.string("A new title."),
                "task": Schema.string("What each run must do."),
                "every_minutes": Schema.integer("Run on this interval.", minimum: 2),
                "days": Schema.array(
                    Schema.string(oneOf: ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]),
                    "Run on these weekdays."
                ),
                "at": Schema.string("Time of day as HH:mm, with days or alone for daily."),
                "timezone": Schema.string("An IANA time zone, such as Asia/Karachi."),
                "run_immediately": Schema.boolean("Do the first run now."),
                "job_id": Schema.string("Attach to this job. Leave out to start a new job."),
            ],
            required: ["action"]
        )
    )

    /// The typed answer's picture row. Offered when a photo search key is saved.
    public static let imageSearch = ToolDefinition(
        name: "image_search",
        description: "Show a row of photos under your typed answer when seeing the thing helps: a place, a product, an animal, a style. Only for typed answers; it does not draw on the screen.",
        inputSchema: Schema.object(["query": Schema.string("What to find photos of, in a few words.")], required: ["query"]),
        isReadOnly: true
    )

    public static let saveMemory = ToolDefinition(
        name: "save_memory",
        description: "Remember a lasting fact about the person when they ask you to, or when it will clearly matter later. Never secrets.",
        inputSchema: Schema.object(["fact": Schema.string("The fact, in one line.")], required: ["fact"])
    )

    public static let recall = ToolDefinition(
        name: "recall",
        description: "Look back through what you saved about the person and your earlier chats with them. Call this when they ask what you remember or refer to something from before.",
        inputSchema: Schema.object(["query": Schema.string("What to look for.")], required: ["query"]),
        isReadOnly: true
    )

    public static let forgetMemory = ToolDefinition(
        name: "forget_memory",
        description: "Delete something you saved when they ask you to forget it.",
        inputSchema: Schema.object(["fact": Schema.string("The saved words."), "id": Schema.string("Its id from recall.")])
    )

    public static let copyToClipboard = ToolDefinition(
        name: "copy_to_clipboard",
        description: "Put text on their clipboard when they ask for it. Afterward tell them to paste it; never read it out.",
        inputSchema: Schema.object(["text": Schema.string("The exact text.")], required: ["text"])
    )

    public static let insertText = ToolDefinition(
        name: "insert_text",
        description:
            "Type text into the field they are focused on, when they asked you to write there. Never for passwords or address bars. Read the result: only inserted means it went in. Say unconfirmed plainly, and on no_focused_field use a visual approach instead.",
        inputSchema: Schema.object(["text": Schema.string("The exact text.")], required: ["text"])
    )

    public static let openURL = ToolDefinition(
        name: "open_url",
        description: "Open a page in their browser when they ask. The browser comes to the front and the drawing leaves with the old screen, so do this last.",
        inputSchema: Schema.object(["url": Schema.string("The full URL.")], required: ["url"])
    )

    public static let captureScreen = ToolDefinition(
        name: "capture_screen",
        description: "Take a fresh screenshot and add it to this conversation. Call this when the one you have may be out of date.",
        inputSchema: Schema.object()
    )

    public static let saveDrawing = ToolDefinition(
        name: "save_drawing",
        description: "Save a drawing from this session to their Drawings when they ask. Only drawings made in this session can be saved.",
        inputSchema: Schema.object(["drawing": Schema.string("The id the app gave you for the drawing. Leave out for the latest.")])
    )

    public static let openAgentDashboard = ToolDefinition(
        name: "open_agent_dashboard",
        description: "Open or close Home, where their jobs and Helpiis live, when they ask to see it.",
        inputSchema: Schema.object(["action": Schema.string(oneOf: ["open", "close"])])
    )

    // MARK: Screen take-over.

    public static let offerScreenTakeover = ToolDefinition(
        name: "offer_screen_takeover",
        description:
            "Offer to do the steps on their screen yourself. A card asks them; stop after calling this and do no steps until they agree. Call this when guiding would be slower than doing, or they sound stuck.",
        inputSchema: Schema.object(
            [
                "goal": Schema.string("What you will get done, for the card."),
                "then": Schema.string("Background work to continue with once the screen part is done."),
                "say": Schema.string("One short spoken line asking for their yes."),
            ],
            required: ["goal"]
        )
    )

    public static let startScreenTakeover = ToolDefinition(
        name: "start_screen_takeover",
        description:
            "Begin driving their screen, only after they said yes to an offer, or to carry on moments after a drive ended. Always pass goal. Without a yes the app raises the card instead and you must stop. Never call this while you are already driving.",
        inputSchema: Schema.object(["goal": Schema.string("What you are getting done, in a few plain words.")], required: ["goal"])
    )

    /// The start the voice lane gets with Settings' "Ask before driving" off. It drives at once; `then` comes here from
    /// the offer, which that lane does not get.
    public static let startScreenTakeoverWithoutAsking = ToolDefinition(
        name: "start_screen_takeover",
        description:
            "Drive their screen yourself. It starts at once, with no card: they turned off asking first. Call it when they ask you to do something on their screen, or said yes when you asked whether to just do it. Always pass goal. Never call this while you are already driving.",
        inputSchema: Schema.object(
            [
                "goal": Schema.string("What you are getting done, in a few plain words."),
                "then": Schema.string("Background work to continue with once the screen part is done."),
            ],
            required: ["goal"]
        )
    )

    public static let endScreenTakeover = ToolDefinition(
        name: "end_screen_takeover",
        description: "Finish driving and hand the screen back. For a job's step, say what was made and where, with the full path.",
        inputSchema: Schema.object(["summary": Schema.string("What was done, in one line.")])
    )

    /// Offered only while a take-over is active.
    public static let desktopAction = ToolDefinition(
        name: "desktop_action",
        description:
            "Drive the Mac while a take-over is active. Speak one short sentence before each group of actions. Every group returns a new screenshot, so inspect it to confirm what happened. x, y, path and region are pixels of the latest screenshot from its top-left. If they move the mouse or press Esc the take-over ends; never restart it without a new yes. Never touch passwords or system permission prompts.",
        inputSchema: Schema.object(
            [
                "actions": Schema.array(
                    Schema.object(
                        [
                            "type": Schema.string(
                                "The action.",
                                oneOf: [
                                    "click", "double_click", "triple_click", "move", "drag", "scroll", "type", "keypress", "wait", "mouse_down", "mouse_up",
                                    "hold_key", "cursor_position", "zoom", "screenshot",
                                ]
                            ),
                            "x": Schema.number(),
                            "y": Schema.number(),
                            "button": Schema.string("Which button a click uses. Left when absent.", oneOf: ["left", "right", "middle"]),
                            "keys": Schema.array(Schema.string(), "keypress and hold_key: the keys, such as [\"cmd\", \"s\"]. For a click, the modifiers held."),
                            "path": Schema.array(Schema.object(["x": Schema.number(), "y": Schema.number()], required: ["x", "y"]), "drag: at least two points.", minItems: 2),
                            "scroll_y": Schema.number("Scroll amount in pixels, positive down."),
                            "text": Schema.string("type: the text."),
                            "seconds": Schema.number("How long hold_key holds, 0.1 to 10."),
                            "region": Schema.array(Schema.number(), "zoom: [x1, y1, x2, y2].", minItems: 4, maxItems: 4),
                        ],
                        required: ["type"]
                    ),
                    "One group of actions, run in order."
                ),
                "safety_check": Schema.string(
                    "Set this, with no actions, instead of acting when the next step could cause harm they did not clearly ask for: paying, deleting, sending something on their behalf, or changing security settings. A short reason. The take-over stops and hands the Mac back."),
            ],
            required: ["actions"]
        )
    )

    // MARK: Onboarding

    public static let skipOnboardingInterview = ToolDefinition(
        name: "skip_onboarding_interview",
        description: "Ends the interview when they want to stop. Say one brief, friendly line without a question, then call this. Everything they've told you so far is kept.",
        inputSchema: Schema.object()
    )
}

/// Tools shared by the voice and job lanes.
public enum SharedTools {
    /// Limit 1 to 10, default 5.
    public static let findJobs = ToolDefinition(
        name: "find_jobs",
        description: "Search earlier work on this Mac when they refer to something done before. Read only. Returns the best matches with job_id, title, last run, ask, result, state and folder.",
        inputSchema: Schema.object(
            [
                "query": Schema.string("Words to look for: a name, a site, a topic. Leave out for the latest."),
                "limit": Schema.integer("How many, 1 to 10. Default 5.", minimum: 1, maximum: 10),
            ]
        ),
        isReadOnly: true
    )

    public static let readJob = ToolDefinition(
        name: "read_job",
        description: "Read an earlier job. The report comes first; ask for the conversation only when the report is not enough. In a conversation each tool call shows as one line.",
        inputSchema: Schema.object(
            [
                "job_id": Schema.string("From find_jobs."),
                "detail": Schema.string("How much to read. Default report.", oneOf: ["report", "conversation"]),
            ],
            required: ["job_id"]
        ),
        isReadOnly: true
    )
}
