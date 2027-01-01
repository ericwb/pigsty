# 🐷 Pigsty

A native macOS app for [cpupig](https://github.com/ericwb/cpupig),
[mempig](https://github.com/ericwb/mempig) and [diskpig](https://github.com/ericwb/diskpig):
see which processes are hogging your CPU and memory, and which files are hogging your disk.
Requires macOS 15.

## Install

With [Homebrew](https://brew.sh):

    brew install --cask ericwb/tap/pigsty

Or download the disk image for your Mac from [Releases](https://github.com/ericwb/pigsty/releases),
open it, and drag Pigsty to Applications.

Either way, builds aren't notarized, so clear the download
quarantine once:

    xattr -dr com.apple.quarantine /Applications/Pigsty.app

## Build

    ./scripts/build-app.sh && open build/Pigsty.app
    swift test

To open straight into a scan:

    open -n build/Pigsty.app --args -pen Disk -scanRoot /Applications -scanOnLaunch YES

## CPU (⌘1) and Memory (⌘2)

Two views of the same live list, updated every two seconds. Group helpers under their app, show
only your processes, filter by name, and sort by any column. **Quit** asks apps to quit normally,
so they can offer to save, and sends SIGTERM to anything else. **Force Quit** sends SIGKILL. Both
ask first.

- **CPU**: a process's CPU is a percentage of one core, so two busy cores show as 200%. Pigs mark
  half a core, about one core and about two. The small bars show each core. Sort by CPU Time to
  find pigs that are quiet right now.
- **Memory**: pigs mark 2%, 5% and 10% of RAM. "Used" is Activity Monitor's formula: app + wired +
  compressed.

macOS hides other users' processes from ordinary apps; `sudo cpupig` and `sudo mempig` show them.

## Disk (⌘3)

Scans your home folder, the whole disk or any folder (⌘O), then ranks the biggest files, or
folders up to three levels down. Double-click a file to show it in Finder, or a folder to scan it.
Pigsty never changes or deletes files.

Pigs mark 0.5%, 2% and 5% of the disk. Sizes are the space files really take up, hard links count
once, symlinks aren't followed, and iCloud files aren't downloaded. To include protected folders,
give Pigsty Full Disk Access in System Settings → Privacy & Security.

### Messages

Choose **Messages** beside Files and Folders to list the attachments from every conversation in one
place, biggest first, or total them by conversation. Filter by person, file name, kind and age.
Press Space to preview, or export copies. Double-click, or choose **Open in Messages**, to go to the
message, where you can delete it. The list updates as you delete, but deleted messages keep taking
up space until they leave Recently Deleted.

Pigsty only reads the Messages database and never deletes attachments. It needs Full Disk Access,
and asks for Contacts so it can show names instead of phone numbers. Nothing leaves your Mac.

## Differences from the CLIs

- Apps are grouped by bundle, so Firefox's `plugin-container` processes count as Firefox.
- Disk sizes use decimal units, as Finder does. Memory uses binary units, as Activity Monitor does.
- Scans stay on one volume unless you turn that off under Options.

## CI and releases

CI tests and builds Apple silicon and Intel disk images on every push to `main` and every pull
request. To publish them as a GitHub Release, push a tag:

    git tag -m "Pigsty 0.2.0" v0.2.0 && git push origin v0.2.0

## Layout

- `Sources/PigCore`: process sampling, disk scanning and the pig rules, no UI
- `Sources/Pigsty`: the SwiftUI app

GPL-3.0-only, like mempig and diskpig.
