#!/bin/sh
# Builds the Flatpak and the file for a release, "Bamboo-Pictures-<version>.flatpak". Needs from Flathub:
#   flatpak install --user flathub org.flatpak.Builder org.kde.Sdk//6.11
#   scripts/build-flatpak.sh [folder]
set -e
src=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$HOME/.local/share/ailurus/bamboo-pictures/flatpak}; id=cz.red_panda.BambooPictures
version=$(sed -n 's/^project(BambooPictures VERSION \([0-9.]*\).*/\1/p' "$src/CMakeLists.txt")
mkdir -p "$out/src"
# A copy on the local disk, with the files of the repository only.
(cd "$src" && git -c safe.directory="$src" ls-files -z) | rsync -a --delete --from0 --files-from=- "$src/" "$out/src/"
cd "$out"
flatpak run --filesystem="$out" org.flatpak.Builder --user --force-clean --disable-rofiles-fuse --repo=repo --state-dir=state build "src/packaging/$id.yml"
flatpak build-bundle --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo repo "Bamboo-Pictures-$version.flatpak" $id
ls -lh "$out/Bamboo-Pictures-$version.flatpak"
