#include "Copies.h"
#include <QCryptographicHash>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QHash>
#include <QRegularExpression>
#include <algorithm>
#ifdef Q_OS_WIN
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#undef near
#undef far
#else
#include <sys/stat.h>
#endif

namespace Copies {

static constexpr qint64 headSize = 64 * 1024, piece = 1024 * 1024;

// How the disk knows a file. One share can be connected at two places: there the disk is another one, but the number of the file
// or its times are the same. A copy can take over the time of the content, the time of the last change of the file it cannot.
struct Mark {
    bool known = false;
    QByteArray disk, number;
    qint64 content = 0, change = 0;
    bool sameFile(const Mark &o) const
    {
        if (!known || !o.known || content != o.content) return false;
        return (!number.isEmpty() && number == o.number) || (disk != o.disk && change == o.change);
    }
};

static Mark markOf(const QString &path)
{
    Mark m;
#ifdef Q_OS_WIN
    const HANDLE h = CreateFileW(reinterpret_cast<LPCWSTR>(QDir::toNativeSeparators(path).utf16()), FILE_READ_ATTRIBUTES,
                                 FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr);
    if (h == INVALID_HANDLE_VALUE) return m;
    FILE_BASIC_INFO times;
    if (GetFileInformationByHandleEx(h, FileBasicInfo, &times, sizeof times)) {
        // Not one that only a cloud has: reading it would bring it down. The numbers are FILE_ATTRIBUTE_OFFLINE and the two RECALL_ON ones.
        m.known = !(times.FileAttributes & (0x1000 | 0x40000 | 0x400000));
        m.content = times.LastWriteTime.QuadPart;
        m.change = times.ChangeTime.QuadPart;
    }
    BY_HANDLE_FILE_INFORMATION info;
    if (GetFileInformationByHandle(h, &info)) {
        m.disk = QByteArray::number(qulonglong(info.dwVolumeSerialNumber));
        if (const qulonglong n = (qulonglong(info.nFileIndexHigh) << 32) | info.nFileIndexLow) m.number = QByteArray::number(n);
    }
    CloseHandle(h);
#else
    struct stat s;
    if (stat(QFile::encodeName(path).constData(), &s)) return m;
#ifdef Q_OS_MACOS
    const auto &content = s.st_mtimespec, &change = s.st_ctimespec;
#else
    const auto &content = s.st_mtim, &change = s.st_ctim;
#endif
    m.known = true;
    m.content = qint64(content.tv_sec) * 1000000000 + content.tv_nsec;
    m.change = qint64(change.tv_sec) * 1000000000 + change.tv_nsec;
    m.disk = QByteArray::number(qulonglong(s.st_dev));
    if (s.st_ino) m.number = QByteArray::number(qulonglong(s.st_ino));
#endif
    return m;
}

// Of the beginning, or of the whole file. Empty = it could not be read to the end.
static QByteArray sumOf(const QString &path, qint64 bytes, bool whole, const std::atomic<bool> &stop)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly | QIODevice::Unbuffered)) return {};
    QCryptographicHash h(QCryptographicHash::Sha256);
    qint64 left = whole ? bytes : std::min(bytes, headSize);
    while (left > 0) {
        if (stop) return {};
        const QByteArray part = f.read(std::min(left, piece));
        if (part.isEmpty()) return {};
        h.addData(part);
        left -= part.size();
    }
    return h.result().toHex();
}

static bool asKnown(const File &f)
{
    const QFileInfo i(f.path);
    return i.isFile() && i.size() == f.bytes && i.lastModified().toMSecsSinceEpoch() == f.modified;
}

// Files that share their size and their beginning have to be read whole.
static bool settled(const std::vector<File> &group)
{
    QHash<QByteArray, int> heads;
    for (const File &f : group) {
        if (f.known.head.isEmpty()) return false;
        ++heads[f.known.head];
    }
    return std::all_of(group.begin(), group.end(), [&](const File &f) { return heads.value(f.known.head) < 2 || !f.known.whole.isEmpty(); });
}

std::vector<std::vector<File>> toRead(const std::vector<File> &files)
{
    QHash<qint64, std::vector<File>> sizes;
    for (const File &f : files) if (f.bytes > 0) sizes[f.bytes].push_back(f);
    std::vector<std::vector<File>> out;
    for (auto &g : sizes) if (g.size() > 1 && std::any_of(g.begin(), g.end(), [](const File &f) { return f.wanted; }) && !settled(g)) out.push_back(std::move(g));
    return out;
}

void read(const std::vector<std::vector<File>> &groups, const std::atomic<bool> &stop, const std::function<void(int, const Sum &)> &tell)
{
    for (const std::vector<File> &group : groups) {
        std::vector<File> files;
        QHash<qint64, std::vector<Mark>> marks; // by the time of the content
        for (const File &f : group) {
            if (stop) return;
            const Mark m = markOf(f.path);
            auto &same = marks[m.content];
            if (!m.known || !asKnown(f) || std::any_of(same.begin(), same.end(), [&](const Mark &o) { return m.sameFile(o); })) { tell(f.id, {}); continue; }
            same.push_back(m);
            files.push_back(f);
        }
        QHash<QByteArray, int> heads;
        for (File &f : files) {
            if (f.known.head.isEmpty()) f.known.head = sumOf(f.path, f.bytes, false, stop);
            if (stop) return;
            if (!f.known.head.isEmpty()) ++heads[f.known.head];
        }
        for (File &f : files) {
            if (f.known.head.isEmpty()) { tell(f.id, {}); continue; }
            if (f.known.whole.isEmpty() && heads.value(f.known.head) > 1) {
                f.known.whole = f.bytes <= headSize ? f.known.head : sumOf(f.path, f.bytes, true, stop);
                if (stop) return;
                if (f.known.whole.isEmpty()) { tell(f.id, {}); continue; }
            }
            tell(f.id, f.known);
        }
    }
}

bool certain(const QString &a, const QString &b)
{
    const Mark x = markOf(a), y = markOf(b);
    if (a == b || !x.known || !y.known || x.sameFile(y)) return false;
    QFile f(a), g(b);
    if (!f.open(QIODevice::ReadOnly | QIODevice::Unbuffered) || !g.open(QIODevice::ReadOnly | QIODevice::Unbuffered)) return false;
    const qint64 size = f.size();
    if (size <= 0 || size != g.size()) return false;
    const auto next = [](QFile &file, qint64 want) {
        QByteArray out;
        while (out.size() < want) {
            const QByteArray part = file.read(want - out.size());
            if (part.isEmpty()) break;
            out += part;
        }
        return out;
    };
    for (qint64 left = size; left > 0;) {
        const qint64 want = std::min(left, piece);
        const QByteArray p = next(f, want), q = next(g, want);
        if (p.size() != want || p != q) return false;
        left -= want;
    }
    return true;
}

bool better(const Picture &a, const Picture &b)
{
    // "IMG_1 (2).jpg", "IMG_1 copy.jpg", "Copy of IMG_1.jpg" and what the systems write in the other languages of the program
    static const QRegularExpression mark(QStringLiteral("(\\(\\d+\\)|[ _-](copy|kopie|kopia|copia|copie)( ?\\(?\\d+\\)?)?)$|^(copy of|kopie|kopia|copia de|copia di|copie de) "),
                                         QRegularExpression::CaseInsensitiveOption);
    const auto marked = [](const Picture &p) { return mark.match(p.name().section(u'.', 0, -2)).hasMatch(); };
    if (const bool x = marked(a), y = marked(b); x != y) return y;
    const qint64 s = std::min(a.created, a.modified), t = std::min(b.created, b.modified);
    if (s != t) return s < t;
    if (a.path.size() != b.path.size()) return a.path.size() < b.path.size();
    return a.path < b.path;
}
}
