# Bamboo Pictures: design

Status 2026-12-28: version 0.1 is built for Linux and Windows, and natively for the Mac (see "State of 0.1"). What is not under "Decided by David" is a proposal.
Facts were checked on 2026-12-28 unless marked "to verify".

## Goal

A free photo app for macOS, Windows and Linux that does one chain well: get pictures off a phone or
card, put them in order, fix them quickly, and store them safely in several places. It is a sibling
of Bamboo Files, not a replacement for its picture viewer.

## Decided by David (2026-12-28)

- Name: Bamboo Pictures.
- The Mac version is native, in Swift, as Bamboo Files. The Qt version is for Windows and Linux.
- Technology there: Qt 6 with C++, built on Linux, Windows in a virtual machine. Not in Rust as a whole;
  the separate decoding process in Rust stays a later option.
- The code is on GitHub since version 0.2.0. A tag v<version> builds and publishes the release for the Mac.
- Licence: GPL-3.0-or-later, the same as Bamboo Files.
- When the app is made public, it goes into the same lists as Bamboo Files (see Publishing).
- Multiplatform from the start: macOS, Windows, Linux. Android may come later as a separate app.
- Albums, import from devices including Android phones, simple editing.
- Upload to Immich, backup to network storage and local folders.
- Cloud services (Google Photos, iCloud, Dropbox and similar) go through the provider's own app,
  which the user installs, as in Bamboo Files. No provider API connections.
- Immich is a two-way client: browsing the server library and basic management of pictures and albums.
- Look: main panel on the left with albums, favourite places, cloud services and a Settings button at
  the bottom. The rest of the window is pictures. No header, no footer on the Mac. Windows and Linux
  have a normal window header with the name and the window buttons.
- Several pictures at once: rotate, and resize by percent.
- Grouping by date (hour, day, week, month, year) or by folder.
- Default view: tiles laid out by each picture's shape, with a thin gap. Other views can be chosen.
- Icon: a mosaic of photos with one large picture (sun and mountains) and a sprout, on an orange rounded tile on all three
  systems (David, 2026-12-29; before that a picture in a bamboo frame, with a tile only on the Mac).
- Colours and font follow the system: the KDE colour scheme, the Windows accent colour, the macOS appearance.
  The bamboo green stays only in the icon; the fixed greens and greys of the mock-up are not used.
  Changed on the Mac by David on 2026-12-30: "Highlight colour" in Settings offers the colours of Bamboo Files, bamboo green among them. The accent
  colour of the system is still the one at first.
- Pointing at a picture shows its file name and path.
- On the Mac the area behind the pictures is frosted glass.

## What already exists

| App | Platforms | Local folders, albums | Phone import | Immich | Editing | Price |
|---|---|---|---|---|---|---|
| digiKam 9.2 | macOS, Windows, Linux | yes | yes (Image Capture, WPD, gPhoto2) | export only | large | free |
| Lap | macOS, Windows, Linux | yes | not mentioned | not mentioned | crop, rotate, basic adjustments | free, GPL-3.0-or-later |
| Semblense | macOS 26+ | Immich library only | not mentioned | full client | crop, rotate, flip | 12.99 EUR once, RAW by subscription |

The free space between them is narrow: the whole chain in one app that is simple to use. digiKam
covers most of the list on paper, so Bamboo Pictures has to win on simplicity, on verified import and
backup, and on a real Immich connection. More editing filters would not set it apart.

## Principles

1. Files stay ordinary files in ordinary folders. No closed library package. Uninstalling the app
   leaves everything readable.
2. An album is a list of references. Adding a picture to an album never moves or copies the file.
3. Picture data of an original is never rewritten by an edit. Edits are saved beside the picture, export
   makes a new file. The only exceptions are the orientation mark and a resize where the user picks
   "Replace the originals".
4. Nothing is deleted from a phone until a copy has been read back and its checksum compared.
5. Backup is one-way and never deletes at the destination. Deleting locally does not reach the backup.
   Immich as a client is separate: what is changed or deleted in the server library changes on the server.
6. Deleting means the system Trash, with Undo.

## Functions

"D" = David's request, "C" = proposed by Claude.

### Library and albums

- D: browse folders, all three systems. Folders are watched, new pictures appear by themselves.
- D: albums inside albums, any names, any depth (David, 2026-12-28): Mountains, inside it Tatras. An album
  also shows the pictures of the albums inside it; the count covers them, each picture once (proposal).
  Own cover and own order. Deleting an album never deletes pictures; the app says which inner albums go too.
- D: smart albums, a saved search (David, 2026-12-28). See "Albums in 0.2".
- D: grouping by date taken: hour, day, week (starts on Monday, ISO number), month, year or none. It
  works in every view. A picture without a date taken uses the file date and says so.
- C: favourites, 0 to 5 stars, tags, pick / reject for quick culling.
- C: ratings and tags written to XMP sidecars, so other apps can read them. Immich 3.4.2 accepts a
  sidecar with the upload (`sidecarData`).
- C: search by name, date, camera, place, tag.
- C: folders excluded from the library and from every upload, set once. Off-limits folders must not
  leak into Immich or a cloud by accident.
- C: RAW + JPEG, bursts and edited versions shown as one stack.
- C, done: exact duplicates. Searched only when asked, for a folder or the whole library: files of one size
  are compared by SHA-256 of the first 64 KB, then of the whole file. The app proposes the one to keep.
  Before a copy goes to the Trash both files are compared byte by byte, and two paths to one file do not
  count as copies. One of each group always stays and gets the star, albums and covers of the others.
- C, later: similar pictures, faces. Faces and smart search come from Immich when
  it is connected; no own recognition models in the first versions.

### Import

- D: Android phone over USB, camera, memory card, USB disk, folder.
- C: only new pictures are offered. History keeps the checksum, so a renamed or moved picture is not
  imported twice.
- D (2026-12-28): click the device, select pictures, Import, then choose where to and whether to convert.
  Where to: folder, NAS, cloud folder, Immich album, one or several at once. At least one is required.
- D: conversion during import, off by default. Then a choice: converted and originals (default), or
  converted only. The phone is never changed.
- C: destination by template (`2026/2026-12 Name/`), renaming by date, album assigned on import.
- C: copy to two places at once (computer and NAS).
- C: "Free up phone" as a separate step after a verified copy. The app shows what goes and where the
  copies are; cloud folders do not count as a verified copy (see Backup).
- C: motion photos and HDR gain maps from the Pixel are copied byte for byte.
- C, later: import over Wi-Fi without a cable.

How it is made on the Mac (0.3, 2026-12-30), from cards, disks and folders. Android phones, conversion during import and "Free up phone"
are not made yet:

- A removable disk with a DCIM folder appears under Devices in the panel. Any other disk or folder is opened from the File menu. The card is not
  added to the library and is never written to.
- What is new is decided by the content: size, then the SHA-256 of the first 64 KB, then of the whole file. The table `imports` keeps the sums of the
  originals, so a picture that was renamed, rotated or deleted later is still known.
- A copy is written to a hidden file, read back past the cache and compared. Only then it gets its name, never over another file. The second copy is made
  from the checked first one and read back too.
- The content of each file is checked in the sandboxed service (`Decoder/FileCheck.swift`), because an equal copy of a damaged file is still damaged. ImageIO
  opens cut and overwritten files as good ones, so it cannot be asked. Of most RAW kinds only that they open is known.
- D (2026-12-30): an import that went well says only "Done". Talk of checked copies would suggest that something could have gone wrong.
- D (2026-12-30): own file names put together from the original name, date, time, photo number and a counter.
- Ejecting tries again for some seconds, because small pictures may still be read from a slow card.

### Videos

On the Mac since 0.3 (David, 2026-12-30).

- D: videos stand among the pictures. Under the pointer one plays without sound on its tile; started in the viewer it plays with sound.
- D: the controls are part of the bottom bar of the viewer, in one row at every width, set apart by a line.
- D: a setting chooses the app that opens videos. Videos are not edited, and nothing is ever written to them.
- D (2026-12-30): "Open in Another App" is a list of the apps that open the file, the default one on top and marked. Before, it opened the default one
  and nobody could tell which that was.
- D: Live Photos stay two items for now.
- The sandboxed service reads the length, the date and one frame. Playing needs AVPlayer, which opens the file in the app.
- The date is QuickTime CreationDate with its zone, else CreateDate as UTC, else the time of the file.

### Kinds of files

- The Mac also reads PSD, JPEG 2000, TGA, EXR, HDR and more RAW kinds through ImageIO (0.3). The new RAW kinds were not tried with real files.
- SVG, ICO and ICNS are shown only with a switch in Settings, off at first. Turning it off hides them; stars and albums come back with them.
- ImageIO does not read SVG, so NSImage draws it, only in the sandboxed service. Outside a sandbox an SVG can bring in other files of the disk; the window
  test checks that it cannot here.
- A PSD is never replaced by an edit, because its layers would be lost.

### Editing

- D: simple edits: crop, straighten, rotate, flip, exposure, highlights, shadows, contrast, white
  balance, saturation, sharpness, automatic correction.
- D: several pictures at once: rotate, resize by percent. Resize saves copies by default; replacing
  puts the originals in the Trash. Over 100 % warns that no detail is added.
- C: rotation of JPEG, HEIC, PNG and TIFF changes only the orientation mark, so nothing is lost, as in
  Bamboo Files. This is the one edit written into the file itself.
- C: before / after, copy and paste edits to more pictures, own presets.
- C: cover faces, plates and other private things with a solid block or strong pixelation; export removes GPS on request.
- D (2026-12-28): convert to another format, one picture or many: JPEG, HEIC, AVIF, WebP, PNG, TIFF, with
  quality for the lossy ones. Copies beside the originals by default; replacing puts the originals in
  the Trash. Date, place and camera details are kept unless switched off. RAW is a source only.
  To verify: writing HEIC on Windows and Linux (encoder and its licence), keeping HDR per format.
- C: export presets (web, e-mail, original), size, format, quality.
- C, later: spot removal, RAW development, local adjustments.
- Not planned: layers, generative editing.
- An edited or converted picture loses its HDR gain map. The editor says so.

- D (2026-12-30): vibrance, white balance by a click on grey, histogram, curves (all, red, green, blue), hue, saturation and
  lightness of eight colours, black and white with those eight as its mixer, clarity, haze, noise, vignette.

How it is made on the Mac (0.2, 2026-12-29):

- Edits are in `<picture>.bamboo` beside the picture, JSON with a version. darktable does the same with `<name>.<ext>.xmp`.
  A file from a newer version is never written over. The index keeps the time of that file, so edits made on another
  computer appear with the next scan.
- The settings that came later need version 2 of that file. An edit that uses none of them is still written as version 1, so an
  older app refuses only what it would show wrongly.
- Order of light and colour: noise, exposure with white balance and saturation, haze, clarity, curves, single colours (a cube
  worked out in OKLCh), sharpness, vignette. The formulas are in `mac/Core/Edits.swift` and `mac/Core/LookMore.swift`, for the
  Qt version to do the same. Sizes follow the uncut picture, so a small copy looks like the large one.
- Order: covers, mirror, turns, straighten, crop, light and colour. All sizes are parts of the picture, 0 to 1.
- The sandboxed service decodes and writes files; the app computes with Core Image in between. 16 bits per channel are
  kept for PNG, TIFF, HEIC and AVIF when the source has more than 8.
- ImageIO writes JPEG, HEIC, AVIF, PNG and TIFF, but no WebP, so WebP is only a source on the Mac.
- The mark of rotation works for JPEG, HEIC, PNG and TIFF. ImageIO cannot do it for AVIF; there the turn is an edit.
- Replacing puts the original in the Trash first, then the new file takes its place in the library with its star and albums.
- Pictures with a side over 16384 pixels are refused.

### Backup and sharing

A destination is one of three kinds. Each picture shows its state for each destination.

| Kind | Examples | What the app can honestly say |
|---|---|---|
| Verified | local folder, external disk, SMB / NFS share | "Stored and verified": the copy was read back |
| Confirmed by server | Immich | "Stored on the server": the server answered with its asset id, checksum matches |
| Handed over | folder of Dropbox, OneDrive, Google Drive, iCloud Drive | "Handed to Dropbox": the app cannot see whether the upload finished |

- Rules: this album or folder goes to these destinations, now or automatically.
- A queue that survives a restart, pause, retry, and a list of what failed and why.
- Later: SFTP, S3.

### Immich (checked against the API definition of 3.4.2, the version David runs)

Two roles that must not be mixed: a destination for backup, and a library to browse and manage.

Client (D):

- Browse the timeline (`/timeline/buckets`, `/timeline/bucket`), albums, people, smart search
  (`/search/smart`), with thumbnails kept on disk. `POST /sync/stream` keeps the local index current.
- Create, rename and delete albums, add and remove pictures.
- Star, rating, description, date, place, archive (`PUT /assets`, `PUT /assets/{id}`).
- Delete to the trash of Immich and restore from it. Permanent deletion is left to the Immich web.
- Download the original, upload by dropping pictures on the library or an album.
- Without a connection the library can be viewed from the cache but not changed, in the first version.

Upload:

- `POST /assets/bulk-upload-check` first, by SHA-1, then `POST /assets`. Duplicates are not sent again.
- An album on the computer can be paired with an album on the server. Immich 3.4.2 has no nested albums
  (its album has no parent field, only tags have `parentId`). Each inner album becomes its own server
  album named with the path, "Mountains / Tatras" (David, 2026-12-28). The tree itself stays in Bamboo
  Pictures. Proposal: the pair is kept by the album id, so renaming or moving an album here renames it on
  the server, and a new server album whose name has " / " is not turned into a tree without asking.
- Server-side edits exist (`PUT /assets/{id}/edits`) but only crop, rotate and mirror, and they are
  marked Beta. An edit with colour or light therefore goes up as a second picture and is joined with
  its original as a stack.

API key permissions: `asset.read`, `asset.view`, `asset.upload`, `asset.download`, `asset.update`,
`asset.delete`, `album.read`, `album.create`, `album.update`, `album.delete`, `albumAsset.create`,
`albumAsset.delete`, `stack.create`, `person.read`, `sync.stream`. For backup only, a key without the
update and delete permissions is enough, and the app says which key it has.

### AI through an MCP server

D (2026-12-28): an MCP server, so an AI can classify and tag pictures, act on request, and sort by content
on its own. Everything below is a proposal. Later stage: the library has to work first.

How others do it: immich-photo-manager (MIT) and ImmichMCP (MIT) are MCP servers over an Immich library.
The first sends thumbnails to the model (250 px, previews up to 1440 px, never originals), can tag, and
deletes to the trash. The second needs `confirm: true` for destructive calls and runs bulk calls as a dry
run by default. Both work on the server library only. Files on the computer are the part Bamboo Pictures adds.

- Bamboo Pictures has no model of its own. It offers tools; the AI is whatever the user connects, in the
  cloud or local. It needs a model that can see pictures.
- Read tools: search, list albums and tags, details of a picture, a small preview.
- Write tools: tags, description, rating, star, create an album (also inside another), add to and remove from
  an album, rotate, resize, convert, Trash.
- Off by default. The user picks the albums and folders the AI may see. Excluded folders are never visible,
  not even their names.
- Privacy: with a cloud AI the previews leave the computer. The app says so when the server is turned on.
  Previews carry no GPS or camera data; place is a separate permission.
- Tags and descriptions made by an AI are marked as such and can be removed at once. They are saved like
  other tags, in the library and XMP sidecars.
- Changes to many pictures: the tool returns a plan, Bamboo Pictures shows it and the user approves it in the
  app. A `confirm` parameter alone is not enough, because the AI can fill it in itself. Every run is one
  step in Undo and is written to a log.
- No permanent deletion, no deletion from the phone, no change of backup rules or of Settings through MCP.
- Sorting on its own: a rule such as "new imports: tag and suggest an album". MCP only answers calls, so
  something has to start the AI, for example a scheduled task in the AI app. Results wait as suggestions
  until the user trusts the rule and lets it act directly.
- Text inside a picture or its metadata can carry instructions for the AI. The limits above therefore hold
  in the app and do not rely on the model.
- Connection: a small local helper over stdio that talks to the running app. No open network port.
- To verify: how fast and how good local models are on a library of thousands of pictures, cost with a cloud model.

### Cloud services through their own app

| Service | macOS | Windows | Linux |
|---|---|---|---|
| Dropbox | own app, folder | own app, folder | own app, folder; officially only some distributions |
| OneDrive | own app, folder | own app, folder | no official app; community client abraunegg/onedrive |
| Google Drive | own app, folder | own app, folder | no official app (undated source, to verify) |
| iCloud Drive | system folder | iCloud for Windows | no official app (to verify) |
| iCloud Photos | add to the Photos library through PhotoKit (to verify with our signing) | folder "iCloud Photos" of iCloud for Windows | no |
| Google Photos | see below | see below | see below |

Google Photos does not fit the rule. Google ended the Google Photos backup in Drive for desktop on
2026-08-10. What is left is "Back up folders" on photos.google.com: it watches a chosen folder, but
only while the page is open, and sources mention only Chrome. Bamboo Pictures can prepare such a folder
and explain the setup. Reading an existing Google Photos library is closed to other apps since
2025-03-31; upload through the Library API still works but needs a sign-in to Google, so it is
outside David's rule. iCloud Photos on Windows does not carry edits back: an edited picture goes in as
a new file.

## Technology

Two programs with one design: Swift with AppKit and SwiftUI on the Mac, Qt 6 with a C++ core on Windows and Linux.
The text below about Qt is about the second one; where it names macOS, it was written before that decision.

The Mac version can take the viewer, the decoder, the server clients and the phone helper from Bamboo Files.
The price is that every function is written twice. To keep the two alike, they share this document, the format of
albums.json, the layout and grouping rules with their test cases, and the numbers of the design.

David accepts that price and means to bring Bamboo Files to Windows and Linux later in a similar way. The colours from
the system, the build and the packing here should therefore stay usable for it.

Qt 6 with Qt Quick for the window, a C++ core, SQLite for the index.

- One user interface for three systems, drawn on the GPU (Metal, Direct3D, OpenGL or Vulkan). The same
  shaders that draw a slider's preview also make the export, so the result is the same everywhere.
- Prior art: digiKam is a photo manager on Qt.
- Licence: Qt under LGPL v3 fits an app under GPL-3.0-or-later.
- Requirements of Qt 6.12: macOS 14.4+, Windows 10 1809+ (last Qt with Windows 10), Linux glibc 2.34+.

Price of this choice: Bamboo Files is Swift with AppKit and SwiftUI. Its viewer, decoder and
SFTP / FTP / S3 clients cannot be used. The design, texts, viewer behaviour, icons and test pictures can,
and so can the phone helper built on libmtp. On a Mac the app will not look fully native.

### Parts

- Decoding in a separate process with as few rights as each system allows. Pictures are untrusted
  input, and libheif alone had 89 security advisories in 2026 (as of October).
- macOS: the system's ImageIO for HEIC and RAW. Windows and Linux: libvips, libheif, LibRaw.
- Metadata and XMP: Exiv2 (GPL-2.0-or-later).
- Phone: macOS and Linux libmtp, Windows the system's Windows Portable Devices. libmtp on Windows needs
  a replaced driver, so it is not usable there.
- Index: SQLite, with paths relative to a library root so a disk can move. It can always be rebuilt
  from the files and sidecars, except albums, which are therefore also saved as a readable JSON file.
- Edits: a sidecar in an own format with a version number, never in the original.
- Passwords and keys: Keychain, Windows Credential Manager, Secret Service.

## Look

Icon (David, 2026-12-29): a mosaic of photos cut like bamboo stalks, with one large picture (sun and mountains) and a
sprout, a pair with the icon of Bamboo Files: the same outline, gaps and sprout. The large picture and the shades keep
the two apart in the clear and tinted styles of macOS too, where colours are lost. Mac: #FFFFFF, #FFE6D3 and #FFC9A3
on orange #E8641B; dark mode #FFD29A, #F58A2E and #D9540F on black #161616; sprout #A8E063, layered in
mac/AppIcon.icon. Windows and Linux: the same colours on a flat orange tile, in the .ico up to 24 px without the sun
and with wider gaps. Rejected there: the drawing in orange without a tile (looks like a pumpkin) and in green (too
dark on a dark taskbar, too close to Bamboo Files). The first icon, a picture in a bamboo frame, is in icon-drafts/.

Mock-up, fourteen screens: https://claude.ai/artifact/Lqzo5gKDbBxGucgkwjdap7 (private to David).

- Left panel, top to bottom: search, view switch with the order button, All Pictures and Starred, Albums,
  Favourites, Storage (network and clouds), Immich, Devices, Settings. Sections fold, Settings stays in
  sight. The same on all systems; on the Mac the window buttons are at its top.
- The right edge of the left panel can be dragged, 180 to 480 px, usual 232; a double click brings that back. The pictures
  always keep 480 px (David, 2026-12-29).
- Linux: Qt says that the wheel of a mouse comes from a touchpad (6.11, Wayland), so the app looks at the phases and not at the
  device (`RealWheel` in `src/main.cpp`). QtTest hides this, `tests/wheel.py` turns the wheel through KWin.
- With groups on, the title of the group that is seen stays at the top of the view until the next one pushes it away (David,
  2026-12-29). The same in the film strip. A click on it does not reach the picture under it, and the arrow keys never leave a
  picture there. On the Mac it is frosted glass, elsewhere the colour of the background.
- "Rename…" in the menu of a folder renames the folder on the disk (David, 2026-12-29). Never over something that has the name, also
  not over an empty folder. The move is written down in the index before the disk is touched, so an app that ends in the middle
  puts it right at the next start; when the index cannot be written, the folder gets its old name back. In the panel only Enter
  renames, leaving the field does not.
- A file moved or renamed by another program is known by size and time. Two files that were ever there at the same time are two
  pictures: raw files of one series can agree in both. Several candidates are told apart by the name, else nothing is guessed. A
  folder that moved as a whole takes its star and its place along.
- What the system reports is read folder by folder. All folders are read at the start, by the clock and on request.
- Windows watches each folder of the library with one handle for all that is inside (`src/TreeWatch.cpp`). QFileSystemWatcher opens every
  folder, and Windows then refuses to rename the ones above, also in Explorer. The handle is closed when the disk is to be ejected.
- Not followed: a folder of the library itself that is renamed outside the app. It looks like a disk that is not connected.
- "Scan Folder" in the menu of a folder reads only that folder and what is inside it, at once, and says how many new pictures
  it found (David, 2026-12-29). Looking through all folders by hand stays in Settings.
- A crossed out eye beside the plus of Albums and Folders hides that part of the panel. It moves to the very bottom under Hidden,
  where a click brings it back (David, 2026-12-29). What needs it, a new album or an added folder, also brings it back.
  One album or folder can be hidden from its menu too; its pictures stay in All Pictures and it stays in the overview of albums.
- Linux and Windows: Help is an icon right of Settings, as high as that row (David, 2026-12-29). The Mac has the Help menu.
- Filters: the unit stands small in brackets after the name, "File size (MB)", and all fields end at the right edge (David,
  2026-12-29).
- Every item of the context menus has an icon, one colour and one size. The menu for sorting and grouping has none, only the
  check marks (David, 2026-12-29).
- Groups by folder (David, 2026-12-29) go from A to Z by the name of the folder, whatever the sorting inside them. Two folders
  with the same name also show the folder they are in: "Trip / Raw".
- Views: Tiles (default), Squares, List, Film strip (David, 2026-12-28). The panel can be hidden.
- Film strip: one large picture, below it a strip of thumbnails. Left and Right move the choice, a click
  on the large picture opens it. With grouping on, the strip carries the date headings.
- Gaps: a slider in Settings > Appearance, 0 to 24 px (David, 2026-12-28). 0 is edge to edge. The margin
  and the round corners follow the gap. Default 6 px with a 20 px margin (proposal). The change shows in
  the library at once. At 0 the frosted glass stays only in the left panel and in unfilled rows.
- With pictures selected, a bar floats at the bottom: rotate, Resize, Convert, Add to Album,
  Trash. Export stays in the editor, where it writes the edited picture. The bar
  goes away with the selection.
- Selecting: the circle on a tile, or Cmd/Ctrl+click. Once something is selected a plain click selects too.
  Shift+click selects everything from the last touched picture to this one (David, 2026-12-28); with
  nothing selected it sets the start. Cmd+A / Ctrl+A selects all (David, 2026-12-28), in the search field
  it selects the text. Esc clears. The same on the import screen, where imported pictures are skipped.
- Opening a picture hides the left panel and shows only the picture. Sliders appear after Edit (David,
  2026-12-28). Back, name and path float at the top left; previous, next, star, rotate, details,
  Resize, Convert and Edit float at the bottom. Resize and Convert are the same as for a selection in the
  library (David, 2026-12-28). Done in the editor returns to the picture.
- Animation (David, 2026-12-28): the clicked picture grows from its place to the whole area while the
  left panel slides out at the edge; going back plays it in reverse and ends on the tile of the picture
  shown last. Edit slides the edit panel in from the right and the picture shrinks beside it; Done
  reverses it. 0.35 s (David, 2026-12-29: 0.28 was a little too fast), never blocks the next click, plays from the thumbnail until the
  full picture is decoded, and is off when the system asks for reduced motion.
- A click on the open picture hides the floating controls, the next click brings them back (David,
  2026-12-28). They stay hidden while going to other pictures with the arrow keys. In the editor a
  click hides nothing.
- Details slide in from the right as a side panel, 290 wide, and the picture moves beside it (David, 2026-12-28).
- Details also show lens, exposure in one line, exposure correction and flash when there was one, an unusual colour profile, what
  was edited, and the albums, which open with a click (David, 2026-12-30). They are read when the panel opens.
- D (2026-12-30): a map of where a picture was taken, from Apple on the Mac and from OpenStreetMap on Windows and Linux. The
  details show the coordinates. A click on them or on the button first asks, because the place then goes to Apple or to
  OpenStreetMap. Nothing is loaded before the user agrees, and a switch in Settings turns the map off again. The Qt version
  shows the attribution of OpenStreetMap and keeps to its tile usage policy.
- D (2026-12-30): Settings > Storage shows how much the small pictures and the library take, says that they are only on this
  Mac, deletes the small pictures, and removes the app with all it keeps. macOS tells an app nothing when it is dragged to the
  Trash, so only this button can leave nothing behind. The library goes to the Trash instead of being deleted, because stars and
  albums cannot be made again. The files with edits belong to the pictures and stay. One empty folder of the sandboxed decoder in
  `~/Library/Containers` stays too, macOS protects it.
- D (2026-12-30): the user chooses the most the thumbnail cache may take: 500 MB, 1, 2 (default), 5, 10 or 20 GB. Measured: 102 kB
  for one of 640 px, so 1 GB holds about 10 000. Below 500 MB the pictures would be read again too often. Settings
  recommends the smallest size that takes the whole library, and the choice stays with the user. The limit is also kept
  while the app runs. The least recently used go first; one that nobody has seen yet counts as old as its picture.
- D (2026-12-30): the texts use the names people know from other photo apps: Thumbnail cache, Noise Reduction, Colour Mixer,
  Redact, Pixelate, Aspect Ratio, Custom Order, Location. Rejected: plain words made up here (Small pictures, Less Noise, Single
  Colours, Cover a Part, Shape), because nobody could tell what they were. This holds for every language, not only English.
- D (2026-12-30): with grouping by folder, the folders above stand behind the number of pictures, from the added folder down. A
  folder named by a date does not say where it is from. What does not fit is cut from the left, so that the nearest one stays.
- D (2026-12-30): small pictures are made ahead in the background, 640 px, the newest first and videos last, four at a
  time. Files on a server are read whole: mapped, they came in small pieces and each one waited for the server (7 pictures per
  second against 17, measured over SMB). The
  work waits while anything on the screen is being read and in Low Power Mode, and stops at 80 % of the room the small pictures
  may take. After they were deleted in Settings it starts again only with the next start of the app.
- A picture that is turned keeps its place until the new one is ready, then both change in one step.
- D (2026-12-30): the map can be enlarged over the whole window. It then shows all pictures of the library with a place as small
  pictures, near ones as one with their count. The places are read from the files when this map is first opened, never
  before, and kept in the table `places`. The small pictures stay in the app.
- The pictures of the viewer lie beside each other on a reel (David, 2026-12-29: "more fluid, like going through pictures on
  a phone"). Two fingers on a touchpad pull it directly; on release it goes on or comes back, by speed or by half the way.
  Keys, buttons and the wheel move it by one in 0.35 s. Steps less than 0.15 s apart change without moving. Neighbours are
  decoded beforehand and the former picture stays until the new one is ready, so nothing flickers. Settings can turn it off.
- Scrolling an open picture goes to the next or previous one; Settings can change it to zoom, on all three
  systems (David, 2026-12-28). One picture for a notch of the wheel or for one movement of the fingers.
- Zoom: always a pinch, or Ctrl and the wheel (David, 2026-12-28), on the Mac Cmd too, because macOS can take
  Ctrl for its own zoom. Towards the pointer, 1x to 8x (proposal). A zoomed picture is moved by dragging or by
  two fingers on a trackpad. Double click does not zoom, it would flash the controls.
- Size of an open picture (David, 2026-12-28): Fit = the whole picture, made smaller when needed and never enlarged
  (default); Fill = as large as the window; Actual = one point of it on one point of the screen, larger pictures start
  in the middle and are dragged. In Settings; 1 and the right-click menu change between Fit and Actual.
- Film strip under the open picture (David, 2026-12-28): a button in the bottom bar or F, remembered. A click
  on a small picture opens it. It is separate from the film strip view of the library.
- Right click on the open picture: the menu of its tile without Open, plus details and film strip (David, 2026-12-28).
- Albums in the panel are a tree: an arrow folds an album, plus beside it makes an album inside, plus at the
  heading makes a top one. Enter saves the name, Esc cancels. The list scrolls, Settings stays in sight.
- Date groups always go one under another, also short ones (David, 2026-12-28).
- Tiles: rows of equal height, each picture as wide as its shape needs.
- Tile size: pinch over the tiles or squares changes it (David, 2026-12-28), also on the import screen. With
  a mouse Ctrl or Cmd and the wheel, the plain wheel scrolls (proposal). The picture under the pointer
  stays in place. The size is remembered (proposal). Needs thumbnails in more than one size.
- A folder shows its own pictures and those in its subfolders; "Include subfolders" in the panel turns the second
  part off (David, 2026-12-28). On by default. The numbers beside the folders follow it.
- New pictures are looked for automatically (David, 2026-12-28): folders are watched and also read every five minutes,
  because network folders do not report changes made elsewhere. "Look for New Pictures" is shown only when this is off.
- Linux and Windows: a notch of the wheel moves a third of the window and more when it turns fast, 6 to 40 times
  that by the length of the list. The speed outlasts the pause in which the finger goes back (David, 2026-12-29: a fifth and
  six times was still far too slow, because each stroke began slowly again).
- One button next to the view switch holds the order: sort by date taken, created or modified, added to the library,
  name, size, kind or dimensions; ascending or descending; Group by; Include subfolders (David, 2026-12-28). Choosing a
  key turns it the usual way: names and kinds up, the rest down. Groups go by date also when the sorting does not;
  the chosen order then holds inside each group. Rights, owner and group of Bamboo Files are left out: no use for photos.
- Filters are a button in the search field: date taken, file size, resolution, kind, camera, shape, starred only.
  While any is on, a line under the field says so and turns them off. They are not kept after the app closes, so
  pictures do not seem lost the next day.
- Settings stay a window of their own. On the Mac it is as tall as the tab, on Windows and Linux both tabs have one
  height (David, 2026-12-28).
- List: the same gestures change the height of the rows and their pictures (David, 2026-12-28). It has a size of
  its own, 70 to 500 %, so the tiles keep theirs.
- A mark on a tile only when something needs attention (backup failed).
- Frosted glass uses the materials of macOS: `hudWindow` behind the pictures, `menu` behind the text of the panels. The
  materials meant for this place (`underWindowBackground`, `sidebar`) are nearly solid. A thin dark or light veil lies on
  the glass, because without it the text of a dark window could not be read above a white one. The glass also stays when
  another window is in front. Settings > View has a slider for its transparency (David, 2026-12-28): 60 % is the usual
  value, 0 is a solid window. The veil has one colour at every value (2026-12-30): before, it also grew darker as it thinned,
  so a dark window went from grey 54 to 24 and back to 29 above black. The glass itself takes the colour of what is behind the
  window, that is how macOS draws it. It is off when Reduce Transparency is on in macOS.
- On the full screen of the Mac the window is solid, dark or light as the interface, and an open picture lies on black with
  dark controls (David, 2026-12-28). Nothing is behind the window there, so glass showed only its own blue grey tint.
- When the viewer closes, the other pictures are there the whole time (David, 2026-12-28); only the open one moves.
- Linux has a solid background so far. To be tried (David asked, 2026-12-28): the blur of the compositor on Linux (`ext-background-effect-v1`: Plasma 6.7, GNOME 51). Where the
  system does not offer it, the background stays solid.
- Linux: normal window header (David, 2026-12-28).
- Windows (David, 2026-12-29: "it should feel native"): a title bar of 40 px, the height measured in Explorer (48 px was too much for him), not the 32 px of the plain
  frame. The app draws it, the system still moves, snaps and resizes the window. Mica lies behind the bar and the left panel, the
  pictures are on a plain sheet with a rounded corner. Mica needs Windows 11 22H2; without it, over remote desktop and with
  transparency turned off, the system or the app shows a solid colour.
- One switch in Settings > View turns all animations off (David, 2026-12-29).
- The window buttons on the Mac are placed by macOS, never by hand (David, 2026-12-29: "as the Apple guidelines say"). An empty
  toolbar of the unified style makes it put them 19 points from both edges, as in windows of Apple with a sidebar. The bar of the
  viewer is in one line with them: only a small round button to go back stands beside them, and the name with its folder is
  one line in the middle of the top (David, 2026-12-29; two lines beside the buttons were pressed to the edge). Windows and
  Linux keep the name and path at the left, where nothing is in the way. On the full screen the toolbar goes away, or it would be a bar above the pictures.
- On the Mac, with no header, the window is moved by the empty part of the panel, and by the gap at the top edge.
- Editor: neutral grey around the picture instead of glass, so colours are judged right.
- Bamboo green only for selection and the main action.

## Stages

Every stage ends with a build David tries on all three systems.

0. Trial, thrown away afterwards: a grid of 50 000 thumbnails, one exposure slider on the GPU, HEIC and
   a listing of the Pixel over USB, on macOS, Windows and Linux. If the grid stutters or the phone does
   not work, the technology choice is reopened here.
1. 0.1 Look and sort: folders, viewer, albums, grouping by date, favourites, search.
2. 0.2 Albums: overview with covers, own order, stars for albums and folders, smart albums, the start screen.
3. 0.3 Import: phone, card, folder, duplicates, verified copy. Card and folder are made on the Mac (2026-12-30), with videos and more kinds of files.
4. 0.4 Immich and backup: Immich library with basic management, upload, folders, NAS, cloud folders.
5. Edit: non-destructive edits, several pictures at once, export. Moved into 0.2 on the Mac (David, 2026-12-29); Windows and Linux follow.
6. 0.5 AI: MCP server, reading and tagging first, then albums and actions with approval.
7. Later: tags and ratings, slideshow (agreed); similar pictures, RAW development (proposals).

Import and Immich come next because that is where existing apps leave a gap.

### Albums in 0.2

Agreed with David on 2026-12-28 and 2026-12-29. Built on the Mac first, then on Linux and Windows with the same rules and the same tests.

- The heading Albums in the panel opens the overview; only its arrow folds the list. The overview has the top albums.
  A search there looks at the names of all albums.
- An album shows the albums inside it as tiles and below them all its pictures. The film strip has no tiles of albums.
- Cover: chosen from the menu of a picture. Otherwise the first picture in own order, or the newest one.
  A picture that cannot be read is passed over.
- Own order is kept for each album, also for smart ones. Dragging a picture turns it on, another sorting turns it off
  and the order is kept for later. It has no date groups. Pictures of inner albums take part; those that
  come later go to the end.
- A star on an album or a folder shows it in Starred. It gives no star to its pictures and the count stays the count of
  pictures. Nothing is written into the folder. A folder taken out of the library is not shown.
- A smart album is a saved search: the filters, the words and the place it was made in. It fills itself, so nothing is
  added or taken out by hand. "Change Search" puts the rule back into the search field. It cannot search in itself.
- After the start: All Pictures, the last place, Albums, Starred, or a chosen album or folder. When that place is gone, All
  Pictures and one line saying why; the choice stays. A picture opened from the system goes first.
- `library.sqlite` has new columns in `albums` (cover, starred, own_order, rule as JSON) and the tables `album_order` and
  `starred_folders`. Version 0.1 opens such a library and ignores them. `albums.json` has the same facts as text.

### Languages and help in 0.2

Asked for by David on 2026-12-29: the languages of Bamboo Files, on all three systems.

- One table for each language, read by Swift and by C++. Key = English text. Forms for numbers: one, few and many in Czech and
  Polish, two in the others. Months have a second form for use inside of a date ("15. července", "Červenec 2024").
- Settings > View > Language. Linux and Windows change at once. On the Mac the system reads the language when an app starts, so
  Settings offer a restart.
- Search finds dates by English month names, by those of the chosen language and by numbers.
- The help is a window with a list of pages and a search. The Mac shows ⌘ where the pages say Ctrl. Links to a public
  repository wait until there is one.
- Rejected: a catalogue for each system (.strings and .ts), because the same text would be translated twice and drift apart.
- The translations were written by an AI and have not been read by native speakers.

### Reading pictures on Linux and Windows (2026-12-29)

- The program starts itself once more with `--decode` (`src/Decoder.cpp`). That process gets files that are already open and gives
  back size, date, camera or pixels. It starts with the first request and ends after 30 seconds without work, with all its memory.
- When it crashes or needs more than 60 seconds for a file, it is started again and every file that was being read is tried once more
  alone, so only the bad one fails. There is no way back to reading in the program itself: without the process no picture opens.
- Linux: Landlock leaves it only the libraries of the system, seccomp takes away the network, other programs and signals. A kernel
  without Landlock leaves only the second part.
- Windows: low integrity and a job object. It cannot write to the files of the user or start programs, but it can still read files and
  use the network. A restricted token, as in Chromium, would close that; it needs a second token for the start of the process.
- The kept previews are read in the program. They are its own JPEG and PNG files.
- The size of a HEIC picture comes from its header through libheif; the plug-in of Qt decodes the whole picture for it. The format comes
  from the first bytes: Qt asks its plug-ins under one lock, and only one thread at a time would read from a slow disk.
- Colours become sRGB. Qt Quick has no supported way to wide colours on Windows, and on Wayland the colour space belongs to the whole
  window, so every colour of the interface would have to be converted too.

### State of 0.1

In: folders, tiles, squares, list, film strip, grouping, gap and tile size, albums inside albums, stars, search,
selecting, viewer with animation and zoom, light and dark look. Nothing in picture folders is changed, except by Delete.
Measured on Linux, 2026-12-29, with `scripts/measure.sh`: 50 000 different JPEG pictures on a local disk are read in 4 s, search
takes about 50 ms, 99 % of frames come within 26 ms while scrolling, and the program holds about 150 MB plus 30 MB for the
process that reads pictures. A library of 14 500 pictures on a network share (JPEG, HEIC, CR2, DNG) is read in 3.5 minutes
while the window stays smooth. Not measured on Windows and the Mac. A trackpad pinch on a real screen was not tried.
Read from real files on Linux and Windows: JPEG, PNG, GIF, BMP, TIFF, WebP, HEIC, AVIF, JPEG XL. Eleven DNG
samples were read on all three systems; other RAW files were not tried. A decoder that is missing leaves its files out without a word, so `tests/formats.qml` asks for each kind.
Windows was tried in the VM only, with software drawing in a session without a screen.
Windows package: 105 MB unpacked, 40 MB as .zip. `scripts/deps-windows.sh` builds libheif and libavif without encoders, exiv2 without
network, and the data of ICU with sorting only; with the libraries of MSYS2 it was 192 MB. Conversion to HEIC or AVIF would
need an encoder again.
Put off for all: XMP sidecar files with ratings and tags.

The Mac version (folder `mac/`, started 2026-12-28 after David said "start with the Mac") has the same functions. About 3 MB.

- `Core/` has the same rules as `src/`: places of tiles, grouping, index, library. The tables of the index and
  `albums.json` are the same. A change of a rule belongs in both. On 2026-12-28 the places of tiles from both
  versions were compared: 96 layouts, 47,148 numbers, no difference.
- `Decoder/` is a cut of the service of Bamboo Files: a sandboxed process with no rights reads the picture files, the
  app only gets finished pixels. A damaged file can bring down that process and not the app. It decodes to
  Display P3, so the wide colours of phones stay (Bamboo Files uses sRGB).
- `App/`: tiles and viewer are AppKit with layers, made only for what is seen. The panel and the floating bars are
  SwiftUI with the system's glass.
- Settings is a normal window with icons on top (View, Folders), as in Bamboo Files, on all three systems. A popover was tried and David did not like it.
- Built by one script with `swiftc`, no Xcode project, as Bamboo Files. Signed ad hoc, not notarized.
- 50,000 entries in the index: open 0.2 s, search 13 ms, new places of all tiles 1 ms (without decoding pictures).

## Publishing

Public since 2026-12-29. The first release was 0.2.0, for the Mac only (David, 2026-12-29: basic editing has to be in it, Windows and
Linux wait). The page red-panda.cz/bamboo-pictures/ uses the template of Bamboo Files (English and Czech). Lists where
Bamboo Files is or was sent:

- Homebrew: the own tap (needs a Mac build).
- awesome-mac.
- AlternativeTo.
- open-source-mac-os-apps by serhii-londar.
- awesome-swift-macos-apps.

All of these but AlternativeTo are for the Mac only. Windows and Linux need lists of their own, to be chosen then.

## Rejected options and why

- One Qt program for all three systems: this was the plan until David wanted the Mac native (2026-12-28).
- Three separate native apps: three user interfaces to write and test.
- Tauri 2 (Lap uses it and proves it works): on Linux it depends on the WebKitGTK of the distribution,
  so speed and picture handling vary between machines. Second choice if the Qt trial fails.
- .NET for Windows (David asked 2026-12-28): a second program with its own interface, so every function and every
  bug twice. The Qt version already takes colours and font from Windows.
- Flutter: its renderer runs on all three desktops, but no photo manager precedent was found and
  the native parts (decoding, phone, colour) would be C++ anyway.
- Extending the viewer in Bamboo Files: it would stay on the Mac and make a file manager heavier.
- Provider APIs for clouds: against David's rule, plus sign-in verification and token upkeep.
- Own closed library as in Apple Photos: ties pictures to the app.
- Short date groups side by side in one row: would save room, David prefers them one under another.
- Nested albums on Immich as one top album with all pictures: the division would be lost.
- Adding a card to the library as a folder: it would stay there as missing after the card is taken out.
- Name, size and date as the only test for "already imported": cameras start their numbers again, and files get renamed.
- Importing by itself when a card is put in, and deleting from the card afterwards: nobody asked for the first, the second risks too much.
- A second panel or a second row for the controls of a video: David wants one row (2026-12-30).
- An own video decoder such as FFmpeg: large, and one more part that reads foreign files.
- Drawings and icons shown from the start: folders with programs would put hundreds of icons among the photos.
- Two-way sync of folders and backups: a deletion or a bug spreads to all copies. Only Immich is two-way.

## Open questions

1. (Answered 2026-12-28: the Mac version starts now, beside the other one.)
2. Order of stages: import and backup before editing?
3. Google Photos: a prepared folder with instructions, or leave it out?
4. When a local picture is deleted, should the app offer to delete its copy on Immich too? Proposal: no.

## Opening, Trash, copying

- A picture opened from the system shows in the viewer with the others of its folder. The folder is not added to the
  library; a row in the panel with a plus adds it. A second start hands the picture over to the running app.
- Delete moves to the Trash of the system, with Undo (also Ctrl/Cmd+Z). Star and albums come back with the picture.
- Where a disk has no Trash (a network share on the Mac), the app asks before it deletes for good. There is no way back.
- Copy puts the picture itself and its file on the clipboard. Dragging a picture out gives a copy, never moves the file.
- No full screen on Windows and Linux: a maximised window is enough (David, 2026-12-28).
- A `.dng` file is often a renamed JPEG. The content decides how it is read, not the name.

## Sources

- Immich 3.4.2 API: https://raw.githubusercontent.com/immich-app/immich/v3.4.2/open-api/immich-openapi-specs.json
- MCP specification 2026-07-28: https://modelcontextprotocol.io/specification/2026-07-28/server/tools
- Immich MCP servers: https://github.com/drolosoft/immich-photo-manager, https://github.com/barryw/ImmichMCP
- digiKam: https://www.digikam.org/about/features/
- Lap: https://github.com/julyx10/lap
- Semblense: https://semblense.ricobeck.de
- Qt: https://doc.qt.io/qt-6/supported-platforms.html, https://doc.qt.io/qt-6/licensing.html
- Tauri: https://v2.tauri.app/reference/webview-versions/
- Flutter Impeller: https://docs.flutter.dev/perf/impeller
- libheif: https://github.com/strukturag/libheif
- libmtp on Windows: https://github.com/libmtp/libmtp/blob/master/README.windows.txt
- Windows Portable Devices: https://learn.microsoft.com/en-us/samples/microsoft/windows-classic-samples/portable-devices-com-api
- End of Google Photos backup in Drive: https://www.techrepublic.com/article/news-google-drive-google-photos-desktop-backup-change/
- Google Photos folder backup on the web: https://9to5google.com/2024/10/18/google-photos-folder-backup/
- Google Photos API changes: https://developers.google.com/photos/support/updates
- iCloud Photos on Windows: https://support.apple.com/guide/icloud-windows/icw2c68705cc
- Dropbox on Linux: https://help.dropbox.com/installs/dropbox-desktop-app-for-linux
- OneDrive on Linux: https://github.com/abraunegg/onedrive/
- Google Drive on Linux: https://itsfoss.com/cloud-services-linux/
