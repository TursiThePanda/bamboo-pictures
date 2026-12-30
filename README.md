# <img src="docs/icon.png" alt="" width="56" align="absmiddle"> Bamboo Pictures

A photo library for the Mac. Your pictures stay in their own folders, and the editor does not change the original files. Versions for Linux and Windows will follow.

I design Bamboo Pictures, decide what goes into it and test it. An AI (Claude) writes the code.

If you like it, please give it a star. Stars help other people find the app, and they keep me going. If something is broken or missing, [open an issue](https://github.com/TursiThePanda/bamboo-pictures/issues/new) and tell me. You can also write what you would like to see in a future release.

I also make [Bamboo Files](https://github.com/TursiThePanda/bamboo-files), a file manager for the Mac. Try it if you work with servers and network folders, or if you miss Windows Explorer.

[Ailurus Memory](https://github.com/TursiThePanda/ailurus-memory), another app of mine, helped a lot with the development. It is a memory for AI agents: Claude writes down how each part was built, what we decided and how a problem was solved, and looks it up the next time. That saves tokens, because it does not have to work everything out again. The memory stays on my own server in one encrypted file. It runs on the Mac, Windows and Linux, and in Docker.

![All pictures in groups by month, with albums and folders in the left panel](docs/screenshots/months.webp)

## Why another photo app

Most photo apps want your pictures in their own library, and the work you do there is hard to take elsewhere. Bamboo Pictures only remembers where the pictures are. You add a folder from the computer, a USB disk or a network drive, and the app shows what is in it. If you remove the folder from the app later, the files on the disk stay as they are.

The Mac app is in Swift and takes 8 MB. The version for Linux and Windows is in C++ with Qt and shares the design, texts and rules with it.

You do not need an account, and nothing about you or your pictures leaves the computer. Once a day the app asks GitHub whether there is a newer version. You can turn that off in Settings.

## What it does

**Looking through pictures**
- Tiles in their own proportions, squares, a list, or one large picture over a film strip
- Pinch, or Ctrl and the wheel, changes the size of the tiles, and you can set the gap between them down to zero
- Groups by hour, day, week, month, year or folder. The title of the group stays at the top while you scroll
- Sorting by date taken, created, modified or added, by name, size, kind or dimensions
- A folder shows its own pictures only, or also those in its subfolders
- New pictures in a folder show up by themselves

![Tiles without any gap between them](docs/screenshots/no-gaps.webp)

**One picture**
- Click the picture to hide everything around it, and click again to bring it back
- Zoom, actual size, fit or fill, a film strip, and a panel with the date, size, camera and folder
- The background stays dark, also in the light theme

![An open picture with its details on the right and the film strip below](docs/screenshots/viewer.webp)

**Albums**
- One picture can be in many albums, and albums can be inside albums
- A smart album is a saved search and fills itself
- You choose the cover and the order
- Stars for pictures, albums and folders

![The overview of all albums with their covers](docs/screenshots/albums.webp)

**Search**
- By words in the name, folder, camera and date: `Tatras 2024` finds the pictures from 2024 that have Tatras in the name or folder
- Filters for the date, file size, resolution, kind, camera, shape and star

![The filters: date taken, file size, resolution, kind, camera and shape](docs/screenshots/filters.webp)

**Duplicates**
- Finds files with exactly the same content, whatever they are called, in one folder or in the whole library
- Shows the copies in rows with the whole path, size and date, and you tick which one stays
- One of each always stays. Before anything goes to the Trash, every file is compared once more
- The one that stays gets the stars and albums of its copies, and Undo brings everything back

![Copies of the same picture in rows, each with a tick for the one that stays](docs/screenshots/duplicates.webp)

**Editing**
- Light, highlights, shadows, contrast, warmth, tint, saturation and sharpness, with automatic adjustment and your own presets
- Crop in any shape, straighten, rotate and flip
- Cover a face, a number plate or a text with black or large pixels
- The app saves the edits in a small readable file beside the picture and does not change the original. They move with the folder, and you can go back at any time
- Copy the light and colour of one picture to many others
- Rotate, resize and convert many pictures at once, to JPEG, HEIC, AVIF, PNG or TIFF. The app makes copies, or replaces the originals and moves them to the Trash
- Export for the web or an e-mail, without the place where the picture was taken

![The editor with sliders for light and colour](docs/screenshots/editor.webp)

**Files**
- Rename a folder in the app, or tell it where a moved folder is now. Stars and albums stay
- A picture renamed or moved in another program is found again with its stars and albums
- Copy, drag to other apps, open in another app, show in the file manager
- Delete moves a picture to the Trash of the system, with Undo. On a disk without a Trash the app asks before it deletes for good
- The app changes your files only when you delete, replace or rotate a picture or rename a folder. Rotating sets a mark in the file and leaves the picture data alone

**Formats:** JPEG, PNG, HEIC, AVIF, WebP, TIFF, GIF, BMP, JPEG XL, and RAW files DNG, CR2, CR3, NEF, ARW, RAF, ORF and RW2. Of the RAW files I have tried only DNG and CR2 with real pictures so far.

The app is in English, Czech, German, French, Polish, Spanish and Italian, and it follows the light or dark theme and the colour of the system.

## What comes next

| Version | What it brings |
|---|---|
| Windows and Linux | An installer, a package and editing for both |
| 0.3 Import | Import from an Android phone, a camera, a memory card or a folder. Only new pictures are offered, the copy is checked, and then the phone can be freed up |
| 0.4 Immich and backup | Browse and manage an [Immich](https://immich.app) server and upload to it. Backup to folders, disks and network drives |
| 0.5 AI | An MCP server, so an AI assistant can search and tag your pictures, and change something only after you approve it |
| Later | Slideshow, also on a TV; a map; tags and ratings; similar pictures; RAW development; an Android app |

I may still change the order.

## Install

This is an early version. I have tested it on macOS 27.

**Mac:** Apple Silicon with macOS 26 or newer. Download the DMG from the [latest release](https://github.com/TursiThePanda/bamboo-pictures/releases/latest) and drag Bamboo Pictures to Applications. The app is not signed with a paid Apple certificate, so the first launch needs System Settings > Privacy & Security > Open Anyway once.

**Windows and Linux:** there is no release for them yet. The versions in this repository work and can be [built](#build-on-linux), but they cannot edit pictures so far.

## Help

The [help pages](docs/help/README.md) explain every part of the app. The same pages are in the app. Also in [Čeština](docs/help/cs/README.md), [Deutsch](docs/help/de/README.md), [Français](docs/help/fr/README.md), [Polski](docs/help/pl/README.md), [Español](docs/help/es/README.md) and [Italiano](docs/help/it/README.md).

Problems and ideas: [issues](https://github.com/TursiThePanda/bamboo-pictures/issues).

## Build on the Mac

Needs Xcode; the app runs on Apple silicon with macOS 26 or newer.

    mac/build.sh            makes "Bamboo Pictures.app" in ~/.local/share/ailurus/bamboo-pictures-mac
    mac/build.sh --dmg      also makes the disk image of a release
    mac/build.sh --test     tests the core and makes "Bamboo Pictures Test.app" for the test of the window

The test of the window is invisible and does not take the keyboard. It writes `result.txt` and pictures of the window:

    "Bamboo Pictures Test.app/Contents/MacOS/Bamboo Pictures" --data <new folder> --test <folder for results> <folder with pictures>

`--data <folder>` keeps the library in that folder, also in the normal app. The test app takes `--language de` and then only
writes pictures of its windows in that language.

## Build on Linux

    podman build -t localhost/bamboo-pictures-build:44 packaging
    scripts/build-linux.sh

The program runs on a system with the same Qt 6 version as the container. Tests of the window:

    scripts/test-window.sh <folder with pictures> <folder for results>

Speed and memory with a large library (the pictures are only read):

    scripts/measure.sh <folder with pictures> <folder for results>

## Build on Windows

In the MSYS2 UCRT64 shell; the packages are listed in the first script.

    scripts/deps-windows.sh <folder for the build>      once, smaller builds of four libraries; the package is much smaller with them
    scripts/build-windows.sh <folder for the build>
    scripts/pack-windows.sh <folder for the build>

## Languages and help

English, Czech, German, French, Polish, Spanish and Italian. All three systems read the same tables, `i18n/<language>.json`,
where the key is the English text, and the same pages, `docs/help`. The tests of the core on Linux and Windows read the sources
and fail when a text or a page is missing in a language.

A new language needs its table, its pages in `docs/help/<language>`, `mac/Languages/<language>.strings`, and a line in
`src/Words.cpp`, `mac/Core/Words.swift` and `mac/build.sh`.

## Screenshots

`BAMBOO_SHOTS=1` with the test app on the Mac takes the pictures of this page from a demo library. The window is in front for about half a minute.

## Licence

Copyright (C) 2026 David Urban. Bamboo Pictures is free software under the GNU General Public License, version 3 or (at your option) any later version, see [LICENSE](LICENSE). You may use it for any purpose, also at work, and share or change it; if you pass on a changed version, its source has to stay open under the same licence.

The Windows package has the licences of the libraries it brings in its folder `licences`. The photos in the screenshots are CC0, from Wikimedia Commons and Unsplash.
