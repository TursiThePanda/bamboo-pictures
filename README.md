# Bamboo Pictures

A photo library for macOS, Linux and Windows: tiles, albums inside albums, grouping by date and a viewer.
Pictures stay in their own folders. The app changes nothing in them, except that Delete moves a picture to the Trash.

Two programs with one design: the Mac version is native, in Swift (folder `mac/`); the one for Linux and Windows is C++ with Qt 6.

Version 0.1 is the viewer. Version 0.2 adds the overview of albums, covers, own order and smart albums; it is built on the Mac first. The plan is in [DESIGN.md](DESIGN.md).

## Build on the Mac

Needs Xcode; the app runs on Apple silicon with macOS 26 or newer.

    mac/build.sh            makes "Bamboo Pictures.app" in ~/.local/share/ailurus/bamboo-pictures-mac
    mac/build.sh --test     tests the core and makes "Bamboo Pictures Test.app" for the test of the window

The test of the window is invisible and does not take the keyboard. It writes `result.txt` and pictures of the window:

    "Bamboo Pictures Test.app/Contents/MacOS/Bamboo Pictures" --data <new folder> --test <folder for results> <folder with pictures>

`--data <folder>` keeps the library in that folder, also in the normal app.

## Build on Linux

    podman build -t localhost/bamboo-pictures-build:44 packaging
    scripts/build-linux.sh

The program runs on a system with the same Qt 6 version as the container. Tests of the window:

    scripts/test-window.sh <folder with pictures> <folder for results>

## Build on Windows

In the MSYS2 UCRT64 shell; the packages are listed in the first script.

    scripts/build-windows.sh <folder for the build>
    scripts/pack-windows.sh <folder for the build>

## Licence

GPL-3.0-or-later, see [LICENSE](LICENSE).
