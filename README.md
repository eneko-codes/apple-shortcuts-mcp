<p align="center">
  <img src="extension/icon.png" width="128" height="128" alt="apple-shortcuts-mcp icon">
</p>

# apple-shortcuts-mcp

A local MCP server, written in Swift, exposing the macOS **Shortcuts** library to
Claude through **Shortcuts Events**, the faceless helper app macOS ships for exactly
this. It ships as a Claude extension.

No network, no credential, no cloud API — everything happens over Apple events sent
to a process already on the machine, and the gate is macOS **Automation** consent, not
authentication.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | What it does |
|---|---|
| `shortcuts_status` | Checks whether this server may control Shortcuts, by asking macOS without sending an Apple event, so it answers even when access is denied. It reads no shortcuts and runs nothing. |
| `shortcuts_list` | Lists the whole Shortcuts library: nothing is filtered or withheld. It is the only source of names and ids, and the library changes whenever the owner edits it. Reading it takes up to 30 seconds. |
| `shortcuts_get` | Reads what is stored about one shortcut. macOS exposes no way to read the actions inside a shortcut, so what the shortcut does cannot be shown. |
| `shortcuts_run` | Runs one shortcut through Shortcuts Events, in the background and without opening the Shortcuts app. This server cannot know what a shortcut does and cannot undo it: a shortcut is a program the owner wrote, which may send messages, change files or control devices. Any shortcut of the library can be run; this tool's own permission switch in Claude Desktop is the only boundary. The call stops waiting after 50 seconds, which does not stop the shortcut, and a shortcut that waits for someone to tap something never finishes, because it runs with no interface. |

## Install

### Requirements

- macOS 15 or later
- Swift 6.0 or later (Xcode 26 ships it)
- A code signing identity. Ad-hoc works, but every rebuild then asks for permission
  again — see Signing.

### Build and install

Releases on GitHub carry the source only, with no package, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it and writes `dist/apple-shortcuts-mcp.mcpb`. Then open `dist/apple-shortcuts-mcp.mcpb` with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension.

### Signing

The Swift build leaves a signature made by the linker. macOS treats a binary signed that way as signed by nobody and never shows it a permission dialog, so the packaging script always signs the binary again.

Unless told otherwise, it signs ad hoc: a signature with no certificate behind it. That is enough for macOS to run the server and to ask for the permissions it needs. But an ad-hoc signature carries no designated requirement, so macOS ties each permission to the hash of that one binary and asks again after every rebuild.

To keep permissions across rebuilds, sign with a certificate of your own: set `MCPB_SIGN_IDENTITY` to its name or its hash before running the script. Moving from ad hoc to a certificate, or from one certificate to another, costs one fresh round of permission dialogs.

### Set up

#### Grant the permission

Call `shortcuts_status` first; it reports the permission state without sending an
Apple event, so it is safe to call even when access is denied. Then call
`shortcuts_list` — macOS raises *"apple-shortcuts-mcp wants to control Shortcuts
Events"*. If the dialog names **Shortcuts** rather than **Shortcuts Events**, something
is reaching the wrong application. Approve it, and the grant appears under System
Settings → Privacy & Security → Automation.

The binary is **its own privacy subject**: Claude Desktop launches MCP servers through
`Contents/Helpers/disclaimer`, which calls `responsibility_spawnattrs_setdisclaim`, so
the child cannot inherit the host app's permissions. Hence the embedded
`Resources/Info.plist` and its `NSAppleEventsUsageDescription`.

If no dialog ever appears:

```bash
otool -P extension/server/apple-shortcuts-mcp | grep NSAppleEventsUsageDescription
```

## Known limits

- **The action list inside a shortcut cannot be read**, by this server or by anything
  else short of opening it in the Shortcuts app. This is a missing macOS API, not a
  choice made here.
- **Shortcuts cannot be created, installed or edited from here.** Generating and
  signing a `.shortcut` file is possible outside this server, but adding it to the
  library still requires a person to open it and choose "Add Shortcut" by hand.
- **`shortcuts_run` cannot stop a shortcut once it has started**, and cannot undo
  anything it did. A shortcut waiting on user interaction runs with no interface and
  will simply hang until the timeout gives up on the wait.
- **Only text can be passed as input**, and only text is returned. A shortcut that
  produces an image or a file reports that it did, not the contents.
- **`shortcuts_list`'s `query` only matches name and subtitle** — there is nothing
  deeper to search, since a shortcut's internals are not readable in the first place.
- **The internal timeout (50s) and result limit (4,000 characters) are fixed in this
  packaging.** A shortcut that needs longer than about a minute still starts, but its
  result cannot come back here whatever the server waits, because the client abandons
  the request first. The binary accepts `--result-limit` and `--timeout-seconds` flags
  (the latter capped at 50), but the extension's `mcp_config.args` is empty, so they only
  apply if you run the binary yourself with your own arguments.
- **Whether this works with nobody logged in at the screen has not been recorded
  here.** Check it by hand — Shortcuts Events over SSH at the login window — before
  relying on this on an always-on Mac.

## Development

```bash
swift build
swift test
```

The tests run entirely against an in-memory fake and synthetic errors — nothing is run
and nothing in the real Shortcuts library is touched. See `CLAUDE.md`, whose first
section is the hard rule behind that: no agent may run a shortcut that exists on this
Mac without asking the owner first.

Manual verification against the real Shortcuts library is the owner's job, by hand,
with MCP Inspector.

## Licence

MIT.
