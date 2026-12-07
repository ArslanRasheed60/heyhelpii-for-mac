# HeyHelpii

**An AI assistant that lives in your Mac's notch.** Hold a key and talk, or type: it answers out loud, draws on your
screen to explain things, points at what it means, and hands longer work to background agents called Helpiis.

Free and open source. It runs on your own API keys (BYOK): no account, no subscription, no server in between. Requests go
straight from your Mac to the providers you choose.

<!-- Demo: add a 20–30 second screen recording here, e.g. ![HeyHelpii demo](docs/demo.gif) -->

## Install

**Requirements:** a Mac with Apple silicon (M1 or later) and macOS 14.2 or later.

1. Download `HeyHelpii-<version>.dmg` from the [latest release](https://github.com/ArslanRasheed60/heyhelpii-for-mac/releases/latest).
2. Open the DMG and drag **HeyHelpii** into **Applications**.
3. Open HeyHelpii from Applications. The first time, macOS blocks it, because this build is not yet signed by an
   Apple-verified developer:
   - Click **Done** (or **OK**) on the warning.
   - Open **System Settings › Privacy & Security**, scroll down to **Security**, and click **Open Anyway** next to
     "HeyHelpii was blocked".
   - Confirm with **Open Anyway** and your Mac password. From then on it opens normally.
   - On macOS 14 you can instead right-click HeyHelpii in Applications, choose **Open**, then **Open** again.
4. Follow the first-run setup: choose a model and a voice, paste your keys (see [Start free](#start-free-in-3-steps)),
   then allow what HeyHelpii asks for:
   - **Microphone** and **Speech Recognition**, to hear you.
   - **Accessibility**, to work with other apps and use the shortcut.
   - **Screen & System Audio Recording**, to see your screen when you ask.

   If a permission doesn't take, open System Settings › Privacy & Security, find it, turn HeyHelpii off and on again,
   and reopen the app.

<details>
<summary>Still blocked? Use Terminal</summary>

```sh
xattr -dr com.apple.quarantine /Applications/HeyHelpii.app
```

This removes the "downloaded from the internet" flag from the app. Only do it for a copy you downloaded from this
repository's releases.
</details>

To update, quit HeyHelpii, drag the new version into Applications and replace the old one. Your keys and settings stay.

## Start free in 3 steps

1. **Get a free model key.** Pick one:
   - **Google Gemini** has a free tier: create a key at [aistudio.google.com/apikey](https://aistudio.google.com/apikey).
   - **OpenRouter** offers free models: create a key at [openrouter.ai/keys](https://openrouter.ai/keys), choose
     "Custom endpoint" with the address `https://openrouter.ai/api/v1`, and pick a model whose name ends in `:free`.
   - **Fully offline:** run a model with [Ollama](https://ollama.com) and choose "Custom endpoint".
2. **Pick a voice.** Pick one:
   - **Fish Audio** has a free model that sounds natural: get a key at [fish.audio](https://fish.audio).
   - **Deepgram** gives new accounts $200 in free credit: get a key at [console.deepgram.com](https://console.deepgram.com).
     It also improves listening.
   - **No key:** HeyHelpii uses your Mac's voice. Download a Premium one in System Settings › Accessibility › Spoken
     Content › System voice › Manage Voices for a much better sound.
3. **Install and open the app** (see [Install](#install)), paste the keys on the first-run pages, and grant the
   permissions it asks for.

Free tiers have limits and can change, and some providers may use free-tier prompts to improve their products.

## Recommended setup

For the best results, use paid keys:

| For | Recommended |
|---|---|
| The model | **Anthropic** (Claude) or **OpenAI** (GPT): the most reliable for agents, tools and reading your screen |
| The voice | **ElevenLabs** or **Fish Audio** on a paid model for the most natural voices; **OpenAI** or **Gemini** voices also work with the same key as your model |

With pay-as-you-go keys you pay the provider for what you use; each request includes a screenshot, so heavy use costs more.

> **Before you run it.** HeyHelpii's agents can run shell commands, read and write files in the folders you give them,
> and control your mouse and keyboard. By default each command and each take-over waits for your yes; you can change
> that in Settings › Agents.

## What it does

- **Voice.** Hold Control + Option and speak. The reply is spoken, and shown as captions if you turn them on.
- **Chat.** Type in the notch or in the Home window. Attach files or your screen.
- **Drawing.** Answers can be drawn over your screen: diagrams, steps, 3D figures, with the cursor pointing as it speaks.
- **Helpiis and jobs.** Give an agent a task and carry on working. Progress shows in the notch and on a deck of cards;
  the result comes back as a card, files and a short report.
- **Driving your Mac.** With your go-ahead, HeyHelpii can click and type for you in any app.
- **Dictation, routines, skills, lessons and suggestions.**

## Providers

| For | Choices |
|---|---|
| The model | Anthropic, OpenAI, Google Gemini, or any server that speaks OpenAI's chat format (Ollama, LM Studio, OpenRouter, Groq and others) |
| Speaking | Gemini, OpenAI, Fish Audio, Deepgram, ElevenLabs; the Mac's own voice when none can speak |
| Listening | Deepgram with a key, otherwise Apple's speech recognition |
| Photos in drawings | Pexels with a key, otherwise Wikimedia Commons |

Add keys during first-run setup or in Settings › API Keys. They are stored in your Mac's Keychain and nowhere else.

## Requirements

- macOS 14.2 or later (the glass look needs macOS 26).
- Apple's Swift toolchain. The Command Line Tools are enough; Xcode is not required.
- No third-party packages.

## Build from source

```sh
HEYHELPII_SIGNING_IDENTITY="<your code-signing identity>" ./scripts/build-app.sh release
open build/HeyHelpii.app
```

Sign with a stable identity. macOS ties Keychain access and the Accessibility, Screen Recording and Microphone
permissions to the app's signature, so an unsigned or ad-hoc build asks for them again after every rebuild. For a quick
local try you can pass `--adhoc-development` instead of setting the identity.

On first launch the app asks which model and which voice to use and for their keys, then walks you through the
permissions it needs and a short tour.

## Tests

```sh
./scripts/test.sh              # build once, then run every module's tests
./scripts/test.sh NotchCore    # one module
./scripts/check-layers.py      # the layering rule and the manifest
```

## How the code is laid out

One Swift package, about fifty small modules in five layers. A module may import only from its own layer or the ones
below it.

```
Sources/
  Core/       models and rules with no I/O: jobs, skills, notch state, cursor motion, drawing marks
  Services/   the outside world: model providers, speech, sound, macOS access
  Design/     the design system
  Features/   everything on screen: notch, cursor, drawing, Home window, Settings, onboarding
  App/        the three features that tie it together, and the executable
Tests/        one test target per module
```

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains the layers, how the features talk to each other, and where to add a
provider or a feature.

## Sound effects

The app has places for chimes and drawing sounds but ships none. Put your own `.wav` files in `Resources/Sounds` under
the names listed in `Sources/Services/HelpiiSound/SoundResourceCatalog.swift` and they are bundled at build time.
Without them the app is silent apart from the voice.

## Not included yet

- Signing in to outside apps (connectors).
- Controlling a web browser through an extension.

## Your data

Chats, jobs, skills and settings stay on your Mac, in `~/Library/Application Support/HeyHelpii` and the app's
preferences. Settings › Account › "Erase all local data" removes them.

## Contributing

Contributions are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md), and report security problems privately as described
in [SECURITY.md](SECURITY.md).

## Author

Built by Arslan Rasheed ([@ArslanRasheed60](https://github.com/ArslanRasheed60)). If HeyHelpii helps you, a star on GitHub
helps others find it.

## Licence

MIT. See [LICENSE](LICENSE). The bundled fonts (Barlow, Patrick Hand) are under the SIL Open Font License 1.1.
