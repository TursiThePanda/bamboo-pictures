# <img src="docs/icon.png" alt="" width="56" align="absmiddle"> Bamboo Pictures

A photo library for the Mac. Your pictures stay in their own folders, and the editor does not change the original files. Versions for Linux and Windows will follow.

I design Bamboo Pictures, decide what goes into it and test it. An AI (Claude) writes the code.

If you like it, please give it a star. Stars help other people find the app, and they keep me going. If something is broken or missing, [open an issue](https://github.com/TursiThePanda/bamboo-pictures/issues/new) and tell me. You can also write what you would like to see in a future release.

I also make [Bamboo Files](https://github.com/TursiThePanda/bamboo-files), a file manager for the Mac. Try it if you work with servers and network folders, or if you miss Windows Explorer.

[Ailurus Memory](https://github.com/TursiThePanda/ailurus-memory), another app of mine, helped a lot with the development. It is a memory for AI agents: Claude writes down how each part was built, what we decided and how a problem was solved, and looks it up the next time. That saves tokens, because it does not have to work everything out again. The memory stays on my own server in one encrypted file. It runs on the Mac, Windows and Linux, and in Docker.

![All pictures in groups by month, with albums and folders in the left panel](docs/screenshots/months.webp)

## Why another photo app

Most photo apps want your pictures in their own library, and the work you do there is hard to take elsewhere. Bamboo Pictures only remembers where the pictures are. You add a folder from the computer, a USB disk or a network drive, and the app shows what is in it. If you remove the folder from the app later, the files on the disk stay as they are.

The Mac app is in Swift and takes 10 MB. The version for Linux and Windows is in C++ with Qt and shares the design, texts and rules with it.

You do not need an account, and your pictures stay on your computer. The app goes online for two things. Once a day it asks GitHub whether there is a newer version, which you can turn off in Settings. If you open the map, the place of the picture goes to Apple. The app asks you first, and the map can be turned off.

## What it does

**Looking through pictures**
- Tiles in their own proportions, squares, a list, or one large picture over a film strip
- Pinch, or Ctrl and the wheel, changes the size of the tiles, and you can set the gap between them down to zero
- Groups by hour, day, week, month, year or folder. The title of the group stays at the top while you scroll
- Sorting by date taken, created, modified or added, by name, size, kind or dimensions
- A folder shows its own pictures only, or also those in its subfolders
- New pictures in a folder show up by themselves

![Tiles without any gap between them](docs/screenshots/no-gaps.webp)

**Import** (Mac)
- Copies pictures and videos from a memory card, a disk or a folder. What you already have is marked, also when it has another name now
- Each copy is read back and compared with the original. Nothing on the card is changed
- Sorts the copies into folders by day, by month or under your own name, and can rename the files
- Can save everything to a second folder at the same time, and put the new pictures into an album

![The pictures of a memory card, the new ones are ticked](docs/screenshots/import.webp)

**Videos** (Mac)
- Videos stand among the pictures. Point at one and it plays without sound
- An open video plays with sound, with a position bar and a button for the sound. You can also choose another app for videos

![An open video, its controls are in the same bar](docs/screenshots/video.webp)

**One picture**
- Click the picture to hide everything around it, and click again to bring it back
- Zoom, actual size, fit or fill, a film strip, and a panel with the date, size, camera, lens, exposure, folder and albums
- A map of where the picture was taken, which can be enlarged to show all pictures that have a place (Mac). The map comes from Apple, so the app asks before it loads anything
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
- Light, highlights, shadows, contrast, warmth, tint, saturation and vibrance, with automatic adjustment and your own presets
- White balance by a click on something grey
- A histogram and curves, for everything or for red, green and blue
- Hue, saturation and lightness of eight colours, and black and white
- Sharpness, clarity, haze, noise and vignette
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

**Formats:** JPEG, PNG, HEIC, AVIF, WebP, TIFF, GIF, BMP, JPEG XL, and RAW files DNG, CR2, CR3, NEF, ARW, RAF, ORF and RW2. The Mac version also opens PSD, JPEG 2000, TGA, EXR, HDR, 13 more kinds of RAW files, and videos (MOV, MP4, M4V, 3GP, MTS, M2TS, AVI and MPG, as far as macOS can play them). SVG drawings and ICO and ICNS icons can be turned on in Settings. Of the RAW files I have tried only DNG and CR2 with real pictures so far.

The app is in English, Czech, German, French, Polish, Spanish and Italian, and it follows the light or dark theme and the colour of the system. On the Mac you can also choose a colour of your own.

![The library with purple as the chosen colour](docs/screenshots/colour.webp)

## What comes next

| Version | What it brings |
|---|---|
| Windows and Linux | An installer, a package and editing for both |
| 0.3 Import | Import from a memory card, a disk or a folder is done on the Mac. Still to come: import from an Android phone, and freeing up the phone after the copies are checked |
| 0.4 Immich and backup | Browse and manage an [Immich](https://immich.app) server and upload to it. Backup to folders, disks and network drives |
| 0.5 AI | An MCP server, so an AI assistant can search and tag your pictures, and change something only after you approve it |
| Later | Slideshow, also on a TV; tags and ratings; similar pictures; RAW development; an Android app |

I may still change the order.

## Install

This is an early version. I have tested it on macOS 27.

**Mac:** Apple Silicon with macOS 26 or newer. Download the DMG from the [latest release](https://github.com/TursiThePanda/bamboo-pictures/releases/latest) and drag Bamboo Pictures to Applications. The app is not signed with a paid Apple certificate, so the first launch needs System Settings > Privacy & Security > Open Anyway once.

**Windows and Linux:** there is no release for them yet. The versions in this repository work and can be [built](#build-on-linux), but they cannot edit or import pictures or show videos so far.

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
