# Problems and answers

## A new picture is missing

- A folder on a network is read every five minutes. Give it time.
- Check whether a filter is on. The panel says so under the search field.
- Check **Include subfolders** in the menu with the arrows.
- If automatic looking is off in Settings > Folders, use **Look for New Pictures**.

## A folder is grey

Its disk or network drive is not connected. The app keeps its pictures, stars and albums and shows them again when it is back.

## A picture has a wrong date

When a file has no date from the camera, the app uses the date of the file. Details then say File date.

## Cannot be read

The file is damaged or in a format that the app does not know. The formats are in [Files and the Trash](files.md).

## Where the library is

- Mac: `~/Library/Application Support/Bamboo Pictures`
- Linux: `~/.local/share/bamboo-pictures`
- Windows: `%APPDATA%\bamboo-pictures`

Back up this folder to keep your stars and albums. The file `albums.json` in it has them as readable text. Copies of the last ten days with a change lie beside it as `albums-<date>.json`.
