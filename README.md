# Bamboo Pictures

A photo library for Linux and Windows (the Mac version will be a native app of its own): tiles, albums inside albums, grouping by date and a viewer.
Pictures stay in their own folders and the app writes nothing into them.

Version 0.1 is a first build. The plan is in [DESIGN.md](DESIGN.md).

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
