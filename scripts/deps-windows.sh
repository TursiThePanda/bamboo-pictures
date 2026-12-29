#!/bin/sh
# Smaller builds of the libraries that MSYS2 ships with much more than this program uses. Runs in the MSYS2 UCRT64 shell:
#   scripts/deps-windows.sh <folder for the build>     then scripts/build-windows.sh, which takes them from <folder>/deps
#   libheif, libavif  only read pictures, without the encoders
#   exiv2             reads files, without network and translations
#   ICU data          sorting in every language, without names of currencies, units, languages and time zones
# Versions have to be those of MSYS2, because its Qt plug-ins use these libraries. The script stops when they differ.
set -e
mkdir -p "$1"; out=$(cd "$1" && pwd); deps=$out/deps; work=$out/deps-work
[ -n "$deps" ] && rm -rf "$deps" "$work"; mkdir -p "$deps/bin" "$work"; cd "$work"

get() { # name version sum address
  has=$(pacman -Q mingw-w64-ucrt-x86_64-$1 | sed 's/.* //; s/-[^-]*$//')
  [ "$has" = "$2" ] || { echo "MSYS2 has $1 $has, this script builds $2. Change the version and the sum."; exit 1; }
  curl -sfL --retry 3 -o $1.tar.gz "$4"
  echo "$3  $1.tar.gz" | sha256sum -c --quiet
  mkdir $1 && tar -xzf $1.tar.gz -C $1 --strip-components 1
}
build() { # name options
  n=$1; shift
  MSYS2_ARG_CONV_EXCL="-DCMAKE_INSTALL_PREFIX=" cmake -S $n -B $n-build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$(cygpath -m "$deps")" \
    -DBUILD_SHARED_LIBS=ON -DCMAKE_DLL_NAME_WITH_SOVERSION=ON "$@" >$n.log 2>&1 && cmake --build $n-build >>$n.log 2>&1 && cmake --install $n-build --strip >>$n.log 2>&1 || { tail -30 $n.log; exit 1; }
}

get libheif 1.23.7 f7483e818503ea6224c8863e4a56ac02c7089021a98472c811c12aa19faf2475 https://github.com/strukturag/libheif/releases/download/v1.23.7/libheif-1.23.7.tar.gz
get libavif 1.4.2 2b645287340ba5a631d268b551dc2d72bd73ac33335962dd36dcdb6d8366921d https://github.com/AOMediaCodec/libavif/archive/v1.4.2/libavif-1.4.2.tar.gz
get exiv2 0.28.9 700b76b97695b2fab4ef8c79619c68ae57d09e0c130724791cafbd39e0eb4aef https://github.com/Exiv2/exiv2/archive/v0.28.9/exiv2-0.28.9.tar.gz

off=; for x in X265 X264 KVAZAAR AOM_DECODER AOM_ENCODER RAV1E SvtEnc OpenH264_DECODER OpenH264_ENCODER JPEG_ENCODER OpenJPEG_ENCODER OpenJPEG_DECODER OPENJPH_ENCODER UVG266 VVDEC VVENC FFMPEG_DECODER LIBSHARPYUV HEADER_COMPRESSION EXAMPLES GDK_PIXBUF; do off="$off -DWITH_$x=OFF"; done
# libheif keeps its name without a number, as in MSYS2.
build libheif $off -DCMAKE_DLL_NAME_WITH_SOVERSION=OFF -DWITH_LIBDE265=ON -DWITH_DAV1D=ON -DWITH_JPEG_DECODER=ON -DENABLE_PLUGIN_LOADING=OFF -DBUILD_TESTING=OFF -DBUILD_DOCUMENTATION=OFF
build libavif -DAVIF_CODEC_DAV1D=SYSTEM -DAVIF_CODEC_AOM=OFF -DAVIF_CODEC_RAV1E=OFF -DAVIF_CODEC_SVT=OFF -DAVIF_LIBSHARPYUV=OFF -DAVIF_LIBXML2=OFF -DAVIF_BUILD_APPS=OFF -DAVIF_BUILD_TESTS=OFF
build exiv2 -DEXIV2_ENABLE_CURL=OFF -DEXIV2_ENABLE_WEBREADY=OFF -DEXIV2_ENABLE_NLS=OFF -DEXIV2_BUILD_SAMPLES=OFF -DEXIV2_BUILD_EXIV2_COMMAND=OFF -DEXIV2_BUILD_UNIT_TESTS=OFF -DCONAN_AUTO_INSTALL=OFF

# The data of ICU: taken from the library, made smaller, and put into a library of the same name.
lib=$(basename /ucrt64/bin/libicudt*.dll .dll); v=${lib#libicudt}
cat >get.c <<'C'
#include <stdio.h>
#include <windows.h>
int main(int n, char **a)
{
    MEMORY_BASIC_INFORMATION i;
    HMODULE m = n == 4 ? LoadLibraryA(a[1]) : NULL;
    const char *p = m ? (const char *)GetProcAddress(m, a[2]) : NULL;
    FILE *f = p && VirtualQuery(p, &i, sizeof i) ? fopen(a[3], "wb") : NULL;
    if (!f) return 1;
    fwrite(p, 1, (const char *)i.BaseAddress + i.RegionSize - p, f);
    return fclose(f);
}
C
gcc get.c -o get.exe && ./get.exe "$(cygpath -w /ucrt64/bin/$lib.dll)" icudt${v}_dat icudt${v}l.dat
icupkg -l icudt${v}l.dat | grep -E '^(lang|zone|curr|unit|region|brkitr|rbnf|translit)/|\.(cnv|cfu|spp)$|^unames\.icu$' >away.txt
mkdir small && icupkg -r away.txt icudt${v}l.dat small/icudt${v}l.dat # ICU looks for the name of this file inside it
printf '.section .rdata,"dr"\n.balign 16\n.globl icudt%s_dat\nicudt%s_dat:\n.incbin "small/icudt%sl.dat"\n' $v $v $v >data.S
printf 'EXPORTS\nicudt%s_dat DATA\n' $v >data.def
gcc -shared -s data.S data.def -o "$deps/bin/$lib.dll"
rm -rf "$work"
du -k "$deps"/bin/*.dll
