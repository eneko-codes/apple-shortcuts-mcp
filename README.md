# apple-shortcuts-mcp

A local MCP server, written in Swift, that lets Claude list, run and organize the macOS **Shortcuts** library through **Shortcuts Events**, the faceless helper app macOS ships for exactly this. It ships as a Claude extension.

No network, no credential, no cloud API: everything happens over Apple events sent to a process already on the machine, and the gate is macOS Automation consent, not authentication.

Not affiliated with or endorsed by Apple Inc.

## Names

Every tool that reads or changes one shortcut or folder takes its id, and every result and receipt shows the name beside each id. Running, moving and deleting a shortcut and renaming or deleting a folder also take `expected_name`, the name the caller believes the object has. The call reads the present name first, and when it differs it runs and changes nothing and answers with both names; letter case and surrounding spaces are ignored, nothing else. The result of a run says which shortcut ran, by name and id.

## Tools

Results are JSON with the dictionary's own names: `id`, `name`, `subtitle`, `folder`, `color`, `acceptsInput`, `actionCount`. Reading, running, organizing, saving an icon and deleting are separate tools, so each has its own permission switch in Claude Desktop.

| Tool | What it does |
|---|---|
| `shortcuts_status` | Checks whether this server may control Shortcuts, by asking macOS without sending an Apple event or raising a dialog, and names the folders you chose. It reads no shortcuts and runs nothing. |
| `shortcuts_choose_folder` | Opens the macOS folder panel, where you choose the folders the server may use. |
| `shortcuts_list` | Lists shortcuts, 25 shortcuts to a page, at most 50, in the order Shortcuts Events keeps them. `query` matches the name only and `folder` is a folder id; both are `whose` clauses answered by Shortcuts Events. Reading a page takes up to 60 seconds. |
| `shortcuts_get` | Reads one shortcut by id. macOS exposes no way to read the actions inside a shortcut. |
| `shortcuts_list_folders` | Lists folders (id, name), 50 to a page, at most 100. |
| `shortcuts_run` | Runs one shortcut through Shortcuts Events, in the background and without opening the Shortcuts app. Requires `expected_name` and `confirm=true`. This server cannot know what a shortcut does and cannot undo it. The call stops waiting after 150 seconds, which does not stop the shortcut. |
| `shortcuts_move` | Sets a shortcut's folder, reads it back and fails if it is not there. Requires `expected_name`. |
| `shortcuts_create_folder` | Makes a folder, read back. |
| `shortcuts_rename_folder` | Renames a folder, read back. Requires `expected_name`. |
| `shortcuts_export_icon` | Saves a shortcut's icon as a TIFF file directly in the folder you chose last, adding a number when the name is taken. |
| `shortcuts_delete`, `shortcuts_delete_folder` | Delete, require `expected_name` and `confirm=true`, and check the object is gone. A folder must be empty: one that still holds shortcuts is refused with their count. |

## What it reaches

The server runs inside the App Sandbox with the entitlements in `Resources/entitlements.plist`: `com.apple.security.scripting-targets` for Shortcuts Events with the access groups `com.apple.shortcuts.run` and `com.apple.shortcuts.organize`, `com.apple.security.files.user-selected.read-write` with `com.apple.security.files.bookmarks.app-scope` for the folders you choose, and its log folder. It cannot open your other files or use the network. A shortcut it runs is not limited by this sandbox.

No folder of yours is written into its code or its entitlements. `shortcuts_export_icon` saves in the folder you chose last, in the macOS folder panel that `shortcuts_choose_folder` opens; until you choose one it saves nothing and says so. A chosen folder is open to the server with everything inside it, so choose the narrowest one that serves. The choice is kept in the server's own sandbox container as a security-scoped bookmark and holds after a restart. To withdraw every choice, delete `chosen-folders.plist` from `~/Library/Containers/codes.eneko.apple-shortcuts-mcp/Data/Library/Application Support` and restart Claude.

macOS asks once, the first time a tool sends Shortcuts Events an Apple event, whether the server may control it; the answer is under System Settings → Privacy & Security → Automation → `apple-shortcuts-mcp` → Shortcuts Events. `shortcuts_status` never raises the dialog, and it cannot say granted or denied while Shortcuts Events is not running.

## Log

Every call of every tool is logged, reads included, to `~/Library/Logs/codes.eneko.mcp/apple-shortcuts-mcp-<date>.jsonl`, one JSON object a line, readable by your account only and kept for 90 days. A line holds the time, the tool, its effect and the kind of object, the name and id of each shortcut or folder it touched, how many there were, the outcome, the kind of error and the duration. A call that runs or deletes is written once before it acts and once after. A line never holds the input given to a shortcut, its output, a search text or a result.

## Install

### Requirements

- macOS 27.3 or later
- Swift 6.0 or later (Xcode 27 ships it)
- A code signing identity. Ad-hoc works, but every rebuild then asks for permission again.

### Build and install

Releases carry the source only, so you build the package yourself. Run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it (set `MCPB_SIGN_IDENTITY` to a certificate of your own to keep permissions across rebuilds), checks that it runs inside its sandbox and that every tool is described and declared, takes the icon of the Shortcuts app installed on this Mac and writes `dist/apple-shortcuts-mcp.mcpb`. Open it with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

```bash
swift build
swift test
```

The tests run entirely against an in-memory fake and synthetic errors: nothing is run and nothing in the Shortcuts library is touched.

## Known limits

- **Run against the real Shortcuts Events (macOS 27.3):** every read shape: ids, names, the `contains` search, a page by `whose id is A or id is B`, the colour as a list, the icon as TIFF, a missing folder as a missing value, `exists` for true and false, and -1728 for an absent id. A range of elements answers -1708, so none is sent. The helper accepts the scripting-targets entitlement with the groups run and organize. A folder was made, renamed and read back.
- **Not run against it:** running a shortcut, moving one, deleting one, deleting a folder and saving the icon file; `expected_name` and the receipts that name the shortcut, which are tested only against a fake; and the log written by the signed extension that Claude launches. If a tool fails with a permission error after install, replace the `com.apple.security.scripting-targets` entry in `Resources/entitlements.plist` with `com.apple.security.temporary-exception.apple-events` listing `com.apple.shortcuts.events`, and repack.
- **A shortcut cannot be duplicated.** `duplicate` fails with error -10000 for an existing shortcut, from this server and from AppleScript alike; no copy is made.
- **The action list inside a shortcut cannot be read**, by this server or by anything else short of opening it in the Shortcuts app.
- **Shortcuts cannot be created or installed from here.** A shortcut's name, icon and colour cannot be changed: the dictionary marks them read-only. A shortcut moved into a folder cannot be moved back to the top level, because no value names it.
- **Deleting a folder is refused while it holds shortcuts**, because what Shortcuts does with them was not observed.
- **`shortcuts_run` cannot stop a shortcut once it has started**, and cannot undo anything it did. Whether a shortcut that waits for someone to tap something hangs until the wait is given up was not observed.
- **Only text can be passed as input.** What a shortcut outputs is told by kind: no output, empty text, text, a number, a boolean, a date, a file path, a list or a record, the last ones as JSON. An image or another value with no textual form reports its type and size, not its contents. The result limit (39,000 characters) cuts what the shortcut returned, and the rest cannot be read again, because asking again runs the shortcut again.

## Licence

MIT.
