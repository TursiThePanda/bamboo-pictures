# Problems and answers

## A new picture is missing

- A folder on a network is read every five minutes. Give it time.
- Check whether a filter is on. The panel says so under the search field.
- Check **Include subfolders** in the menu with the arrows.
- If automatic scanning is off in Settings > Folders, use **Scan for New Pictures**.
- SVG, ICO and ICNS files are shown only on the Mac, with **Show vector images and icons** turned on in Settings > Folders.

## A folder is grey

Its disk or network drive is not connected. The app keeps its pictures, stars and albums and shows them again when it is back.

## A picture has a wrong date

When a file has no date from the camera, the app uses the date of the file. Details then say File date.

## Cannot be read

The file is damaged or in a format that the app does not know. The formats are in [Files and the Trash](files.md).

## A video does not play

The Mac cannot play every kind of video. Right-click it, choose **Open in Another App**, and try another player.

## Where the library is

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Back up this folder to keep your stars and albums. The file `albums.json` in it has them as readable text. Copies of the last ten days with a change lie beside it as `albums-<date>.json`.

## Room on the disk and removing the app

On the Mac, Settings > Storage shows how much the thumbnail cache and the library take. They are only on the disk of your Mac. The app prepares thumbnails ahead, after it has read the folders, so that you do not wait for them later. Pictures you look at come first, and in Low Power Mode it waits. **Maximum cache size** sets the most they may take, from 500 MB to 20 GB. It is 2 GB unless you change it, and 1 GB holds about 10,000 thumbnails. **Delete** removes the thumbnails, and the app makes them again when they are needed.

**Remove Bamboo Pictures…** at the same place deletes the thumbnails and the settings and moves the library and the app to the Trash. If you only drag the app to the Trash, its data stay on the disk. Your pictures and the `.bamboo` files with edits stay in both cases. macOS keeps one small empty folder of its own in `~/Library/Containers`, without anything about your pictures.
