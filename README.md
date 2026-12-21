# Drive for Proton

Proton Drive in the Omarchy bar. A cloud icon opens a keyboard-driven panel
where you can walk your folders, download, upload and trash files.

It does this by driving Proton's own [`proton-drive` CLI](https://developer.proton.me/drive-cli),
so the encryption, the session and the talking-to-Proton are all Proton's code.
This plugin is the friendly face on top.

> **This is a third-party application not officially supported by Proton.**
> It is not affiliated with Proton AG and uses no Proton logos or artwork.

## What it does

- Browses My files, Shared with me, Shared by me, Computers and Trash.
- Downloads a file or folder to your download folder.
- Uploads files you pick with the desktop file chooser into the open folder.
- Moves items in My files to the trash (asks twice; nothing is deleted for good).
- Signs you in through Proton's sign-in page in your browser. The plugin never
  sees your password.
- Tells you when a transfer finishes or fails.

What it does not do: sync folders in the background, show photos and albums,
manage sharing, or permanently delete anything. For continuous sync, Proton
points you at their desktop app.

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

## Being a polite client

Proton asks scripted clients not to poll. Drive for Proton never calls Proton on a timer: a
folder is listed when you open it and remembered for a minute, and the only
other triggers are the refresh key and a transfer finishing. Each listing takes
a second or two, because that is how long the CLI takes.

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
