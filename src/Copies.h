#pragma once
#include "Picture.h"
#include <QByteArray>
#include <atomic>
#include <functional>
#include <vector>

// Files with the same content. Nothing here writes to a disk.
namespace Copies {

struct File {
    int id = 0;
    QString path;
    qint64 bytes = 0, modified = 0;
    bool wanted = true; // without one like this a group is not read
    Sum known; // empty parts are not known yet
};

// Files that are asked for: those that share their size with another one, where a sum is missing.
std::vector<std::vector<File>> toRead(const std::vector<File> &files);

// Reads them. Every file is told once: with its sums, or with none when it is another path to a file that was already there,
// cannot be read or is not what the index knows.
void read(const std::vector<std::vector<File>> &groups, const std::atomic<bool> &stop, const std::function<void(int id, const Sum &)> &tell);

// Whether two paths are two files with the same bytes. Two paths to one file are not: with one of them the other would go too.
bool certain(const QString &a, const QString &b);

// The one to keep comes first: a name without a mark of a copy, the older file, the shorter path.
bool better(const Picture &a, const Picture &b);
}
