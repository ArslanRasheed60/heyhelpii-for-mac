# Security

HeyHelpii runs on your own API keys and can run commands, read files and control your Mac when you allow it, so
security reports matter.

## Reporting a problem

Please don't open a public issue for a security problem. Report it privately through GitHub instead:
**Security › Report a vulnerability** on this repository.

Include what you found, how to reproduce it, and what it could expose (keys, files, actions on the Mac). You'll get a
reply as soon as possible, and credit in the fix's release notes if you'd like it.

## What counts

- A way for an API key to leave the Keychain, appear in logs, files, URLs or requests to the wrong host.
- A way for an agent to act outside the folders it was given, or to skip "Ask before commands" or "Ask before driving".
- A way for a web page, file or message to make HeyHelpii run commands or take actions the user didn't ask for.
- Anything that sends your data somewhere other than the providers you chose.

## Supported versions

Only the latest release gets security fixes.
