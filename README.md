# Drive for Proton

Proton Drive in your [Omarchy](https://omarchy.org/) bar. A cloud icon opens a
keyboard-driven panel where you can walk your folders, grab a file, drop one
in, and toss one in the trash, all without opening a browser tab.

> **This is a third-party application not officially supported by Proton.**
> It is not affiliated with Proton AG and uses no Proton logos or artwork.

## Experimental, and here is why

**Treat this as a preview.** It is useful today, but please don't make it the
only way you reach files you care about.

Proton opened the door to third-party Drive clients only recently, and the
door is still on the chain:

- Proton's Drive SDK says, in its own words, that it is not yet ready for
  third-party production use.
- Sync and search are listed as "coming soon".
- The official `proton-drive` CLI this plugin leans on is at 0.9, which is
  pre-1.0 software. Its commands and output can change between releases, and
  when they do, this plugin may break until it catches up.

So this plugin is deliberately small. It does only what the official CLI
already does well, and it is waiting patiently, boombox held overhead, for
Proton to ship the rest. When wider support lands, the plan is to grow into it:
folder sync, search, and a real 1.0.

How far it has been road-tested so far:

| Part | Status |
|---|---|
| Browsing all five sections | Tested against a real account |
| Download, upload, trash | Built; the CLI commands are tested, the panel buttons barely |
| Sign in from the panel | Built, not yet tested end to end |
| Languages other than English | Not translated yet |

Bug reports are very welcome. Be kind, rewind, and include your
`proton-drive version`.

## How it works

The plugin never talks to Proton itself. It runs Proton's own
[`proton-drive` CLI](https://developer.proton.me/drive-cli) and shows you the
result. The encryption, the session and the sign-in are all Proton's code. This
plugin is just the friendly face on top, and it never sees your password.

## What it does

- Browses My files, Shared with me, Shared by me, Computers and Trash.
- Downloads a file or folder to your download folder.
- Uploads files you pick with the desktop file chooser into the open folder.
- Moves items in My files to the trash. It asks twice, and nothing is deleted
  for good.
- Signs you in through Proton's sign-in page in your browser.
- Tells you when a transfer finishes or fails.

## What it does not do (yet)

- **No sync and no mounted folder.** Nothing shows up in your file manager and
  nothing runs in the background. For continuous sync, Proton points you at
  their desktop app.
- No search, rename, move, new folder, or restore from trash.
- No photos, albums, or sharing controls.
- No permanent delete. That one is on purpose.

## Requirements

- Omarchy with the shell plugin system.
- The `proton-drive` CLI, version 0.9.0 or later, on your `PATH`. On Arch:

  ```bash
  yay -S proton-drive-cli-bin
  ```

- A keyring (libsecret) unlocked in your session, which is where the CLI keeps
  its session.

## Install

```bash
omarchy plugin add https://github.com/ninepointlabs/omarchy-proton-drive --enable
```

Then open the panel and choose **Sign in**, or run `proton-drive auth login`
in a terminal first.

## Keys

| Key | Does |
|---|---|
| `↑` `↓` / `k` `j` | Move |
| `Enter` / `Space` | Open a folder, or download a file |
| `→` / `l` | Open a folder |
| `←` / `h` / `Backspace` | Go up |
| `d` | Download the selected item |
| `u` | Upload into this folder |
| `c` | Copy the item's Drive path |
| `r` | Refresh |
| `Delete` / `x` | Move to trash (press twice) |
| `Esc` | Close |

Middle-click the bar icon to refresh.

## Settings

| Setting | Default | |
|---|---|---|
| Download folder | `~/Downloads` | Where downloads land. |
| Notifications | on | Announce finished and failed transfers. |

Nothing is ever overwritten, in either direction: a name clash gets a suffixed
name.

## Being a polite guest

Proton asks scripted clients not to poll, so this one doesn't. It never calls
Proton on a timer: a folder is listed when you open it and remembered for a
minute, and the only other triggers are the refresh key and a transfer
finishing. Each listing takes a second or two, because that is how long the CLI
takes. Patience, young grasshopper.

## IPC

```bash
omarchy-shell ninepointlabs.proton-drive toggle
omarchy-shell ninepointlabs.proton-drive refresh
omarchy-shell ninepointlabs.proton-drive browse my-files   # or shared-with-me, shared-by-me, devices, trash
omarchy-shell ninepointlabs.proton-drive status   # missing | signed-out | transferring | idle
```

## Tests

```bash
tests/run
```

Checks the manifest, the model (`node --test`), the string catalog, and that
the QML parses.

## License

MIT. That covers this plugin's code only; using Proton Drive is subject to
Proton's own terms.
