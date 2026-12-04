# Contributing to HeyHelpii

Thanks for helping. HeyHelpii is a native macOS app that runs on your own API keys (BYOK): no account, no server of its
own. Please keep it that way.

## Getting started

1. macOS 14.2 or later and Apple's Swift toolchain. The Command Line Tools are enough; Xcode is optional.
2. Clone the repo and run the tests:
   ```sh
   ./scripts/test.sh
   ./scripts/check-layers.py
   ```
3. Build and run the app:
   ```sh
   HEYHELPII_SIGNING_IDENTITY="<your code-signing identity>" ./scripts/build-app.sh release
   open build/HeyHelpii.app
   ```
   Use a stable signing identity. macOS ties Keychain access and privacy permissions to the signature, so an ad-hoc
   build (`--adhoc-development`) asks for them again after every rebuild.
4. On first launch, add your own keys. Never commit a key, a `.env` file, or anything from your Keychain.

## How to send a change

1. Open an issue first for anything larger than a small fix, so we can agree on the approach.
2. Fork, branch from `main`, and keep each pull request to one change.
3. Make sure `./scripts/test.sh` and `./scripts/check-layers.py` pass.
4. Describe what changed and why, and how you tested it. Add screenshots for UI changes.

## Ground rules

- **Keep the layers.** A module imports only from its own layer or the ones below it
  (see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)). Need something from a higher layer? Pass it in as a protocol or
  a closure. The layer check fails otherwise.
- **Features don't import each other.** They talk through the interfaces in `Sources/App/AppCore/Architecture`.
- **Every change comes with a test.** Each module has its own test target in `Tests/`. Tests must not open real
  windows, drive the screen, read the Keychain or call a network service; use the module's fakes.
- **No third-party packages** without discussion first.
- **Keys stay secret.** Keys live in the Keychain and go only in a request's authorization header. Never log, print or
  store them anywhere else.
- **Your data stays local.** Don't add telemetry, accounts or servers.
- **Minimal text in the UI.** Short titles; one short line at most. Put explanations behind an info button.
- **Plain comments.** Say what the code does and why, in a sentence or two.
- **Only contribute what you have the right to.** Your own code, text, icons and sounds, or material under a licence
  compatible with MIT. Don't copy code, prompts, text or assets from other apps.

## Adding things

- **A model or voice provider:** see "Adding a provider" in the architecture guide.
- **A module:** add a folder in the right layer under `Sources/`, a matching `Tests/<Name>Tests`, and both targets in
  `Package.swift`. The manifest lists exactly the modules each target imports; the layer check verifies it.
- **A sound:** add a `.wav` to `Resources/Sounds` under a name from `SoundResourceCatalog`. Only sounds you made or
  may redistribute.

## Reporting bugs and security issues

- Bugs: open an issue with your macOS version, what you did, and what happened. Settings › General › Report a bug
  saves diagnostics to a folder you can attach; check it for anything private first.
- Security problems (for example a way for a key to leak): please don't open a public issue. Contact the maintainer
  privately first.

## Licence

By contributing, you agree that your contribution is licensed under the [MIT License](LICENSE).
