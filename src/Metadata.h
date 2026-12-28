#pragma once
#include "Picture.h"
#include <QStringList>

namespace Metadata {
void init();                   // once, before any thread reads a picture
const QStringList &suffixes(); // lower case, only what this build can really read
// Reads size, date and camera. The picture data itself is not decoded.
void read(Picture &p);
}
