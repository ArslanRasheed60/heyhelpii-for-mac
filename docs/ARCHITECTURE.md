# Architecture

HeyHelpii is one Swift package with about fifty small modules. Each module is a target in `Package.swift`, has its own
folder under `Sources/` and its own test target under `Tests/`.

## Layers

Modules sit in five layer folders. A module may import only from its own layer or the layers below it:

```
            App
             |
          Features
          /   |   \
   Design  Services
        \     |
          Core
```

| Layer | Folder | What belongs there | May import |
|---|---|---|---|
| Core | `Sources/Core` | Models, state machines and rules. No windows, no network, no files beyond what is passed in. | Core |
| Services | `Sources/Services` | Everything that reaches outside the process: model APIs, speech, sound, macOS APIs. | Core, Services |
| Design | `Sources/Design` | The design system: colours, type, controls, the glass look. | Core, Design |
| Features | `Sources/Features` | What is on screen and how it behaves: notch, cursor, drawing, Home window, Settings, onboarding. | Core, Services, Design, Features |
| App | `Sources/App` | The app's three features, the shared context, and the executable. | everything |

`scripts/check-layers.py` reads every `import` line and fails if a module reaches upward, or if `Package.swift` lists
dependencies that differ from what a module really imports. Run it with the tests.

## The modules

**Core**

| Module | Holds |
|---|---|
| `JobsKit` | Jobs, their runs, the agent roster, work folders |
| `SkillsKit` | The skill library: files, import, export, research |
| `NotchCore` | What the notch shows and when: the presenter, its resolver, sizing, animation curves |
| `CursorMotionKit` | The on-screen cursor's motion and state machine |
| `DrawingMarks`, `DrawingPacing`, `Drawing3DKernel` | A drawing's marks, its timing, and the 3D shape kernel |
| `ProactiveKit` | Suggestions, the morning brief, meeting countdown rules |
| `ShortcutsKit`, `DictationKit` | Shortcut and dictation rules |
| `InkNotesKit` | The note format agents write |
| `DocumentText` | Text out of office documents |

**Services**

| Module | Reaches |
|---|---|
| `HelpiiModel` | The model providers: requests, streaming, tools, prompts, lanes |
| `VoiceKit` | Listening and speaking: capture, recognisers, synthesiser protocols |
| `DeepgramKit`, `FishAudioKit`, `ElevenLabsKit`, `HostedVoicesKit` | One speech provider each |
| `HelpiiSound` | Chimes and drawing sounds |
| `SystemContext` | Screen capture, permissions, the frontmost app, diagnostics |
| `DictationKitSystem`, `ShortcutsKitTap`, `ProactiveKitPlatform` | The live macOS side of their Core module |

**Design**: `HelpiiDesign`.

**Features**: `NotchUI`, `NotchChatUI`, `CursorLayers`, the drawing stack (`DrawingProgram`, `DrawingRender`,
`DrawingPen`, `Drawing3DStage`, `DrawingHost`), `GuidanceKit`, `TakeoverKit`, `LessonsKit`, `EdgeDeckKit`,
`HomeWindowKit`, `ViewersKit`, `InkNotesUI`, `SettingsKit`, `OnboardingKit`, `PortraitsKit`, `DictationKitUI`,
`ShortcutsKitUI`.

**App**

| Module | Role |
|---|---|
| `AppCore` | The shared `AppContext`, the feature interfaces, `FeatureRegistry`, `FeatureModule`, `AppContainer` |
| `CompanionApp` | The Companion feature: voice turns, speech routing, drawings, driving the Mac |
| `SurfacesApp` | The Surfaces feature: the notch, the cursor overlay, the job deck, onboarding |
| `WorkApp` | The Work feature: jobs and agents, the Home window, Settings, skills, routines |
| `HeyHelpii` | The executable: builds the context and the features and starts them |

## How the app is assembled

```
HeyHelpii (executable)
  └─ AppShell
       ├─ AppContext            paths, preferences, key ring, conversation store, capture registry
       └─ AppContainer
            ├─ CompanionFeature ─┐
            ├─ SurfacesFeature  ─┼─ each publishes its interface in context.features
            └─ WorkFeature      ─┘
```

- **`AppContext`** is everything the features share. Building it has no side effect: no window, no Keychain read.
- **`FeatureModule`** is the life cycle every feature follows: `prepare`, `start`, `stop`.
- **`AppContainer`** owns the features and runs that life cycle in the order they were added.
- **`FeatureRegistry`** (`context.features`) is how features reach each other. A feature publishes an interface
  (`WorkInterface`, `CompanionInterface`, `SurfacesInterface`); the others resolve it when they act and get `nil` if it is
  not there. Features never import one another, so each can be built and tested alone with fakes for the rest.

### A voice request

1. `ShortcutsKit` sees Control + Option held; `CompanionFeature` starts listening through `VoiceKit` (Deepgram with a
   key, otherwise Apple's recogniser).
2. The words, a screenshot from `SystemContext` and the recent chat become a turn.
3. `HelpiiModel` streams the reply and runs the tools the model calls.
4. The reply is spoken through the first speech provider that can speak the chosen voice, drawn by the drawing stack,
   shown in the notch by `SurfacesFeature`, and saved by the conversation store.

### A job

1. A job is asked for by voice, in Home, in the notch, by a routine or from a suggestion. All of them call
   `WorkInterface.startJob`.
2. `JobsKit` stores the job; the job lane in `WorkFeature` runs it turn by turn with `HelpiiModel`.
3. The lane's tools run commands and edit files inside the job's workspace, run a small JavaScript program that batches
   tool calls, and can ask `CompanionFeature` for a step on the Mac.
4. Progress goes to `SurfacesFeature` (notch strip, deck cards); the result becomes a card, files and a report.

## Adding a provider

**A server that speaks OpenAI's chat format** needs no code: choose "Custom endpoint" in Settings › API Keys.

**A model provider with its own wire format**

1. Add a case to `LLMProvider` (`Sources/Services/HelpiiModel/API/ModelErrors.swift`) and follow the compiler: the
   request and stream handling live in `ProviderWire.swift` and `ModelClient.swift`, its model list and effort levels in
   `ModelCatalog.swift`.
2. Add its key to `KeyRingProvider` (`Sources/App/AppCore/Foundation/APIKeyRing.swift`).
3. Offer it on the Settings card (`Sources/App/WorkApp/SettingsKeyRings.swift`).
4. Give it a line for its first-run card in `SetupCopy.modelProviderLine`
   (`Sources/Features/OnboardingKit/Intro/SetupModels.swift`). Without one its card shows a name alone and is shorter
   than the card beside it.

**A speech provider**

1. Make a module in `Sources/Services` with its request code and voice list (see `ElevenLabsKit` for a small one).
2. Add a key store and a line synthesiser in `Sources/App/CompanionApp` (see `CompanionElevenLabs.swift`) and add its
   route to the routing synthesiser in `CompanionLiveSystem.swift`.
3. Add it to `KeyRingProvider.voiceProviders` and to the voices card and Voice page.
4. Give it a line for its first-run card in `SetupCopy.voiceProviderLine`
   (`Sources/Features/OnboardingKit/Intro/SetupModels.swift`).

## Adding a feature

1. Put its model and rules in a Core module and its views in a Features module, each with tests.
2. If it has its own life cycle, give it a root object that conforms to `FeatureModule`, and add it to the container in
   `AppShell`.
3. If other features need to call it, declare an interface protocol in `AppCore/Architecture` and publish it with
   `context.features.provide(_:by:)`.

## Testing

`scripts/test.sh` builds the whole package once and then runs each module's tests in its own process, so a module's
tests cannot disturb another's. Tests use fakes for the screen, the microphone, the Keychain and the network; none of
them opens a real window or calls a service.
