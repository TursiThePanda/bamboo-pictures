#pragma once
#include "Picture.h"
#include <QSize>
#include <QStringList>

class QImageReader;
class QIODevice;
class QFile;

namespace Metadata {
void init();                   // once, before any thread reads a picture
const QStringList &suffixes(); // lower case, only what this build can really read
// The format from the first bytes, "" when they do not tell. The name decides only among those that begin alike.
QByteArray format(const QByteArray &begin, const QString &name);
// Sets the reader to an open file. To find the format Qt asks every plug-in while it holds one lock for the whole program,
// so of all threads only one would read from a slow disk or a network share.
void prepare(QImageReader &reader, QIODevice &file, const QString &name);
// As it is in the file, before it is turned upright. For HEIC the plug-in of Qt would decode the whole picture to tell it.
QSize size(const QImageReader &reader, QIODevice &file);
// Reads size, date and camera. The picture data itself is not decoded.
void read(Picture &p);
void readFrom(QFile &file, Picture &p); // here, from an open file; of p.path only the name is used
}
