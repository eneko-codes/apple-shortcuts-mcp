# CLAUDE.md

## Data

Do not run an existing shortcut the owner made: its contents cannot be inspected before running it, and running one is arbitrary code (it could send a message, delete files, buy something). A shortcut cannot be created or installed programmatically, only run, so a test shortcut is one the owner makes, named `TESTING: ...`, with harmless actions only. Tests run against fakes with invented data.

## Apple technology

Everything is an Apple event to `com.apple.shortcuts.events`, the faceless helper that runs a shortcut without opening the Shortcuts app, built and sent by this server and never through Scripting Bridge (`scripts/check-no-scripting-bridge.sh` fails the packaging and a test when it, or any Objective-C, comes back). `ShortcutsTerms` holds the dictionary's codes, `ShortcutsConnection` sends one event, `ShortcutsSession` checks the error number of every reply and `EventShortcutsStore` builds and decodes the events. A failed read is `ToolError.readFailed` with the property and the number; only the missing value is empty. `sdef "/System/Library/CoreServices/Shortcuts Events.app"` is the authority, and `SdefTests` checks that every class, property and command used belongs to an access group the entitlement grants.

`duplicate` is in the standard suite but fails with -10000 against the real helper (measured on macOS 27.3, also from AppleScript), so no tool uses it. `move` and `exists` of the standard suite are not used: the folder is set through the `folder` property and existence is read from the object. `/usr/bin/shortcuts` is a separate route this server deliberately does not take.

## Names

- **`expected_name` is the present full name** of the shortcut or folder. `shortcuts_run`, `shortcuts_move`, `shortcuts_delete` and `shortcuts_delete_folder` read the object first (`ShortcutsTools.named`), refuse a mismatch with both names and send nothing. The confirmation check comes first, before any read.
- **A run says which shortcut ran** (`Format.runResult`), and the log names it by name and id. `CallRecord` takes names only from `expected_name` and from the objects a tool returns, so the input and the output of a shortcut never reach the log: keep it that way.
- **`shortcuts_move` declares `unconfirmedBecause`.** It is an ordinary edit that can be undone by moving again, except back to the top level, which the description says.

## Limits

Sizes are constants in `Configuration`, and the schemas, descriptions and instructions quote them by interpolation; nothing is a setting, because the extension's manifest passes no argument. The run waits `Configuration.runTimeoutSeconds` for the event and the whole call is abandoned at `Configuration.callDeadline`, both inside `ToolStandard.timeLimit`. `shortcuts_list` and `shortcuts_list_folders` are paged by the store: it reads the ids of every match in one event, slices the page, then reads each property of the page in one event (`name of every shortcut whose id is A or id is B`), never one event per cell and never a range of elements, which the helper refuses. Searching is a `whose` clause with `contains`, never a filter in Swift. `shortcuts_run` cuts another program's output with `Notice.cutForGood`, whole items first for a list or a record. `BoundsTests` holds every bound, notice and length to this, and the README's figures to the constants.

Writes are read back until they settle: move, rename, create and delete read again for at most `ToolError.settleSeconds` seconds, and a change not seen by then is `ToolError.writeNotSettled`, which says it is not known whether it was made. Create finds the new object by comparing ids before and after. `run` is one event, never repeated, preceded by a read of the shortcut's name so a missing id runs nothing.
