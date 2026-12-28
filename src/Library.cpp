#include "Library.h"
#include "Metadata.h"
#include "Thumbnails.h"
#include <QClipboard>
#include <QDesktopServices>
#include <QDir>
#include <QFileInfo>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QMap>
#include <QProcess>
#include <QSaveFile>
#include <QtConcurrent>
#include <algorithm>
#include <functional>
#if defined(Q_OS_LINUX)
#include <QDBusConnection>
#include <QDBusMessage>
#endif

struct Library::Scan {
    QStringList roots;
    struct Known { int id; qint64 modified, bytes, created; };
    QHash<QString, Known> known; // by path
    std::atomic<bool> stop = false;
    // results
    QSet<QString> seen;
    QStringList skipped; // folders that could not be read: what is inside stays as it was
    QStringList folders;
    std::vector<std::pair<int, qint64>> created; // of known pictures, where it differs
};

static bool under(const QString &path, const QString &folder)
{
    return path.size() > folder.size() && path.startsWith(folder) && (folder.endsWith(u'/') || path[folder.size()] == u'/');
}

Library::Library(const QString &dataFolder, QObject *parent) : QObject(parent), m_data(dataFolder)
{
    QDir().mkpath(dataFolder);
    m_settings = std::make_unique<QSettings>(dataFolder + QStringLiteral("/settings.ini"), QSettings::IniFormat);
    m_mode = m_settings->value("mode", "tiles").toString();
    m_group = m_settings->value("group", "none").toString();
    m_sort = m_settings->value("sort", "taken").toString();
    m_ascending = m_settings->value("ascending", false).toBool();
    if (m_collator.locale().language() == QLocale::C) m_collator.setLocale(QLocale(QLocale::English)); // C cannot count
    m_collator.setNumericMode(true); // 2 before 10
    m_collator.setCaseSensitivity(Qt::CaseInsensitive);
    m_theme = m_settings->value("theme", "system").toString();
    m_wheel = m_settings->value("wheel", "step").toString();
    m_viewerFilm = m_settings->value("viewerFilm", false).toBool();
    m_subfolders = m_settings->value("subfolders", true).toBool();
    m_pictureSize = m_settings->value("pictureSize", "fit").toString();
    m_autoLook = m_settings->value("autoLook", true).toBool();
    m_in.gap = std::clamp(m_settings->value("gap", 6).toDouble(), 0.0, 24.0);
    m_in.row = std::clamp(m_settings->value("rowSize", 1).toDouble(), 0.7, 5.0);
    m_in.size = std::clamp(m_settings->value("tileSize", 1).toDouble(), 0.4, 2.4);
    m_in.mode = m_mode == u"squares" ? TileLayout::Squares : m_mode == u"list" ? TileLayout::List : m_mode == u"film" ? TileLayout::Film : TileLayout::Tiles;
    const QStringList flipped = m_settings->value("flipped").toStringList();
    m_flipped = QSet<QString>(flipped.begin(), flipped.end());

    m_soon.setSingleShot(true);
    m_soon.setInterval(400);
    connect(&m_soon, &QTimer::timeout, this, [this] { refresh(); rebuildTrees(); });
    m_rescan.setSingleShot(true);
    m_rescan.setInterval(1500);
    connect(&m_rescan, &QTimer::timeout, this, &Library::rescan);
    m_regular.setSingleShot(true);
    connect(&m_regular, &QTimer::timeout, this, &Library::rescan);
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this] { m_rescan.start(); });
    m_save.setSingleShot(true);
    m_save.setInterval(500);
    connect(&m_save, &QTimer::timeout, this, &Library::saveSettings);

    if (!m_store.open(dataFolder, &m_problem)) return;
    m_all = m_store.pictures();
    for (int i = 0; i < int(m_all.size()); ++i) {
        m_byPath.insert(m_all[i].path, i);
        m_byId.insert(m_all[i].id, i);
    }
    m_roots = m_store.roots();
    m_albums = m_store.albums();
    m_inAlbum = m_store.albumPictures();
    refresh();
    rebuildTrees();
    rescan();
}

Library::~Library()
{
    if (m_scan) m_scan->stop = true;
    m_work.waitForFinished();
    if (m_save.isActive()) saveSettings();
}

void Library::saveSettings()
{
    m_settings->setValue("mode", m_mode);
    m_settings->setValue("group", m_group);
    m_settings->setValue("sort", m_sort);
    m_settings->setValue("ascending", m_ascending);
    m_settings->setValue("theme", m_theme);
    m_settings->setValue("wheel", m_wheel);
    m_settings->setValue("viewerFilm", m_viewerFilm);
    m_settings->setValue("subfolders", m_subfolders);
    m_settings->setValue("pictureSize", m_pictureSize);
    m_settings->setValue("autoLook", m_autoLook);
    m_settings->setValue("gap", m_in.gap);
    m_settings->setValue("tileSize", m_in.size);
    m_settings->setValue("rowSize", m_in.row);
    m_settings->setValue("flipped", QStringList(m_flipped.begin(), m_flipped.end()));
}

bool Library::visible(const Picture &p) const
{
    return !p.missing && std::any_of(m_roots.begin(), m_roots.end(), [&](const QString &r) { return under(p.path, r); });
}

const Picture *Library::at(int i) const { return i >= 0 && i < int(m_shown.size()) ? &m_all[m_shown[i]] : nullptr; }

// ---- what is shown

void Library::setScope(const QString &s)
{
    if (s == m_scope) return;
    m_scope = s;
    m_anchor = 0;
    clearSelection();
    refresh();
    emit scopeChanged();
}

void Library::setSearch(const QString &s)
{
    if (s == m_search) return;
    m_search = s;
    refresh();
    emit scopeChanged();
}

void Library::setFilter(const QVariantMap &f)
{
    if (f == m_fields) return;
    m_fields = f;
    m_filter = Filter(f);
    refresh();
    emit filterChanged();
    emit scopeChanged();
}

QStringList Library::present(const QString &what) const
{
    QSet<QString> found;
    for (const Picture &p : m_all)
        if (visible(p)) found.insert(what == u"kind" ? p.kind() : p.camera);
    found.remove(QString());
    QStringList out(found.begin(), found.end());
    out.sort(Qt::CaseInsensitive);
    return out;
}

void Library::refresh()
{
    QSet<int> album;
    const bool byAlbum = m_scope.startsWith(u"album:");
    if (byAlbum)
        for (int a : albumAndInside(m_scope.mid(6).toInt())) album.unite(m_inAlbum.value(a));
    const QString folder = m_scope.startsWith(u"folder:") ? m_scope.mid(7) : QString();
    const bool starred = m_scope == u"starred";
    const QStringList words = m_search.simplified().split(u' ', Qt::SkipEmptyParts);

    m_shown.clear();
    for (int i = 0; i < int(m_all.size()); ++i) {
        const Picture &p = m_all[i];
        if (starred && !p.starred) continue;
        if (byAlbum && !album.contains(p.id)) continue;
        if (!folder.isEmpty() && !(m_subfolders ? under(p.path, folder) : p.folder() == folder)) continue;
        if (!visible(p) || !m_filter.passes(p)) continue;
        if (!words.isEmpty()) {
            const QDate d = QDateTime::fromMSecsSinceEpoch(p.taken, QTimeZone::UTC).date();
            const QString text = p.path + u' ' + p.camera + u' ' + d.toString(Qt::ISODate) + u' ' + QLocale(QLocale::English).toString(d, QStringLiteral("d MMMM yyyy"));
            if (!std::all_of(words.begin(), words.end(), [&](const QString &w) { return text.contains(w, Qt::CaseInsensitive); })) continue;
        }
        m_shown.push_back(i);
    }
    order();

    // A hidden picture must never stay selected, or an action would touch something nobody sees.
    const auto before = m_selection.size();
    m_selection.removeIf([&](int id) { return !m_place.contains(id); });
    if (m_selection.size() != before) { ++m_marks; emit selectionChanged(); }
    relayout();
}

qint64 Library::moment(const Picture &p) const
{
    return m_sort == u"created" ? Grouping::wallClock(p.created) : m_sort == u"modified" ? Grouping::wallClock(p.modified) : p.taken;
}

// Groups go by date, newest first unless the dates themselves ascend. Inside a group the chosen order holds.
void Library::order()
{
    struct Item { qint64 group, key; int name, at; };
    const Group g = Grouping::fromName(m_group);
    const bool dates = m_sort == u"taken" || m_sort == u"created" || m_sort == u"modified", kinds = m_sort == u"kind", up = m_ascending, groupsUp = dates && up;
    std::vector<int> name; // place in m_all to place in the order of names
    if (kinds || m_sort == u"name") {
        for (size_t i = m_names.size(); i < m_all.size(); ++i) m_names.push_back(m_collator.sortKey(m_all[i].name()));
        std::vector<int> byName = m_shown;
        std::sort(byName.begin(), byName.end(), [&](int a, int b) { return *m_names[a] < *m_names[b]; });
        name.resize(m_all.size());
        for (size_t i = 0; i < byName.size(); ++i) // the same name gets the same number
            name[byName[i]] = i && !(*m_names[byName[i - 1]] < *m_names[byName[i]]) ? name[byName[i - 1]] : int(i);
    }
    QMap<QString, int> suffix;
    if (kinds) {
        for (int i : m_shown) suffix.insert(m_all[i].kind(), 0);
        int n = 0;
        for (int &v : suffix) v = n++;
    }
    std::vector<Item> items;
    items.reserve(m_shown.size());
    for (int i : m_shown) {
        const Picture &p = m_all[i];
        const qint64 when = moment(p);
        const qint64 key = dates ? when : m_sort == u"added" ? p.id : m_sort == u"size" ? p.bytes : m_sort == u"dimensions" ? qint64(p.width) * p.height
                         : kinds ? suffix.value(p.kind()) : name[i];
        items.push_back({Grouping::key(when, g), key, kinds ? name[i] : 0, i});
    }
    std::sort(items.begin(), items.end(), [&](const Item &a, const Item &b) {
        if (a.group != b.group) return groupsUp ? a.group < b.group : a.group > b.group;
        if (a.key != b.key) return up ? a.key < b.key : a.key > b.key;
        if (a.name != b.name) return a.name < b.name;
        return m_all[a.at].path < m_all[b.at].path;
    });
    for (size_t i = 0; i < items.size(); ++i) m_shown[i] = items[i].at;
    m_place.clear();
    m_place.reserve(int(m_shown.size()));
    for (int i = 0; i < int(m_shown.size()); ++i) m_place.insert(m_all[m_shown[i]].id, i);
}

void Library::relayout()
{
    const Group g = Grouping::fromName(m_group);
    std::vector<TileLayout::Item> items;
    items.reserve(m_shown.size());
    for (int i : m_shown) items.push_back({m_all[i].aspect(), Grouping::key(moment(m_all[i]), g)});
    m_in.grouped = g != Group::None;
    m_layout.build(items, m_in);
    ++m_revision;
    emit layoutChanged();
}

void Library::setMode(const QString &m)
{
    if (m == m_mode) return;
    m_mode = m;
    m_in.mode = m == u"squares" ? TileLayout::Squares : m == u"list" ? TileLayout::List : m == u"film" ? TileLayout::Film : TileLayout::Tiles;
    relayout();
    emit viewChanged();
    m_save.start();
}

void Library::setGroup(const QString &g)
{
    if (g == m_group) return;
    m_group = g;
    order();
    relayout();
    emit viewChanged();
    m_save.start();
}

void Library::setSort(const QString &s)
{
    if (s == m_sort) return;
    m_sort = s;
    m_ascending = s == u"name" || s == u"kind";
    order();
    relayout();
    emit viewChanged();
    emit scopeChanged(); // back to the start
    m_save.start();
}

void Library::setAscending(bool on)
{
    if (on == m_ascending) return;
    m_ascending = on;
    order();
    relayout();
    emit viewChanged();
    emit scopeChanged();
    m_save.start();
}

void Library::setGap(double g)
{
    g = std::clamp(std::round(g), 0.0, 24.0);
    if (g == m_in.gap) return;
    m_in.gap = g;
    relayout();
    emit viewChanged();
    m_save.start();
}

void Library::setTileSize(double s)
{
    s = std::clamp(s, 0.4, 2.4);
    if (s == m_in.size) return;
    m_in.size = s;
    relayout();
    emit viewChanged();
    m_save.start();
}

void Library::setPictureSize(const QString &s)
{
    if (s == m_pictureSize) return;
    m_pictureSize = s;
    emit pictureSizeChanged();
    m_save.start();
}

void Library::setAutoLook(bool on)
{
    if (on == m_autoLook) return;
    m_autoLook = on;
    emit autoLookChanged();
    m_save.start();
    if (on) return rescan(); // watches again when it is done
    m_rescan.stop();
    m_regular.stop();
    if (const auto old = m_watcher.directories(); !old.isEmpty()) m_watcher.removePaths(old);
}

// The next look by the clock. A slow folder is looked at less often.
void Library::lookLater()
{
    if (m_autoLook && !m_roots.isEmpty()) m_regular.start(int(std::clamp<qint64>(20 * m_scanTime.elapsed(), lookEvery, 3600 * 1000)));
}

void Library::setSubfolders(bool on)
{
    if (on == m_subfolders) return;
    m_subfolders = on;
    emit subfoldersChanged();
    rebuildTrees();
    if (m_scope.startsWith(u"folder:")) { refresh(); emit scopeChanged(); }
    m_save.start();
}

void Library::setRowSize(double s)
{
    s = std::clamp(s, 0.7, 5.0);
    if (s == m_in.row) return;
    m_in.row = s;
    relayout();
    emit viewChanged();
    m_save.start();
}

void Library::setPaneWidth(double w)
{
    if (w == m_in.width || w < 1) return;
    m_in.width = w;
    if (m_in.mode != TileLayout::Film) relayout();
    emit viewChanged();
}

void Library::setTheme(const QString &t)
{
    if (t == m_theme) return;
    m_theme = t;
    emit themeChanged();
    m_save.start();
}

void Library::setWheel(const QString &w)
{
    if (w == m_wheel) return;
    m_wheel = w;
    emit wheelChanged();
    m_save.start();
}

void Library::setViewerFilm(bool on)
{
    if (on == m_viewerFilm) return;
    m_viewerFilm = on;
    emit viewerFilmChanged();
    m_save.start();
}

QRectF Library::rect(int i, int) const { return i >= 0 && i < int(m_layout.rects().size()) ? m_layout.rects()[i] : QRectF(); }

QVariantMap Library::heading(int i, int) const
{
    if (i < 0 || i >= headingCount()) return {};
    const auto &h = m_layout.headings()[i];
    const Picture *p = at(h.first);
    return {{"title", p ? Grouping::title(moment(*p), Grouping::fromName(m_group)) : QString()}, {"pos", h.pos}, {"count", h.count}};
}

QVariantMap Library::info(int i, int) const
{
    const Picture *p = at(i);
    if (!p) return {};
    QString folder = p->folder();
    const QString home = QDir::homePath();
    if (folder == home || under(folder, home)) folder = u'~' + folder.mid(home.size());
    return {{"id", p->id}, {"name", p->name()}, {"folder", QDir::toNativeSeparators(folder)}, {"aspect", p->aspect()}, {"starred", p->starred},
            {"readable", p->width > 0}, {"camera", p->camera}, {"when", Grouping::dateTimeText(p->taken)}, {"moment", Grouping::dateTimeText(moment(*p))}, {"fromFile", p->takenFromFile},
            {"size", QLocale(QLocale::English).formattedDataSize(p->bytes, 1, QLocale::DataSizeSIFormat)}, {"width", p->width}, {"height", p->height}};
}

int Library::indexOf(int id) const { return m_place.value(id, -1); }

QString Library::thumb(int i, double pixels, int) const
{
    const Picture *p = at(i);
    if (!p || !p->width) return {};
    const int px = pixels <= 340 ? 320 : pixels <= 700 ? 640 : 1280;
    return Thumbnails::url(false, px, p->modified, p->path);
}

QString Library::full(int i, int pixels) const
{
    const Picture *p = at(i);
    return p && p->width ? Thumbnails::url(true, pixels, p->modified, p->path) : QString();
}

// ---- trees of the left panel

std::vector<int> Library::albumAndInside(int id) const
{
    std::vector<int> all{id};
    for (size_t i = 0; i < all.size(); ++i)
        for (const Album &a : m_albums)
            if (a.parent == all[i]) all.push_back(a.id);
    return all;
}

int Library::albumsInside(int id) const { return int(albumAndInside(id).size()) - 1; }

void Library::rebuildTrees()
{
    const QVariantList oldRows = m_albumRows, oldTree = m_albumTree, oldFolders = m_folderRows;
    m_total = m_starred = 0;
    QSet<int> alive;
    QHash<QString, int> inFolder;
    for (const Picture &p : m_all) {
        if (!visible(p)) continue;
        ++m_total;
        m_starred += p.starred;
        alive.insert(p.id);
        ++inFolder[p.folder()];
    }

    m_albumRows.clear();
    m_albumTree.clear();
    std::function<void(int, int, bool)> albums = [&](int parent, int depth, bool seen) {
        for (const Album &a : m_albums) {
            if (a.parent != parent) continue;
            QSet<int> in;
            const auto all = albumAndInside(a.id);
            for (int x : all) in.unite(m_inAlbum.value(x));
            in.intersect(alive);
            const QString key = QStringLiteral("album:%1").arg(a.id);
            const bool open = !m_flipped.contains(key); // albums start open
            const QVariantMap row{{"key", key}, {"id", a.id}, {"name", a.name}, {"count", in.size()}, {"depth", depth}, {"kids", all.size() > 1}, {"open", open}};
            m_albumTree << row;
            if (seen) m_albumRows << row;
            albums(a.id, depth + 1, seen && open);
        }
    };
    albums(0, 0, true);

    m_folderRows.clear();
    for (const QString &root : std::as_const(m_roots)) {
        QHash<QString, int> sum;
        QHash<QString, QSet<QString>> kids;
        for (auto it = inFolder.cbegin(); it != inFolder.cend(); ++it) {
            QString f = it.key();
            if (f != root && !under(f, root)) continue;
            for (;; f = f.section(u'/', 0, -2)) {
                sum[f] += it.value();
                if (f == root || f.isEmpty()) break;
                kids[f.section(u'/', 0, -2)].insert(f);
            }
        }
        std::function<void(const QString &, int)> folders = [&](const QString &f, int depth) {
            QStringList inside(kids[f].begin(), kids[f].end());
            std::sort(inside.begin(), inside.end(), [](const QString &a, const QString &b) { return a.compare(b, Qt::CaseInsensitive) < 0; });
            const QString key = QStringLiteral("folder:") + f;
            const bool open = m_flipped.contains(key); // folders start closed
            const QString name = f.section(u'/', -1);
            m_folderRows << QVariantMap{{"key", key}, {"path", f}, {"name", name.isEmpty() ? f : name}, {"count", m_subfolders ? sum.value(f) : inFolder.value(f)}, {"depth", depth}, {"kids", !inside.isEmpty()}, {"open", open}, {"root", depth == 0}};
            if (open)
                for (const QString &k : std::as_const(inside)) folders(k, depth + 1);
        };
        folders(root, 0);
    }
    if (oldRows != m_albumRows || oldTree != m_albumTree) emit albumsChanged();
    if (oldFolders != m_folderRows) emit foldersChanged();
    emit treesChanged();
}

void Library::flip(const QString &key)
{
    if (!m_flipped.remove(key)) m_flipped.insert(key);
    rebuildTrees();
    m_save.start();
}

// ---- albums, stars

int Library::createAlbum(const QString &name, int parent)
{
    const QString n = name.trimmed();
    if (n.isEmpty()) return 0;
    const int id = m_store.addAlbum(n, parent);
    if (parent) m_flipped.remove(QStringLiteral("album:%1").arg(parent));
    m_albums = m_store.albums();
    rebuildTrees();
    exportAlbums();
    return id;
}

void Library::renameAlbum(int id, const QString &name)
{
    if (name.trimmed().isEmpty()) return;
    m_store.renameAlbum(id, name.trimmed());
    m_albums = m_store.albums();
    rebuildTrees();
    exportAlbums();
}

void Library::deleteAlbum(int id)
{
    const auto gone = albumAndInside(id);
    m_store.deleteAlbums(gone);
    for (int a : gone) m_inAlbum.remove(a);
    m_albums = m_store.albums();
    if (m_scope.startsWith(u"album:") && std::find(gone.begin(), gone.end(), m_scope.mid(6).toInt()) != gone.end()) setScope(QStringLiteral("all"));
    rebuildTrees();
    exportAlbums();
}

std::vector<int> Library::chosen(int index) const
{
    if (index >= 0) {
        const Picture *p = at(index);
        return p ? std::vector<int>{p->id} : std::vector<int>{};
    }
    return {m_selection.begin(), m_selection.end()};
}

void Library::addToAlbum(int album, int index)
{
    const auto ids = chosen(index);
    m_store.setInAlbum(album, ids, true);
    for (int id : ids) m_inAlbum[album].insert(id);
    if (m_scope.startsWith(u"album:")) refresh();
    rebuildTrees();
    exportAlbums();
}

void Library::removeFromAlbum(int album, int index)
{
    // The view of an album also shows the albums inside it, so the picture has to leave those too.
    const auto ids = chosen(index);
    for (int a : albumAndInside(album)) {
        m_store.setInAlbum(a, ids, false);
        for (int id : ids) m_inAlbum[a].remove(id);
    }
    refresh();
    rebuildTrees();
    exportAlbums();
}

void Library::star(int index)
{
    const auto ids = chosen(index);
    if (ids.empty()) return;
    // One picture without a star is enough to give it to all.
    const bool on = std::any_of(ids.begin(), ids.end(), [&](int id) { return !m_all[m_byId.value(id)].starred; });
    m_store.setStarred(ids, on);
    for (int id : ids) m_all[m_byId.value(id)].starred = on;
    if (m_scope == u"starred") refresh();
    else { ++m_revision; emit layoutChanged(); }
    rebuildTrees();
}

// The index can be rebuilt from the files, the albums cannot. So they are also kept as readable text.
void Library::exportAlbums()
{
    std::function<QJsonArray(int)> tree = [&](int parent) {
        QJsonArray out;
        for (const Album &a : m_albums) {
            if (a.parent != parent) continue;
            QStringList paths;
            for (int id : m_inAlbum.value(a.id))
                if (m_byId.contains(id)) paths << m_all[m_byId.value(id)].path;
            paths.sort();
            out << QJsonObject{{"name", a.name}, {"pictures", QJsonArray::fromStringList(paths)}, {"albums", tree(a.id)}};
        }
        return out;
    };
    QSaveFile f(m_data + QStringLiteral("/albums.json"));
    if (f.open(QIODevice::WriteOnly)) {
        f.write(QJsonDocument(QJsonObject{{"version", 1}, {"albums", tree(0)}}).toJson());
        f.commit();
    }
}

// ---- selection

bool Library::isSelected(int i, int) const
{
    const Picture *p = at(i);
    return p && m_selection.contains(p->id);
}

// With range everything from the last touched picture to this one is added. Without a start, this one becomes it.
void Library::toggle(int i, bool range)
{
    const Picture *p = at(i);
    if (!p) return;
    const int from = indexOf(m_anchor);
    if (range && from >= 0 && !m_selection.isEmpty()) {
        for (int k = std::min(from, i); k <= std::max(from, i); ++k) m_selection.insert(at(k)->id);
    } else if (range || !m_selection.remove(p->id)) {
        m_selection.insert(p->id);
    }
    m_anchor = p->id;
    ++m_marks;
    emit selectionChanged();
}

void Library::selectAll()
{
    for (int i : m_shown) m_selection.insert(m_all[i].id);
    ++m_marks;
    emit selectionChanged();
}

void Library::clearSelection()
{
    if (m_selection.isEmpty()) return;
    m_selection.clear();
    ++m_marks;
    emit selectionChanged();
}

// ---- folders

void Library::addFolder(const QUrl &url)
{
    const QString path = QDir(url.isLocalFile() ? url.toLocalFile() : url.toString()).absolutePath();
    if (path.isEmpty() || !QFileInfo(path).isDir()) return;
    if (!m_roots.contains(path)) {
        m_store.setRoot(path, true);
        m_roots = m_store.roots();
        refresh();
        rebuildTrees();
    }
    rescan();
}

void Library::removeFolder(const QString &path)
{
    m_store.setRoot(path, false);
    m_roots = m_store.roots();
    if (m_scope.startsWith(u"folder:") && (m_scope.mid(7) == path || under(m_scope.mid(7), path))) setScope(QStringLiteral("all"));
    refresh();
    rebuildTrees();
}

void Library::rescan()
{
    if (m_scanning) {
        m_again = true;
        return;
    }
    if (m_roots.isEmpty()) return;
    auto scan = std::make_shared<Scan>();
    scan->roots = m_roots;
    for (const Picture &p : m_all) scan->known.insert(p.path, {p.id, p.modified, p.bytes, p.created});
    m_scan = scan;
    m_regular.stop();
    m_scanTime.start();
    m_scanning = true;
    m_scanned = 0;
    emit scanChanged();

    m_work = QtConcurrent::run([this, scan] {
        static const QSet<QString> never = {"@eaDir", "#recycle", "$RECYCLE.BIN", "System Volume Information"};
        const QStringList &suffixes = Metadata::suffixes();
        std::vector<Picture> batch;
        auto send = [&] {
            if (batch.empty() || scan->stop) return;
            QtConcurrent::blockingMap(batch, Metadata::read);
            QMetaObject::invokeMethod(this, [this, b = std::move(batch)]() mutable { take(std::move(b)); }, Qt::QueuedConnection);
            batch = {};
        };
        QStringList todo = scan->roots;
        while (!todo.isEmpty() && !scan->stop) {
            const QString folder = todo.takeLast();
            const QFileInfo f(folder);
            if (!f.isDir() || !f.isReadable()) {
                scan->skipped << folder;
                continue;
            }
            scan->folders << folder;
            const auto entries = QDir(folder).entryInfoList(QDir::Files | QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks, QDir::NoSort);
            for (const QFileInfo &e : entries) {
                if (e.fileName().startsWith(u'.')) continue; // hidden also on Windows; and "._" files left by Macs
                if (e.isDir()) {
                    if (!never.contains(e.fileName()) && !e.fileName().endsWith(u".photoslibrary")) todo << e.filePath();
                    continue;
                }
                if (!suffixes.contains(e.suffix().toLower())) continue;
                const QString path = e.filePath();
                scan->seen.insert(path);
                const qint64 time = e.lastModified().toMSecsSinceEpoch();
                const QDateTime birth = e.birthTime();
                const qint64 made = birth.isValid() && birth.toMSecsSinceEpoch() > 0 ? birth.toMSecsSinceEpoch() : time;
                const auto it = scan->known.constFind(path);
                if (it != scan->known.cend() && it->modified == time && it->bytes == e.size()) {
                    if (it->created != made) scan->created.push_back({it->id, made});
                    continue;
                }
                Picture p;
                p.path = path;
                p.modified = time;
                p.created = made;
                p.bytes = e.size();
                batch.push_back(std::move(p));
                if (batch.size() >= 200) send();
            }
        }
        send();
        QMetaObject::invokeMethod(this, [this, scan] { finish(scan); }, Qt::QueuedConnection);
    });
}

void Library::take(std::vector<Picture> batch)
{
    m_store.save(batch);
    for (Picture &p : batch) {
        if (!p.id) continue;
        const auto it = m_byPath.constFind(p.path);
        if (it != m_byPath.cend()) {
            m_all[*it] = std::move(p);
        } else {
            m_byPath.insert(p.path, int(m_all.size()));
            m_byId.insert(p.id, int(m_all.size()));
            m_all.push_back(std::move(p));
        }
    }
    m_scanned += int(batch.size());
    emit scanChanged();
    if (!m_soon.isActive()) m_soon.start();
}

void Library::finish(const std::shared_ptr<Scan> &scan)
{
    if (!scan->stop) {
        std::vector<int> gone, back;
        for (Picture &p : m_all) {
            const bool in = std::any_of(scan->roots.begin(), scan->roots.end(), [&](const QString &r) { return under(p.path, r); });
            const bool unknown = std::any_of(scan->skipped.begin(), scan->skipped.end(), [&](const QString &r) { return under(p.path, r); });
            if (!in || unknown) continue;
            const bool missing = !scan->seen.contains(p.path);
            if (missing == p.missing) continue;
            p.missing = missing;
            (missing ? gone : back).push_back(p.id);
        }
        // Only marked, not removed: when the file comes back, its star and albums come back with it.
        if (!gone.empty()) m_store.setMissing(gone, true);
        if (!back.empty()) m_store.setMissing(back, false);
        if (const auto old = m_watcher.directories(); !old.isEmpty()) m_watcher.removePaths(old);
        if (m_autoLook && !scan->folders.isEmpty()) m_watcher.addPaths(scan->folders.first(std::min<qsizetype>(scan->folders.size(), 4000)));
        if (!scan->created.empty()) m_store.setCreated(scan->created);
        for (const auto &[id, time] : scan->created) m_all[m_byId.value(id)].created = time;
        if (!gone.empty() || !back.empty() || m_scanned || !scan->created.empty()) {
            refresh();
            rebuildTrees();
        }
    }
    m_scanning = false;
    m_scan.reset();
    emit scanChanged();
    if (std::exchange(m_again, false)) rescan();
    else lookLater();
}

// ---- desktop

void Library::showInFolder(int i) const
{
    const Picture *p = at(i);
    if (!p) return;
#if defined(Q_OS_WIN)
    QProcess explorer;
    explorer.setProgram(QStringLiteral("explorer.exe"));
    explorer.setNativeArguments(QStringLiteral("/select,\"%1\"").arg(QDir::toNativeSeparators(p->path)));
    explorer.startDetached();
#elif defined(Q_OS_MACOS)
    QProcess::startDetached(QStringLiteral("/usr/bin/open"), {QStringLiteral("-R"), p->path});
#else
    auto call = QDBusMessage::createMethodCall("org.freedesktop.FileManager1", "/org/freedesktop/FileManager1", "org.freedesktop.FileManager1", "ShowItems");
    call << QStringList{QUrl::fromLocalFile(p->path).toString(QUrl::FullyEncoded)} << QString();
    if (!QDBusConnection::sessionBus().send(call)) QDesktopServices::openUrl(QUrl::fromLocalFile(p->folder()));
#endif
}

void Library::showFolder(const QString &path) const { QDesktopServices::openUrl(QUrl::fromLocalFile(path)); }

void Library::copyPath(int i) const
{
    if (const Picture *p = at(i)) QGuiApplication::clipboard()->setText(QDir::toNativeSeparators(p->path));
}
