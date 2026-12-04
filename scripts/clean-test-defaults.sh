#!/bin/bash
# Test suites make throwaway UserDefaults domains (a known prefix and a UUID, or the pool's
# heyhelpii.tests.pool.<module>.<pid>.<n>). cfprefsd keeps an empty ~/Library/Preferences/<domain>.plist behind even
# after removePersistentDomain. This removes only files named exactly that way; nothing else in Preferences is touched.
# (Harnesses reuse pooled names, `TestSuites.swift`: each distinct suite a live test process touches holds one of
# cfprefsd's 256 open files, and too many broke every app's settings until cfprefsd was restarted, 2026-11-10.)
set -euo pipefail
python3 -I - "$HOME/Library/Preferences" <<'PY'
import os, re, sys
prefixes = [
    "HelpiiModelTests-", "CursorMotionKitTests.", "CursorTest-", "DrawingPenTests.", "HeyHelpii.tests.onboarding.",
    "HeyHelpii.tests.resume.", "HeyHelpiiPreview-", "PortraitsKitTests.", "Practice-", "PracticeSubmit-",
    "SettingsKitTests.", "SystemContextTests.", "helpii-design-tests-", "companion-", "cursor-shape-", "cursor-spot-",
    "deepgram-tests-", "drawinghost.tests.", "fish-tests-", "ink-brief-tests-", "ink-ui-tests-", "key-ring-shell-",
    "key-ring-tests-", "lessonskit-tests-", "models-page-", "notchchatui-", "heyhelpii.keys.ephemeral.",
    "heyhelpii.tests.devmodel.", "provider-roster-", "shell-tests-", "stage-tests-", "surfaces.test.",
    "voice-ring-tests-", "voicekit.tests.", "work-tests-", "reset-test-",
]
pattern = re.compile("^(?:(?:" + "|".join(map(re.escape, prefixes)) + r")[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
                     + r"|heyhelpii\.tests\.pool\.[A-Za-z0-9_]+\.[0-9]+\.[0-9]+)\.plist$")
folder = sys.argv[1]
removed = 0
for entry in os.scandir(folder):
    if entry.is_file(follow_symlinks=False) and pattern.match(entry.name):
        os.remove(entry.path)
        removed += 1
print(f"Removed {removed} leftover test defaults files.")
PY
