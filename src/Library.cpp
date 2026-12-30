#include "Library.h"
#include "Copies.h"
#include "Metadata.h"
#include "Thumbnails.h"
#include "Words.h"
#ifdef Q_OS_WIN
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#undef near
#undef far
#else
#include <cerrno>
#include <cstdio>
#include <fcntl.h>
#include <sys/stat.h>
#endif
#include <QRegularExpression>
#include <QClipboard>
#include <QDesktopServices>
#include <QDir>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QMap>
#include <QMimeData>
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
    struct Known { int id; qint64 modified, bytes, created; bool read; };
    QHash<QString, Known> known; // by path
    std::atomic<bool> stop = false;
    bool whole = true; // all folders, not only one
    bool quiet = false; // nobody asked for it, so its result needs no words
    QSet<QString> had;  // folders inside that are known and need no look, when only changes are read
    bool again = false; // also tries the pictures that could not be read
    // results
    QSet<QString> seen;
    QStringList skipped; // folders that could not be read: what is inside stays as it was
    QStringList folders;
    QSet<QString> dirs; // that are in them
    std::vector<std::pair<int, qint64>> created; // of known pictures, where it differs
};

static bool under(const QString &path, const QString &folder)
{
    return path.size() > folder.size() && path.startsWith(folder) && (folder.endsWith(u'/') || path[folder.size()] == u'/');
}

// The path that something in from has once from is called to. Everything else stays.
static QString placed(const QString &path, const QString &from, const QString &to)
{
    if (path == from) return to;
    if (!under(path, from)) return path;
    return (to.endsWith(u'/') ? to : to + u'/') + path.mid(from.endsWith(u'/') ? from.size() : from.size() + 1);
}

static const QSet<QString> &never()
{
    static const QSet<QString> names = {"@eaDir", "#recycle", "$RECYCLE.BIN", "System Volume Information"};
    return names;
}

static Picture fresh(const QFileInfo &e)
{
    Picture p;
    p.path = e.filePath();
    p.modified = e.lastModified().toMSecsSinceEpoch();
    const QDateTime birth = e.birthTime();
    p.created = birth.isValid() && birth.toMSecsSinceEpoch() > 0 ? birth.toMSecsSinceEpoch() : p.modified;
    p.bytes = e.size();
    return p;
}

Library::Library(const QString &dataFolder, QObject *parent) : QObject(parent), m_data(dataFolder)
{
    QDir().mkpath(dataFolder);
    m_settings = std::make_unique<QSettings>(dataFolder + QStringLiteral("/settings.ini"), QSettings::IniFormat);
    m_mode = m_settings->value("mode", "tiles").toString();
    m_group = m_settings->value("group", "none").toString();
    m_quiet = m_settings->value("quietCopies").toStringList();
    m_sort = m_settings->value("sort", "taken").toString();
    m_ascending = m_settings->value("ascending", false).toBool();
    if (m_collator.locale().language() == QLocale::C) m_collator.setLocale(QLocale(QLocale::English)); // C cannot count
    m_collator.setNumericMode(true); // 2 before 10
    m_collator.setCaseSensitivity(Qt::CaseInsensitive);
    m_theme = m_settings->value("theme", "system").toString();
    m_language = m_settings->value("language", "system").toString();
    Words::the().use(m_language);
    m_wheel = m_settings->value("wheel", "step").toString();
    m_viewerFilm = m_settings->value("viewerFilm", false).toBool();
    m_subfolders = m_settings->value("subfolders", true).toBool();
    m_pictureSize = m_settings->value("pictureSize", "fit").toString();
    m_autoLook = m_settings->value("autoLook", true).toBool();
    m_slides = m_settings->value("slides", true).toBool();
    m_hiddenSections = m_settings->value("hiddenSections").toStringList();
    m_panelWidth = std::clamp(m_settings->value("panelWidth", 232).toDouble(), 180.0, 480.0);
    m_in.gap = std::clamp(m_settings->value("gap", 6).toDouble(), 0.0, 24.0);
    m_in.row = std::clamp(m_settings->value("rowSize", 1).toDouble(), 0.7, 5.0);
    m_in.size = std::clamp(m_settings->value("tileSize", 1).toDouble(), 0.4, 2.4);
    m_in.mode = m_mode == u"squares" ? TileLayout::Squares : m_mode == u"list" ? TileLayout::List : m_mode == u"film" ? TileLayout::Film : TileLayout::Tiles;
    m_start = m_settings->value("start", "all").toString();
    m_last = m_settings->value("last", "all").toString();
    const QStringList flipped = m_settings->value("flipped").toStringList();
    m_flipped = QSet<QString>(flipped.begin(), flipped.end());

    m_soon.setSingleShot(true);
    m_soon.setInterval(400);
    connect(&m_soon, &QTimer::timeout, this, [this] { refresh(); rebuildTrees(); });
    m_rescan.setSingleShot(true);
    m_rescan.setInterval(1500);
    connect(&m_rescan, &QTimer::timeout, this, &Library::lookAtChanges);
    m_regular.setSingleShot(true);
    connect(&m_regular, &QTimer::timeout, this, &Library::rescan);
#ifndef Q_OS_WIN
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this](const QString &f) { m_changed << f; m_rescan.start(); });
#endif
    m_save.setSingleShot(true);
    m_save.setInterval(500);
    connect(&m_save, &QTimer::timeout, this, &Library::saveSettings);

    if (!m_store.open(dataFolder, &m_problem)) return;
    // The program ended while a folder was being renamed. A disk that is not connected leaves it for the next time.
    for (const auto &[from, to] : m_store.openMoves()) {
        if (QFileInfo::exists(from)) m_store.forgetMove(from);
        else if (QFileInfo(to).isDir() && m_store.moveFolder(from, to)) followRename(from, to);
    }
    load();
    if (const QString e = m_store.takeError(); !e.isEmpty()) { // damaged in a part of it: half a library would look like lost albums
        m_problem = e;
        m_all.clear(); m_byPath.clear(); m_byId.clear(); m_roots.clear(); m_albums.clear(); m_inAlbum.clear(); m_starredFolders.clear(); m_sums.clear();
        return;
    }
    // A new library beside the text of an old one: the text is all that is left of its albums, so it is put aside for good.
    if (const QString text = dataFolder + QStringLiteral("/albums.json"); m_store.made() && QFile::exists(text))
        QFile::rename(text, dataFolder + QStringLiteral("/albums-before-%1.json").arg(QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-dd-HHmmss"))));
    refresh();
    rebuildTrees();
    rescan();
}

void Library::load()
{
    m_all = m_store.pictures();
    m_byPath.clear();
    m_byId.clear();
    for (int i = 0; i < int(m_all.size()); ++i) {
        m_byPath.insert(m_all[i].path, i);
        m_byId.insert(m_all[i].id, i);
    }
    m_roots = m_store.roots();
    m_albums = m_store.albums();
    m_inAlbum = m_store.albumPictures();
    m_ownOrder.clear();
    m_names.clear();
    m_starredFolders = m_store.starredFolders();
    m_sums = m_store.sums();
    m_choices = m_store.choices();
}

Library::~Library()
{
    stopCopies();
    m_renamer.waitForFinished();
    m_copyWork.waitForFinished();
    if (m_scan) m_scan->stop = true;
    if (m_guestStop) *m_guestStop = true;
    m_work.waitForFinished();
    m_guestWork.waitForFinished();
    m_mover.waitForFinished();
    m_ask.waitForFinished();
    m_startAsk.waitForFinished();
    if (m_save.isActive()) saveSettings();
}

void Library::saveSettings()
{
    m_settings->setValue("mode", m_mode);
    m_settings->setValue("group", m_group);
    m_settings->setValue("quietCopies", m_quiet);
    m_settings->setValue("sort", m_sort);
    m_settings->setValue("ascending", m_ascending);
    m_settings->setValue("theme", m_theme);
    m_settings->setValue("wheel", m_wheel);
    m_settings->setValue("viewerFilm", m_viewerFilm);
    m_settings->setValue("subfolders", m_subfolders);
    m_settings->setValue("pictureSize", m_pictureSize);
    m_settings->setValue("autoLook", m_autoLook);
    m_settings->setValue("slides", m_slides);
    m_settings->setValue("panelWidth", m_panelWidth);
    m_settings->setValue("hiddenSections", m_hiddenSections);
    m_settings->setValue("gap", m_in.gap);
    m_settings->setValue("tileSize", m_in.size);
    m_settings->setValue("rowSize", m_in.row);
    m_settings->setValue("start", m_start);
    m_settings->setValue("language", m_language);
    m_settings->setValue("last", m_last);
    m_settings->setValue("flipped", QStringList(m_flipped.begin(), m_flipped.end()));
}

bool Library::visible(const Picture &p) const
{
    return p.id > 0 && !p.missing && std::any_of(m_roots.begin(), m_roots.end(), [&](const QString &r) { return under(p.path, r); });
}

const Picture *Library::at(int i) const { return i >= 0 && i < int(m_shown.size()) ? &m_all[m_shown[i]] : nullptr; }

// ---- what is shown

void Library::setScope(const QString &s)
{
    if (s == m_scope) return;
    const QString look = mode();
    m_scope = s;
    m_settled.clear();
    for (const Copy &c : m_copies) if (c.all()) m_settled.insert(c.sum);
    if (s != u"opened" && !s.startsWith(u"duplicates")) { m_last = s; m_save.start(); }
    stopCopies();
    m_anchor = 0;
    clearSelection();
    refresh();
    emit scopeChanged();
    if (look != mode()) emit viewChanged();
    if (s == u"starred") lookForFolders();
    lookForCopies();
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

// Without accents, so "kocka" finds "Kočka".
static QString plain(const QString &text)
{
    if (std::all_of(text.begin(), text.end(), [](QChar c) { return c.unicode() < 128; })) return text;
    QString out = text.normalized(QString::NormalizationForm_D);
    out.removeIf([](QChar c) { return c.category() == QChar::Mark_NonSpacing; });
    return out;
}

static QStringList wordsOf(const QString &text) { return plain(text).simplified().split(u' ', Qt::SkipEmptyParts); }

bool Library::matches(const Picture &p, const QStringList &words) const
{
    if (words.isEmpty()) return true;
    // From the folder of the library on. What is above it, such as /home/anna, would fit every picture.
    const QString *root = nullptr;
    for (const QString &r : m_roots) if (under(p.path, r) && (!root || r.size() < root->size())) root = &r;
    const QString top = root ? *root : p.folder();
    const QString text = plain(p.path.mid(top.lastIndexOf(u'/', top.endsWith(u'/') ? -2 : -1) + 1) + u' ' + p.camera + u' ' + Grouping::searchText(p.taken));
    return std::all_of(words.begin(), words.end(), [&](const QString &w) { return text.contains(w, Qt::CaseInsensitive); });
}

const Album *Library::album(int id) const
{
    const auto it = std::find_if(m_albums.begin(), m_albums.end(), [id](const Album &a) { return a.id == id; });
    return it == m_albums.end() ? nullptr : &*it;
}

Library::Belongs Library::belongs(const QString &scope, int depth) const
{
    if (scope == u"all") return {};
    if (scope == u"starred") return [](const Picture &p) { return p.starred; };
    if (scope.startsWith(u"duplicates"))
        return [this, folder = scope.mid(11)](const Picture &p) { return m_copyOf.contains(p.id) && (folder.isEmpty() || inside(p, folder)); };
    if (scope.startsWith(u"folder:"))
        return [folder = scope.mid(7), inside = m_subfolders](const Picture &p) { return inside ? under(p.path, folder) : p.folder() == folder; };
    const Album *a = scope.startsWith(u"album:") && depth < 8 ? album(scope.mid(6).toInt()) : nullptr;
    if (!a) return [](const Picture &) { return false; };
    if (a->rule) {
        const Belongs within = belongs(a->rule->value("within").toString(), depth + 1);
        return [this, within, filter = Filter(a->rule->value("filter").toMap()), words = wordsOf(a->rule->value("search").toString())](const Picture &p) {
            return filter.passes(p) && (!within || within(p)) && matches(p, words);
        };
    }
    QSet<int> ids;
    for (int x : albumAndInside(a->id)) ids.unite(m_inAlbum.value(x));
    return [ids](const Picture &p) { return ids.contains(p.id); };
}

// ---- albums and folders as tiles

void Library::makeCards()
{
    QVariantList out;
    const QStringList words = wordsOf(m_search);
    const auto fits = [&](const QString &name) { return std::all_of(words.begin(), words.end(), [&, text = plain(name)](const QString &w) { return text.contains(w, Qt::CaseInsensitive); }); };
    const auto add = [&](const QString &key, const QString &kind, const QString &name, int count, int inside, bool starred, bool away) {
        if (!fits(name)) return;
        const int cover = m_covers.value(key);
        out << QVariantMap{{"key", key}, {"kind", kind}, {"name", name}, {"count", count}, {"inside", inside}, {"cover", cover},
                           {"aspect", cover ? m_all[m_byId.value(cover)].aspect() : 1.0}, {"starred", starred}, {"away", away}};
    };
    const auto addAlbum = [&](const Album &a) {
        const QString key = QStringLiteral("album:%1").arg(a.id);
        int count = 0;
        for (const QVariant &row : std::as_const(m_albumTree))
            if (row.toMap().value("id").toInt() == a.id) count = row.toMap().value("count").toInt();
        add(key, a.rule ? QStringLiteral("smart") : QStringLiteral("album"), a.name, count,
            int(std::count_if(m_albums.begin(), m_albums.end(), [&](const Album &b) { return b.parent == a.id; })), a.starred, false);
    };
    if (m_scope == u"albums") {
        for (const Album &a : m_albums) if (!words.isEmpty() || !a.parent) addAlbum(a);
    } else if (!m_filter.active() && m_scope == u"starred") {
        for (const Album &a : m_albums) if (a.starred) addAlbum(a);
        QStringList folders(m_starredFolders.begin(), m_starredFolders.end());
        folders.sort(Qt::CaseInsensitive);
        for (const QString &f : std::as_const(folders)) {
            if (std::none_of(m_roots.begin(), m_roots.end(), [&](const QString &r) { return f == r || under(f, r); })) continue;
            const QString name = f.section(u'/', -1);
            add(QStringLiteral("folder:") + f, QStringLiteral("folder"), name.isEmpty() ? f : name, m_folderCounts.value(f), 0, true, m_away.contains(f));
        }
    } else if (!m_filter.active() && scopeAlbum()) {
        for (const Album &a : m_albums) if (a.parent == scopeAlbum()) addAlbum(a);
    }
    if (out == m_cardRows) return;
    m_cardRows = out;
    m_cards.build(int(out.size()), m_in.width, m_in.size);
    emit cardsChanged();
}

// Asked beside the window: a server that does not answer takes its time.
void Library::lookForFolders()
{
    if (m_starredFolders.isEmpty() || m_ask.isRunning()) return;
    m_ask = QtConcurrent::run([this, ask = m_starredFolders] {
        QSet<QString> gone;
        for (const QString &f : ask) if (!QFileInfo(f).isDir()) gone << f;
        QMetaObject::invokeMethod(this, [this, gone] {
            if (gone == m_away) return;
            m_away = gone;
            makeCards();
        }, Qt::QueuedConnection);
    });
}

QString Library::cover(int id, double pixels) const
{
    const auto it = m_byId.constFind(id);
    if (it == m_byId.cend() || !m_all[*it].width) return {};
    return Thumbnails::url(false, pixels <= 340 ? 320 : pixels <= 700 ? 640 : 1280, m_all[*it].modified, m_all[*it].path);
}

void Library::refresh()
{
    makeCopies();
    const bool guests = m_scope == u"opened";
    const Belongs in = guests ? Belongs() : belongs(m_scope);
    const QStringList words = wordsOf(m_search);
    m_shown.clear();
    for (int i = 0; m_scope != u"albums" && i < int(m_all.size()); ++i) {
        const Picture &p = m_all[i];
        if (guests ? p.id > 0 || p.missing || p.folder() != m_guest : !visible(p)) continue;
        if (in && !in(p)) continue;
        if (m_filter.passes(p) && matches(p, words)) m_shown.push_back(i);
    }
    if (copiesShown()) { // the same files stay together, also when only one of them fits
        QSet<int> groups;
        for (int i : m_shown) groups.insert(m_copyOf.value(m_all[i].id));
        m_shown.clear();
        for (int g : std::as_const(groups)) for (int id : m_copies[g].ids) m_shown.push_back(m_byId.value(id));
    }
    makeCards();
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

static QStringView folderPart(const QString &path) { return QStringView(path).left(std::max<qsizetype>(0, path.lastIndexOf(u'/'))); }
static QStringView lastPart(QStringView path) { return path.mid(path.lastIndexOf(u'/') + 1); }

// Groups go by date, newest first unless the dates themselves ascend, or by folder from A to Z. Inside a group the chosen order holds.
void Library::order()
{
    if (ownOrder()) {
        // Pictures that came later have no place yet and go to the end, the oldest first.
        QHash<int, int> rank;
        for (int id : ownOrderOf(scopeAlbum())) rank.insert(id, int(rank.size()));
        std::sort(m_shown.begin(), m_shown.end(), [&](int a, int b) {
            const Picture &p = m_all[a], &q = m_all[b];
            const int x = rank.value(p.id, INT_MAX), y = rank.value(q.id, INT_MAX);
            return x != y ? x < y : p.taken != q.taken ? p.taken < q.taken : p.path < q.path;
        });
        return place();
    }
    struct Item { qint64 group, key; int name, at; };
    const bool copies = copiesShown();
    const Group g = copies ? Group::None : Grouping::fromName(m_group);
    const bool dates = m_sort == u"taken" || m_sort == u"created" || m_sort == u"modified", kinds = m_sort == u"kind", up = m_ascending, folders = g == Group::Folder, groupsUp = folders || (dates && up);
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
    QHash<QStringView, int> folder; // its place among the shown ones
    m_twins.clear();
    if (folders) {
        for (int i : m_shown) folder.insert(folderPart(m_all[i].path), 0);
        struct F { QCollatorSortKey name; QStringView path; };
        std::vector<F> all;
        for (auto it = folder.keyBegin(); it != folder.keyEnd(); ++it) all.push_back({m_collator.sortKey(lastPart(*it).toString()), *it});
        std::sort(all.begin(), all.end(), [](const F &a, const F &b) { const int c = a.name.compare(b.name); return c ? c < 0 : a.path < b.path; });
        QSet<QString> seen;
        for (size_t i = 0; i < all.size(); ++i) {
            folder[all[i].path] = int(i);
            const QString n = lastPart(all[i].path).toString();
            if (seen.contains(n)) m_twins.insert(n); else seen.insert(n);
        }
    }
    std::vector<Item> items;
    items.reserve(m_shown.size());
    for (int i : m_shown) {
        const Picture &p = m_all[i];
        const qint64 when = moment(p);
        const qint64 key = dates ? when : m_sort == u"added" ? p.id : m_sort == u"size" ? p.bytes : m_sort == u"dimensions" ? qint64(p.width) * p.height
                         : kinds ? suffix.value(p.kind()) : name[i];
        items.push_back({folders ? folder.value(folderPart(p.path)) : Grouping::key(when, g), key, kinds ? name[i] : 0, i});
    }
    std::sort(items.begin(), items.end(), [&](const Item &a, const Item &b) {
        if (a.group != b.group) return groupsUp ? a.group < b.group : a.group > b.group;
        if (a.key != b.key) return up ? a.key < b.key : a.key > b.key;
        if (a.name != b.name) return a.name < b.name;
        return m_all[a.at].path < m_all[b.at].path;
    });
    for (size_t i = 0; i < items.size(); ++i) m_shown[i] = items[i].at;
    if (copies) { // each group where its first one would be, those that stay whole at the end
        std::vector<int> open, whole;
        QSet<int> seen;
        for (int i : m_shown) {
            const int n = m_copyOf.value(m_all[i].id);
            if (seen.contains(n)) continue;
            seen.insert(n);
            for (int id : m_copies[n].ids) (m_settled.contains(m_copies[n].sum) ? whole : open).push_back(m_byId.value(id));
        }
        open.insert(open.end(), whole.begin(), whole.end());
        m_shown = std::move(open);
    }
    place();
}

void Library::place()
{
    m_place.clear();
    m_place.reserve(int(m_shown.size()));
    for (int i = 0; i < int(m_shown.size()); ++i) m_place.insert(m_all[m_shown[i]].id, i);
}

void Library::relayout()
{
    const bool copies = copiesShown();
    const QString m = mode();
    m_in.mode = m == u"squares" ? TileLayout::Squares : m == u"list" ? TileLayout::List : m == u"film" ? TileLayout::Film : TileLayout::Tiles;
    m_in.tall = copies;
    const Group g = ownOrder() || copies ? Group::None : Grouping::fromName(m_group); // dates would tear an own order apart
    std::vector<TileLayout::Item> items;
    items.reserve(m_shown.size());
    QStringView folder;
    qint64 n = 0;
    for (int i : m_shown) {
        if (g == Group::Folder) { // they already stand together
            const QStringView f = folderPart(m_all[i].path);
            if (f != folder) { folder = f; ++n; }
        }
        items.push_back({m_all[i].aspect(), copies ? m_copyOf.value(m_all[i].id) : g == Group::Folder ? n : Grouping::key(moment(m_all[i]), g)});
    }
    m_in.grouped = copies || g != Group::None;
    m_cards.build(film() ? 0 : int(m_cardRows.size()), m_in.width, m_in.size);
    m_in.top = m_cards.bottom > 0 ? m_cards.bottom + 22 - margin() : 0;
    m_folderCopies = film() ? 0 : copiesIn(m_scope.startsWith(u"folder:") && m_search.isEmpty() && !m_filter.active() ? m_scope.mid(7) : QString());
    m_folderCopiesDeep = m_folderCopies && m_subfolders && std::any_of(m_all.begin(), m_all.end(), [&, folder = m_scope.mid(7)](const Picture &p) { return under(p.path, folder) && p.folder() != folder && visible(p); });
    if (m_folderCopies && !m_in.grouped) m_in.top = std::max(0.0, 58 - margin()); // the line that tells of them; beside a title it needs no room
    m_layout.build(items, m_in);
    ++m_revision;
    emit layoutChanged();
}

void Library::setMode(const QString &m)
{
    if (m == m_mode || copiesShown()) return;
    m_mode = m;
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
    if (ownOrder()) setOwnOrder(false);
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
    unwatch();
}

void Library::unwatch(const QString &folder)
{
#ifdef Q_OS_WIN
    std::erase_if(m_trees, [&](const auto &t) { return folder.isEmpty() || t.first == folder || under(t.first, folder); });
#else
    QStringList old = m_watcher.directories();
    if (!folder.isEmpty()) old.removeIf([&](const QString &f) { return f != folder && !under(f, folder); });
    if (!old.isEmpty()) m_watcher.removePaths(old);
#endif
}

// After a scan: of all folders, or of some that join the ones already watched.
void Library::watch(const QStringList &folders, bool whole)
{
#ifdef Q_OS_WIN
    Q_UNUSED(folders) Q_UNUSED(whole)
    std::erase_if(m_trees, [&](const auto &t) { return !m_roots.contains(t.first) || !t.second->alive(); });
    if (!m_autoLook) return;
    for (const QString &root : std::as_const(m_roots)) {
        if (m_trees.contains(root) || !QFileInfo::exists(root)) continue;
        m_trees[root] = std::make_unique<TreeWatch>(root, [this](const QStringList &changed) {
            QMetaObject::invokeMethod(this, [this, changed] {
                if (!m_autoLook) return;
                if (changed.isEmpty()) return rescan();
                for (const QString &f : changed) m_changed << f;
                m_rescan.start();
            }, Qt::QueuedConnection);
        });
    }
#else
    if (whole) unwatch();
    const QStringList watched = m_watcher.directories();
    const QSet<QString> have(watched.begin(), watched.end());
    QStringList more = folders;
    more.removeIf([&](const QString &f) { return have.contains(f); });
    more = more.first(std::clamp<qsizetype>(4000 - watched.size(), 0, more.size()));
    if (m_autoLook && !more.isEmpty()) m_watcher.addPaths(more);
#endif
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
    if (m_scope.startsWith(u"duplicates:")) stopCopies();
    if (m_scope.startsWith(u"folder:") || m_scope.startsWith(u"duplicates:")) { refresh(); emit scopeChanged(); }
    lookForCopies(); // nothing when they are not shown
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
    if (!film()) relayout();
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

void Library::setPanelWidth(double w)
{
    w = std::clamp(std::round(w), 180.0, 480.0);
    if (w == m_panelWidth) return;
    m_panelWidth = w;
    emit panelWidthChanged();
    m_save.start();
}

void Library::hideSection(const QString &name, bool hide)
{
    if (m_hiddenSections.contains(name) == hide) return;
    if (hide) m_hiddenSections << name;
    else m_hiddenSections.removeAll(name);
    rebuildTrees();
    emit hiddenSectionsChanged();
    m_save.start();
}

// The two parts of the panel first, then single albums and folders. What is no longer there is left out.
QVariantList Library::hiddenRows() const
{
    QVariantList out;
    if (m_hiddenSections.contains(u"albums")) out << QVariantMap{{"key", "albums"}, {"name", tr("Albums")}, {"glyph", "album"}};
    if (m_hiddenSections.contains(u"folders")) out << QVariantMap{{"key", "folders"}, {"name", tr("Folders")}, {"glyph", "folder"}};
    for (const QString &k : m_hiddenSections) {
        if (k.startsWith(u"folder:")) {
            const QString f = k.mid(7);
            if (std::any_of(m_roots.begin(), m_roots.end(), [&](const QString &r) { return r == f || under(f, r); })) out << QVariantMap{{"key", k}, {"name", f.section(u'/', -1)}, {"glyph", "folder"}};
        } else if (const Album *a = k.startsWith(u"album:") ? album(k.mid(6).toInt()) : nullptr) {
            out << QVariantMap{{"key", k}, {"name", a->name}, {"glyph", a->rule ? "smart" : "album"}};
        }
    }
    return out;
}

void Library::setSlides(bool on)
{
    if (on == m_slides) return;
    m_slides = on;
    emit slidesChanged();
    m_save.start();
}

QRectF Library::rect(int i, int) const { return i >= 0 && i < int(m_layout.rects().size()) ? m_layout.rects()[i] : QRectF(); }

QVariantMap Library::heading(int i, int) const
{
    if (i < 0 || i >= headingCount()) return {};
    const auto &h = m_layout.headings()[i];
    const Picture *p = at(h.first);
    QString title;
    if (p && copiesShown()) title = p->name();
    else if (p && m_group == u"folder") {
        const QStringView f = folderPart(p->path);
        title = lastPart(f).toString();
        if (m_twins.contains(title)) title = lastPart(f.left(std::max<qsizetype>(0, f.lastIndexOf(u'/')))).toString() + QStringLiteral(" / ") + title; // which of them
    } else if (p) title = Grouping::title(moment(*p), Grouping::fromName(m_group));
    return {{"title", title}, {"pos", h.pos}, {"count", h.count}};
}

QVariantMap Library::info(int i, int) const
{
    const Picture *p = at(i);
    if (!p) return {};
    QString folder = p->folder();
    QString copy; // in a group of the same files: stays or goes
    if (const auto it = m_copyOf.constFind(p->id); copiesShown() && it != m_copyOf.cend()) copy = m_copies[*it].stay.contains(p->id) ? QStringLiteral("stays") : QStringLiteral("goes");
    const QString size = QLocale(Words::the().language()).formattedDataSize(p->bytes, 1, QLocale::DataSizeSIFormat);
    QStringList facts; // of a copy, in its row
    if (!copy.isEmpty()) {
        if (p->width > 0) facts << QStringLiteral("%1 × %2").arg(p->width).arg(p->height);
        facts << size << tr("Date modified") + QStringLiteral(": ") + Grouping::dateTimeText(Grouping::wallClock(p->modified));
    }
    const QString home = QDir::homePath();
    if (folder == home || under(folder, home)) folder = u'~' + folder.mid(home.size());
    return {{"id", p->id}, {"copy", copy}, {"guest", p->id < 0}, {"path", p->path}, {"wholePath", QDir::toNativeSeparators(p->path)}, {"facts", facts.join(QStringLiteral("   ·   "))}, {"name", p->name()}, {"folder", QDir::toNativeSeparators(folder)}, {"aspect", p->aspect()}, {"starred", p->starred},
            {"readable", p->width > 0}, {"camera", p->camera}, {"when", Grouping::dateTimeText(p->taken)}, {"moment", Grouping::dateTimeText(moment(*p))}, {"fromFile", p->takenFromFile},
            {"size", size}, {"width", p->width}, {"height", p->height}};
}

int Library::indexOf(int id, int) const { return m_place.value(id, -1); }

QString Library::thumb(int i, double pixels, int) const
{
    const Picture *p = at(i);
    if (!p || !p->width) return {};
    const int px = pixels <= 340 ? 320 : pixels <= 700 ? 640 : 1280;
    return Thumbnails::url(false, px, p->modified, p->path);
}

QString Library::full(int i, int pixels, int) const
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
    makeCopies();
    const QVariantList oldRows = m_albumRows, oldTree = m_albumTree, oldFolders = m_folderRows;
    m_total = m_starred = m_guestCount = 0;
    QSet<int> alive;
    std::vector<int> living; // positions of the same
    QHash<QString, int> newest;
    const auto offer = [&](const QString &key, int i) {
        if (!m_all[i].width) return; // cannot be read, so there is nothing to show
        const auto it = newest.constFind(key);
        if (it == newest.cend() || std::pair(m_all[*it].taken, m_all[*it].id) < std::pair(m_all[i].taken, m_all[i].id)) newest.insert(key, i);
    };
    QHash<QString, int> inFolder;
    for (int i = 0; i < int(m_all.size()); ++i) {
        const Picture &p = m_all[i];
        if (p.id < 0 && !p.missing && p.folder() == m_guest) ++m_guestCount;
        if (!visible(p)) continue;
        ++m_total;
        m_starred += p.starred;
        alive.insert(p.id);
        living.push_back(i);
        ++inFolder[p.folder()];
        for (const QString &f : std::as_const(m_starredFolders)) if (under(p.path, f)) offer(QStringLiteral("folder:") + f, i);
    }

    m_albumRows.clear();
    m_albumTree.clear();
    std::function<void(int, int, bool)> albums = [&](int parent, int depth, bool seen) {
        for (const Album &a : m_albums) {
            if (a.parent != parent) continue;
            QSet<int> in;
            const auto all = albumAndInside(a.id);
            const QString key = QStringLiteral("album:%1").arg(a.id);
            if (a.rule) {
                const Belongs belongsTo = belongs(key);
                for (int i : living) if (belongsTo(m_all[i])) in.insert(m_all[i].id);
            } else {
                for (int x : all) in.unite(m_inAlbum.value(x));
                in.intersect(alive);
            }
            int cover = in.contains(a.cover) ? a.cover : 0;
            if (!cover && a.ownOrder) {
                const auto &order = ownOrderOf(a.id);
                if (const auto it = std::find_if(order.begin(), order.end(), [&](int id) { return in.contains(id) && m_all[m_byId.value(id)].width; }); it != order.end()) cover = *it;
            }
            if (cover) newest.insert(key, m_byId.value(cover));
            else for (int id : std::as_const(in)) offer(key, m_byId.value(id));
            const bool open = !m_flipped.contains(key); // albums start open
            const QVariantMap row{{"key", key}, {"id", a.id}, {"name", a.name}, {"count", in.size()}, {"depth", depth}, {"kids", std::any_of(m_albums.begin(), m_albums.end(), [&](const Album &b) { return b.parent == a.id && !m_hiddenSections.contains(QStringLiteral("album:%1").arg(b.id)); })}, {"open", open}, {"smart", a.rule.has_value()}};
            m_albumTree << row;
            const bool shown = seen && !m_hiddenSections.contains(key);
            if (shown) m_albumRows << row;
            albums(a.id, depth + 1, shown && open);
        }
    };
    albums(0, 0, true);

    m_folderRows.clear();
    m_folderCounts.clear();
    for (const QString &root : std::as_const(m_roots)) {
        QHash<QString, int> sum;
        QHash<QString, QSet<QString>> kids;
        for (auto it = inFolder.cbegin(); it != inFolder.cend(); ++it) {
            QString f = it.key();
            if (f != root && !under(f, root)) continue;
            for (;; f = folderOf(f)) {
                sum[f] += it.value();
                if (f == root || f.isEmpty()) break;
                kids[folderOf(f)].insert(f);
            }
        }
        for (const QString &f : std::as_const(m_starredFolders))
            if (sum.contains(f)) m_folderCounts.insert(f, m_subfolders ? sum.value(f) : inFolder.value(f));
        std::function<void(const QString &, int)> folders = [&](const QString &f, int depth) {
            if (m_hiddenSections.contains(QStringLiteral("folder:") + f)) return;
            QStringList inside(kids[f].begin(), kids[f].end());
            inside.removeIf([&](const QString &k) { return m_hiddenSections.contains(QStringLiteral("folder:") + k); });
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
    m_covers.clear();
    for (auto it = newest.cbegin(); it != newest.cend(); ++it) m_covers.insert(it.key(), m_all[*it].id);
    const auto before = m_cardRows.size();
    makeCards();
    if (before != m_cardRows.size()) relayout();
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

// Tells when something could not be written. What is seen then stays as it is on the disk.
bool Library::saved(bool ok)
{
    const QString why = m_store.takeError();
    if (!ok) emit failed(tr("The change could not be saved") + (why.isEmpty() ? QString() : QStringLiteral(": ") + why));
    return ok;
}

void Library::readAlbums()
{
    auto albums = m_store.albums();
    if (m_store.takeError().isEmpty()) m_albums = std::move(albums);
}

void Library::albumsEdited()
{
    readAlbums();
    rebuildTrees();
    exportAlbums();
}

int Library::createAlbum(const QString &name, int parent)
{
    const QString n = name.trimmed();
    if (n.isEmpty()) return 0;
    const int id = m_store.addAlbum(n, parent);
    if (!saved(id > 0)) return 0;
    if (parent) m_flipped.remove(QStringLiteral("album:%1").arg(parent));
    albumsEdited();
    return id;
}

void Library::renameAlbum(int id, const QString &name)
{
    if (name.trimmed().isEmpty()) return;
    if (!saved(m_store.renameAlbum(id, name.trimmed()))) return;
    albumsEdited();
}

void Library::deleteAlbum(int id)
{
    const auto gone = albumAndInside(id);
    if (!saved(m_store.deleteAlbums(gone))) return;
    for (int a : gone) { m_inAlbum.remove(a); m_ownOrder.remove(a); m_hiddenSections.removeAll(QStringLiteral("album:%1").arg(a)); }
    emit hiddenSectionsChanged();
    m_save.start();
    readAlbums();
    if (m_scope.startsWith(u"album:") && std::find(gone.begin(), gone.end(), m_scope.mid(6).toInt()) != gone.end()) setScope(QStringLiteral("all"));
    rebuildTrees();
    exportAlbums();
}

// -1 is the selection, less than that a picture that is not there any more
std::vector<int> Library::chosen(int index) const
{
    if (index < -1) return {};
    if (index >= 0) {
        const Picture *p = at(index);
        return p && p->id > 0 ? std::vector<int>{p->id} : std::vector<int>{};
    }
    std::vector<int> ids(m_selection.begin(), m_selection.end());
    std::erase_if(ids, [](int id) { return id < 0; }); // what is not in the library has no stars and albums
    return ids;
}

void Library::addToAlbum(int album, int index)
{
    setInAlbum(album, chosen(index));
}

void Library::addIds(int album, const QVariantList &ids)
{
    std::vector<int> v;
    for (const QVariant &i : ids) if (i.toInt() > 0) v.push_back(i.toInt());
    setInAlbum(album, v);
}

void Library::setInAlbum(int album, const std::vector<int> &ids)
{
    const Album *a = this->album(album);
    if (ids.empty() || !a || a->rule) return; // a smart album fills itself
    if (!saved(m_store.setInAlbums({album}, ids, true))) return;
    for (int id : ids) m_inAlbum[album].insert(id);
    if (m_scope.startsWith(u"album:")) refresh();
    rebuildTrees();
    exportAlbums();
}

void Library::removeFromAlbum(int album, int index)
{
    // The view of an album also shows the albums inside it, so the picture has to leave those too.
    const auto ids = chosen(index);
    const auto all = albumAndInside(album);
    if (ids.empty() || !saved(m_store.setInAlbums(all, ids, false))) return;
    for (int a : all)
        for (int id : ids) m_inAlbum[a].remove(id);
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
    if (!saved(m_store.setStarred(ids, on))) return;
    for (int id : ids) m_all[m_byId.value(id)].starred = on;
    if (m_scope == u"starred" || scopeSmart()) refresh();
    else { ++m_revision; emit layoutChanged(); }
    rebuildTrees();
    exportAlbums();
}

QVariantMap Library::place(const QString &key) const
{
    QVariantMap out{{"key", key}, {"hidden", m_hiddenSections.contains(key)}};
    if (key.startsWith(u"folder:")) {
        const QString f = key.mid(7);
        out.insert({{"path", f}, {"name", f.section(u'/', -1)}, {"starred", m_starredFolders.contains(f)}, {"root", m_roots.contains(f)}});
    } else if (const Album *a = album(key.mid(6).toInt())) {
        out.insert({{"id", a->id}, {"name", a->name}, {"starred", a->starred}, {"cover", a->cover}, {"smart", a->rule.has_value()}});
        if (a->rule) out.insert("rule", *a->rule);
    }
    return out;
}

void Library::starPlace(const QString &key)
{
    const bool on = !place(key).value("starred").toBool();
    if (key.startsWith(u"folder:")) {
        const QString f = key.mid(7);
        if (!saved(m_store.setFolderStarred(f, on))) return;
        if (on) m_starredFolders.insert(f);
        else m_starredFolders.remove(f);
        rebuildTrees();
        exportAlbums();
    } else {
        if (!saved(m_store.setAlbumStarred(key.mid(6).toInt(), on))) return;
        albumsEdited();
    }
}

void Library::setCover(int album, int index)
{
    const Picture *p = at(index);
    if (index >= 0 && (!p || p->id < 0)) return;
    if (!saved(m_store.setCover(album, p ? p->id : 0))) return;
    albumsEdited();
}

void Library::unfold(int id)
{
    const auto hidden = m_hiddenSections.size();
    for (const Album *a = album(id); a; a = album(a->parent)) {
        m_hiddenSections.removeAll(QStringLiteral("album:%1").arg(a->id));
        if (a->parent) m_flipped.remove(QStringLiteral("album:%1").arg(a->parent));
    }
    rebuildTrees();
    if (m_hiddenSections.size() != hidden) emit hiddenSectionsChanged();
    m_save.start();
}

// ---- smart albums

QVariantMap Library::currentRule() const
{
    QVariantMap filter; // all fields, as the Mac version needs them
    for (const char *f : {"from", "to", "minSize", "maxSize", "minMp", "maxMp", "kind", "camera", "shape"}) filter.insert(QLatin1String(f), m_fields.value(QLatin1String(f)).toString());
    filter.insert(QStringLiteral("starred"), m_fields.value("starred").toBool());
    return {{"filter", filter}, {"search", m_search.trimmed()}, {"within", m_scope == u"albums" || m_scope == u"opened" ? QStringLiteral("all") : m_scope}};
}

int Library::createSmartAlbum(const QString &name, const QVariantMap &rule)
{
    if (name.trimmed().isEmpty()) return 0;
    const int id = m_store.addAlbum(name.trimmed(), 0, &rule);
    if (!saved(id > 0)) return 0;
    albumsEdited();
    return id;
}

void Library::setRule(int id, QVariantMap rule)
{
    const Album *a = album(id);
    if (!a || !a->rule) return;
    // An album cannot search in itself, also not through others.
    const QString self = QStringLiteral("album:%1").arg(id);
    QString at = rule.value("within").toString();
    for (QSet<QString> seen; at.startsWith(u"album:") && !seen.contains(at) && at != self;) {
        seen.insert(at);
        const Album *b = album(at.mid(6).toInt());
        at = b && b->rule ? b->rule->value("within").toString() : QString();
    }
    if (at.startsWith(u"album:")) rule["within"] = a->rule->value("within");
    if (!saved(m_store.setRule(id, rule))) return;
    albumsEdited();
    refresh();
}

// ---- own order of an album

const std::vector<int> &Library::ownOrderOf(int album)
{
    auto it = m_ownOrder.find(album);
    if (it == m_ownOrder.end()) it = m_ownOrder.insert(album, m_store.order(album));
    return *it;
}

void Library::saveOrder(int album, std::vector<int> ids)
{
    if (!saved(m_store.setOrder(album, ids))) return;
    m_ownOrder.insert(album, std::move(ids));
    albumsEdited();
}

// The first time it starts from the order that is seen. Later it brings the last own order back.
void Library::setOwnOrder(bool on)
{
    const int a = scopeAlbum();
    if (!a || on == ownOrder()) return;
    if (on && ownOrderOf(a).empty()) saveOrder(a, wholeOrder());
    else { if (!saved(m_store.setOwnOrder(a, on))) return; albumsEdited(); }
    order();
    relayout();
    emit scopeChanged(); // back to the start
}

// The whole album in the order that is on, also what a search hides now.
std::vector<int> Library::wholeOrder()
{
    const std::vector<int> kept = m_shown;
    const Belongs in = belongs(m_scope);
    m_shown.clear();
    for (int i = 0; i < int(m_all.size()); ++i)
        if (visible(m_all[i]) && (!in || in(m_all[i]))) m_shown.push_back(i);
    order();
    std::vector<int> ids;
    for (int i : m_shown) ids.push_back(m_all[i].id);
    m_shown = kept;
    place();
    // Pictures that are away now, in the Trash or on a disk that is not connected, keep their place behind the one before them.
    QHash<int, std::vector<int>> behind;
    int last = 0;
    for (int id : ownOrderOf(scopeAlbum())) {
        const auto it = m_byId.constFind(id);
        if (it == m_byId.cend()) continue;
        if (visible(m_all[*it])) last = id; else behind[last].push_back(id);
    }
    if (behind.isEmpty()) return ids;
    std::vector<int> whole = behind.value(0);
    for (int id : ids) {
        whole.push_back(id);
        const auto more = behind.value(id);
        whole.insert(whole.end(), more.begin(), more.end());
    }
    return whole;
}

QVariantList Library::dragIds(int index) const
{
    QVariantList out;
    for (int id : chosen(index)) out << id;
    return out;
}

int Library::nearest(double x, double y) const
{
    const auto [first, last] = m_layout.visible(y - 12, y + 12);
    int best = -1;
    double far = 1e18;
    for (int i = first; i <= last; ++i) {
        const QRectF &r = m_layout.rects()[i];
        const double d = r.contains(x, y) ? -1 : std::hypot(r.center().x() - x, r.center().y() - y);
        if (d < far) { far = d; best = i; }
    }
    return best;
}

void Library::moveTo(const QVariantList &list, int index, bool after)
{
    const Picture *target = at(index);
    if (!scopeAlbum() || !target) return;
    QSet<int> ids;
    for (const QVariant &i : list) ids.insert(i.toInt());
    const int to = target->id;
    const std::vector<int> whole = wholeOrder();
    std::vector<int> moved, rest;
    size_t at = 0;
    for (int id : whole) {
        if (id == to && !after) at = rest.size();
        (ids.contains(id) ? moved : rest).push_back(id);
        if (id == to && after) at = rest.size(); // a target that moves too stands for its place among those that stay
    }
    if (moved.empty()) return;
    rest.insert(rest.begin() + at, moved.begin(), moved.end());
    if (rest == whole && ownOrder()) return;
    saveOrder(scopeAlbum(), std::move(rest));
    order();
    relayout();
}

void Library::setLanguage(const QString &l)
{
    if (l == m_language) return;
    m_language = l;
    Words::the().use(l);
    relayout(); // the dates over the groups
    emit languageChanged();
    m_save.start();
}
QStringList Library::languages() const { return Words::codes(); }
QString Library::languageName(const QString &code) const { return Words::nameOf(code); }

// ---- the start

void Library::setStart(const QString &s)
{
    if (s == m_start) return;
    m_start = s;
    emit startChanged();
    m_save.start();
}

void Library::goToStart()
{
    const bool chosenOne = m_start != u"last";
    const QString to = chosenOne ? m_start : m_last;
    if (to == u"all" || !m_problem.isEmpty()) return;
    if (to.startsWith(u"album:")) {
        // An album that was open last and is deleted now needs no words.
        if (!album(to.mid(6).toInt())) { if (chosenOne) emit failed(tr("The album chosen to show at launch no longer exists")); return; }
    } else if (to.startsWith(u"folder:")) {
        const QString f = to.mid(7), name = f.section(u'/', -1);
        if (std::none_of(m_roots.begin(), m_roots.end(), [&](const QString &r) { return f == r || under(f, r); })) {
            if (chosenOne) emit failed(tr("%1 is not in the library any more").arg(name));
            return;
        }
        // A disk that does not answer must not hold the window back.
        m_startAsk = QtConcurrent::run([this, f, to, name] {
            if (QFileInfo(f).isDir()) return;
            QMetaObject::invokeMethod(this, [this, to, name] {
                if (m_scope != to) return;
                setScope(QStringLiteral("all"));
                m_last = to; // its disk may be back at the next start
                emit failed(tr("%1 is not connected").arg(name));
            }, Qt::QueuedConnection);
        });
    } else if (to != u"starred" && to != u"albums") return;
    setScope(to);
}

// The index can be rebuilt from the files, the albums cannot. So they are also kept as readable text.
void Library::exportAlbums()
{
    if (!m_problem.isEmpty()) return;
    std::function<QJsonArray(int)> tree = [&](int parent) {
        QJsonArray out;
        for (const Album &a : m_albums) {
            if (a.parent != parent) continue;
            const auto pathsOf = [&](const auto &ids) { QStringList l; for (int id : ids) if (m_byId.contains(id)) l << m_all[m_byId.value(id)].path; return l; };
            QStringList paths = pathsOf(m_inAlbum.value(a.id));
            paths.sort();
            QJsonObject o{{"name", a.name}, {"pictures", QJsonArray::fromStringList(paths)}, {"albums", tree(a.id)}};
            if (a.starred) o["starred"] = true;
            if (m_byId.contains(a.cover)) o["cover"] = m_all[m_byId.value(a.cover)].path;
            if (a.ownOrder) o["order"] = QJsonArray::fromStringList(pathsOf(ownOrderOf(a.id)));
            if (a.rule) o["rule"] = QJsonObject::fromVariantMap(*a.rule);
            out << o;
        }
        return out;
    };
    QStringList folders(m_starredFolders.begin(), m_starredFolders.end());
    folders.sort();
    QStringList stars;
    for (const Picture &p : m_all) if (p.starred && p.id > 0) stars << p.path;
    stars.sort();
    const QString text = m_data + QStringLiteral("/albums.json");
    // The first change of a day leaves the last state of the day before beside it, ten of them.
    if (const QFileInfo old(text); old.exists() && old.lastModified().date() != QDate::currentDate()) {
        QFile::copy(text, m_data + QStringLiteral("/albums-%1.json").arg(old.lastModified().date().toString(Qt::ISODate)));
        QStringList kept = QDir(m_data).entryList({QStringLiteral("albums-20*.json")}, QDir::Files, QDir::Name);
        while (kept.size() > 10) QFile::remove(m_data + u'/' + kept.takeFirst());
    }
    QSaveFile f(text);
    if (f.open(QIODevice::WriteOnly)) {
        f.write(QJsonDocument(QJsonObject{{"version", 1}, {"albums", tree(0)}, {"starredFolders", QJsonArray::fromStringList(folders)}, {"starredPictures", QJsonArray::fromStringList(stars)}}).toJson());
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
        hideSection(QStringLiteral("folders"), false);
        hideSection(QStringLiteral("folder:") + path, false);
        if (!saved(m_store.setRoot(path, true))) return;
        m_roots << path;
        std::sort(m_roots.begin(), m_roots.end(), [](const QString &a, const QString &b) { return a.compare(b, Qt::CaseInsensitive) < 0; });
        refresh();
        rebuildTrees();
    }
    rescan();
}

void Library::removeFolder(const QString &path)
{
    if (!saved(m_store.setRoot(path, false))) return;
    m_roots.removeAll(path);
    if (m_scope.startsWith(u"folder:") && (m_scope.mid(7) == path || under(m_scope.mid(7), path))) setScope(QStringLiteral("all"));
    refresh();
    rebuildTrees();
}

// ---- a new name for a folder

static bool goodName(const QString &n)
{
    if (n.startsWith(u'.') || n.contains(u'/') || n.contains(QChar(0)) || never().contains(n) || n.endsWith(u".photoslibrary")) return false; // a scan leaves these out
#ifdef Q_OS_WIN
    static const QRegularExpression bad(QStringLiteral("[\\\\:*?\"<>|\\x01-\\x1f]|\\.$|^(con|prn|aux|nul|com\\d|lpt\\d)(\\..*)?$"), QRegularExpression::CaseInsensitiveOption);
    if (n.contains(bad)) return false;
#endif
    return true;
}

// Empty when it worked. "there" when something has that name. Never writes over anything, also not over an empty folder.
static QString moveOnDisk(const QString &from, const QString &to)
{
#ifdef Q_OS_WIN
    const std::wstring a = QDir::toNativeSeparators(from).toStdWString(), b = QDir::toNativeSeparators(to).toStdWString();
    DWORD e = 0;
    for (int i = 0; i < 15; ++i) { // a picture that is being read holds it for a moment
        if (MoveFileExW(a.c_str(), b.c_str(), 0)) return {};
        e = GetLastError();
        if (e == ERROR_ALREADY_EXISTS || e == ERROR_FILE_EXISTS) return QStringLiteral("there");
        if (e != ERROR_ACCESS_DENIED && e != ERROR_SHARING_VIOLATION) break;
        if (QFileInfo::exists(to)) return QStringLiteral("there");
        Sleep(200);
    }
    return qt_error_string(int(e));
#else
    const QByteArray a = QFile::encodeName(from), b = QFile::encodeName(to);
    struct stat x, y;
    const auto same = [&] { return !lstat(a, &x) && !lstat(b, &y) && x.st_dev == y.st_dev && x.st_ino == y.st_ino; }; // only capitals differ
#ifdef Q_OS_LINUX
    if (!renameat2(AT_FDCWD, a, AT_FDCWD, b, RENAME_NOREPLACE)) return {};
    if (errno == EEXIST && !same()) return QStringLiteral("there");
    if (errno != EEXIST && errno != EINVAL && errno != ENOSYS) return qt_error_string(errno);
#endif
    if (!lstat(b, &y) && !same()) return QStringLiteral("there");
    return rename(a, b) ? qt_error_string(errno) : QString();
#endif
}

void Library::unfoldFolder(const QString &path)
{
    const auto hidden = m_hiddenSections.size();
    for (const QString &r : std::as_const(m_roots)) {
        if (path != r && !under(path, r)) continue;
        for (QString up = path;; up = folderOf(up)) {
            m_hiddenSections.removeAll(QStringLiteral("folder:") + up);
            if (up != path) m_flipped.insert(QStringLiteral("folder:") + up);
            if (up == r) break;
        }
    }
    rebuildTrees();
    if (m_hiddenSections.size() != hidden) emit hiddenSectionsChanged();
    m_save.start();
}

void Library::renameFolder(const QString &path, const QString &name)
{
    const QString n = name.trimmed(), up = folderOf(path);
    if (n.isEmpty() || !m_rename.first.isEmpty() || path.section(u'/', -1) == n) return;
    if (std::none_of(m_roots.begin(), m_roots.end(), [&](const QString &r) { return r == path || under(path, r); })) return;
    if (up == path || path.section(u'/', -1).isEmpty() || !goodName(n)) { emit failed(tr("A folder cannot be named “%1”").arg(n)); return; }
    beginMove(path, up.endsWith(u'/') ? up + n : up + u'/' + n, false);
}

void Library::relocateFolder(const QString &path, const QUrl &url)
{
    const QString to = QDir(url.isLocalFile() ? url.toLocalFile() : url.toString()).absolutePath();
    if (!m_roots.contains(path) || !m_rename.first.isEmpty() || to == path || !QFileInfo(to).isDir()) return;
    if (under(to, path) || under(path, to)) { emit failed(tr("The new place cannot be inside the old one or around it")); return; }
    beginMove(path, to, true);
}

void Library::beginMove(const QString &from, const QString &to, bool elsewhere)
{
    if (m_moving) { emit failed(tr("Files are being moved. Try again in a moment.")); return; }
    m_rename = {from, to};
    m_elsewhere = elsewhere;
    // What a scan already found comes with the old paths, so the scan ends first.
    if (m_scanning) { m_again = m_again || m_scan->whole; m_scan->stop = true; } else startRename();
}

void Library::startRename()
{
    const auto [from, to] = m_rename;
    if (!m_elsewhere && !saved(m_store.startMove(from, to))) { m_rename = {}; if (std::exchange(m_again, false)) rescan(); return; }
    m_soon.stop();
    stopCopies(); // Windows does not rename a folder with an open file in it
    if (m_guestStop && (m_guest == from || under(m_guest, from))) *m_guestStop = true;
    unwatch(from);
    std::vector<Moved> files;
    std::vector<qint64> sizes;
    for (const Picture &p : m_all) if (under(p.path, from)) { files.push_back({p.path, placed(p.path, from, to), p.modified}); sizes.push_back(p.bytes); }
    m_renamer = QtConcurrent::run([this, from, to, elsewhere = m_elsewhere, files = std::move(files), sizes = std::move(sizes), copies = m_copyWork]() mutable {
        copies.waitForFinished();
        QString problem;
        if (!elsewhere) problem = moveOnDisk(from, to);
        else { // one picture of the same size at its place tells the right folder from a wrong one
            bool known = files.empty();
            for (size_t i = 0; i < files.size() && !known; ++i) { const QFileInfo f(files[i].to); known = f.isFile() && f.size() == sizes[i]; }
            if (!known) problem = QStringLiteral("other");
        }
        if (problem.isEmpty() && onMoved) onMoved(files);
        QMetaObject::invokeMethod(this, [this, from, to, problem] { finishRename(from, to, problem); }, Qt::QueuedConnection);
    });
}

void Library::finishRename(const QString &from, const QString &to, const QString &problem)
{
    m_rename = {};
    const bool elsewhere = std::exchange(m_elsewhere, false);
    const QString name = to.section(u'/', -1);
    bool done = false;
    if (elsewhere && !problem.isEmpty()) emit failed(tr("None of the pictures of “%1” are in that folder").arg(QDir(from).isRoot() ? from : from.section(u'/', -1)));
    else if (!problem.isEmpty()) {
        m_store.forgetMove(from);
        m_store.takeError();
        emit failed(problem == u"there" ? tr("“%1” is already there").arg(name) : tr("The folder could not be renamed") + QStringLiteral(": ") + problem);
    } else if (!m_store.moveFolder(from, to)) {
        saved(false);
        if (!elsewhere && moveOnDisk(to, from).isEmpty()) m_store.forgetMove(from); // else the next start puts it right
        m_store.takeError();
    } else {
        done = true;
        reload([&](QString p) { return placed(p, from, to); });
        const bool shown = m_scope == u"folder:" + from || under(m_scope, u"folder:" + from);
        followRename(from, to);
        refresh();
        rebuildTrees();
        exportAlbums();
        m_save.start();
        emit startChanged();
        emit hiddenSectionsChanged();
        if (shown) emit scopeChanged();
        if (elsewhere) emit folderRelocated(to); else emit folderRenamed(name);
    }
    if (std::exchange(m_again, false)) rescan();
    else startScan({done ? to : from}, false, true); // watches the folders again
}

// What is remembered beside the index
void Library::followRename(const QString &from, const QString &to)
{
    const auto moved = [&](const QString &p) { return placed(p, from, to); };
    const auto place = [&](const QString &k) { return k.startsWith(u"folder:") ? QStringLiteral("folder:") + moved(k.mid(7)) : k.startsWith(u"duplicates:") ? QStringLiteral("duplicates:") + moved(k.mid(11)) : k; };
    QSet<QString> flipped, away;
    for (const QString &k : std::as_const(m_flipped)) flipped << place(k);
    for (const QString &k : std::as_const(m_away)) away << moved(k);
    m_flipped = flipped;
    m_away = away;
    for (QString &k : m_hiddenSections) k = place(k);
    for (QString &q : m_quiet) q = q.startsWith(u'=') ? u'=' + moved(q.mid(1)) : moved(q);
    m_start = place(m_start);
    m_last = place(m_last);
    m_scope = place(m_scope);
    if (!m_guest.isEmpty()) m_guest = moved(m_guest);
    for (auto &files : m_undo) for (Gone &g : files) { g.path = moved(g.path); g.keep = moved(g.keep); }
    for (Gone &g : m_refused) { g.path = moved(g.path); g.keep = moved(g.keep); }
    m_save.start();
}

void Library::rescan()
{
    if (!m_rename.first.isEmpty()) { m_again = true; return; }
    if (m_scanning) {
        m_again = true;
        return;
    }
    m_changed.clear();
    if (!m_roots.isEmpty()) startScan(m_roots, true);
}

// Only the folders that the system told of. What is inside of them is read when it was not there before.
void Library::lookAtChanges()
{
    if (m_scanning || !m_rename.first.isEmpty()) return; // looked at when that is done
    QStringList folders;
    for (const QString &f : std::exchange(m_changed, {}))
        if (std::any_of(m_roots.begin(), m_roots.end(), [&](const QString &r) { return r == f || under(f, r); })) folders << f;
    if (!folders.isEmpty()) startScan(folders, false, true, true);
}

void Library::scanFolder(const QString &path)
{
    if (std::none_of(m_roots.begin(), m_roots.end(), [&](const QString &r) { return r == path || under(path, r); })) return;
    if (!m_rename.first.isEmpty()) return; // all are read after it
    if (!m_scanning) return startScan({path}, false);
    if (!m_toScan.contains(path)) m_toScan << path;
}

void Library::startScan(const QStringList &folders, bool whole, bool quiet, bool changes)
{
    auto scan = std::make_shared<Scan>();
    scan->roots = folders;
    scan->whole = whole;
    scan->quiet = quiet;
    if (changes) {
        for (const Picture &p : m_all) {
            if (p.id < 0 || p.missing) continue;
            for (QString f = p.folder(); !scan->had.contains(f); f = folderOf(f)) scan->had.insert(f); // ends at the top, which is its own folder
        }
    }
    scan->again = whole ? !std::exchange(m_triedAgain, true) : !changes;
    m_fresh = 0;
    for (const Picture &p : m_all)
        if (p.id > 0) scan->known.insert(p.path, {p.id, p.modified, p.bytes, p.created, p.width > 0});
    m_scan = scan;
    ++m_serial;
    if (whole) { // one folder says nothing about the time that all take
        m_regular.stop();
        m_scanTime.start();
    }
    m_scanning = true;
    m_scanned = 0;
    emit scanChanged();

    m_work = QtConcurrent::run([this, scan] {
        const QStringList &suffixes = Metadata::suffixes();
        std::vector<Picture> batch;
        auto send = [&] {
            if (batch.empty() || scan->stop) return;
            QtConcurrent::blockingMap(batch, Metadata::read);
            // A file that did not open now says nothing about the picture: what is known of it stays, and a new one is tried again.
            std::erase_if(batch, [&](const Picture &p) { const auto it = scan->known.constFind(p.path); return !p.width && it != scan->known.cend() && (p.shut || (!it->read && it->modified == p.modified && it->bytes == p.bytes)); });
            for (Picture &p : batch) if (p.shut) p.modified = 0;
            if (batch.empty()) return;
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
                    if (!never().contains(e.fileName()) && !e.fileName().endsWith(u".photoslibrary") && !e.isJunction()) {
                        scan->dirs.insert(e.filePath());
                        if (!scan->had.contains(e.filePath())) todo << e.filePath();
                    }
                    continue;
                }
                if (!suffixes.contains(e.suffix().toLower())) continue;
                Picture p = fresh(e);
                scan->seen.insert(p.path);
                const auto it = scan->known.constFind(p.path);
                if (it != scan->known.cend() && it->modified == p.modified && it->bytes == p.bytes && (it->read || !scan->again)) {
                    if (it->created != p.created) scan->created.push_back({it->id, p.created});
                    continue;
                }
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
    if (!m_store.save(batch)) {
        const QString why = m_store.takeError();
        if (why != m_told) emit failed(tr("The change could not be saved") + QStringLiteral(": ") + why); // once, not for each batch of a scan
        m_told = why;
        return;
    }
    m_told.clear();
    for (Picture &p : batch) {
        if (!p.id) continue;
        p.seen = m_serial;
        const auto it = m_byPath.constFind(p.path);
        if (it != m_byPath.cend()) {
            m_all[*it] = std::move(p);
        } else {
            m_byPath.insert(p.path, int(m_all.size()));
            m_byId.insert(p.id, int(m_all.size()));
            m_young.insert(p.id, {m_serial, QDateTime::currentMSecsSinceEpoch()});
            m_all.push_back(std::move(p));
            ++m_fresh;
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
        // 1: the scan listed the folder, -1: it is not there any more, 0: nobody knows, as with a disk that is not connected.
        const QSet<QString> listed(scan->folders.begin(), scan->folders.end());
        QHash<QString, int> states;
        const std::function<int(const QString &)> state = [&](const QString &f) {
            if (listed.contains(f)) return 1;
            if (const auto it = states.constFind(f); it != states.cend()) return *it;
            const QString up = folderOf(f);
            const int s = up == f || up.isEmpty() ? 0 : state(up), mine = s == 1 ? (scan->dirs.contains(f) ? 0 : -1) : s;
            states.insert(f, mine);
            return mine;
        };
        for (Picture &p : m_all) {
            if (p.id < 0 || m_touched.contains(p.path)) continue;
            const int s = state(p.folder());
            if (!s) continue;
            const bool missing = s < 0 || !scan->seen.contains(p.path);
            if (!missing) p.seen = m_serial;
            if (missing == p.missing) continue;
            p.missing = missing;
            (missing ? gone : back).push_back(p.id);
        }
        // Only marked, not removed: when the file comes back, its star and albums come back with it.
        // When it cannot be written, the next scan finds the same again, so it needs no words.
        if (!gone.empty()) m_store.setMissing(gone, true);
        if (!back.empty()) m_store.setMissing(back, false);
        watch(scan->folders, scan->whole);
        m_fresh += int(back.size());
        if (!scan->created.empty()) m_store.setCreated(scan->created);
        m_store.takeError();
        for (const auto &[id, time] : scan->created) m_all[m_byId.value(id)].created = time;
        m_fresh -= followMoves([&](const QString &f) { return state(f) < 0 || (!state(f) && !QFileInfo::exists(f)); });
        m_listed = int(scan->folders.size());
        if (!gone.empty() || !back.empty() || m_scanned || !scan->created.empty()) {
            refresh();
            rebuildTrees();
        }
    }
    m_scanning = false;
    for (const QString &p : std::exchange(m_touched, {})) m_changed << folderOf(p);
    m_scan.reset();
    emit scanChanged();
    if (!scan->whole && !scan->quiet && !scan->stop) emit folderScanned(scan->roots.first().section(u'/', -1), m_fresh, !scan->skipped.contains(scan->roots.first()));
    if (!m_rename.first.isEmpty()) { m_toScan.clear(); return startRename(); }
    if (scan->whole) lookLater();
    if (!m_toScan.isEmpty()) startScan({m_toScan.takeFirst()}, false);
    else if (std::exchange(m_again, false)) rescan();
    else if (!m_changed.isEmpty()) lookAtChanges();
    else lookForCopies();
}

// Files that went away and came up under another path: moved or renamed by another program. They are known by size and time.
int Library::followMoves(const std::function<bool(const QString &)> &gone)
{
    using Key = std::pair<qint64, qint64>;
    QHash<Key, std::vector<int>> lost, found; // positions in m_all
    if (m_young.isEmpty()) return 0;
    for (int i = 0; i < int(m_all.size()); ++i)
        if (const Picture &p = m_all[i]; !p.missing && p.modified && p.bytes && m_young.contains(p.id)) found[{p.modified, p.bytes}].push_back(i);
    if (found.isEmpty()) return 0;
    for (int i = 0; i < int(m_all.size()); ++i)
        if (const Picture &p = m_all[i]; p.id > 0 && p.missing) if (const Key k{p.modified, p.bytes}; found.contains(k)) lost[k].push_back(i);
    std::vector<std::pair<int, int>> pairs; // lost and found
    // Two files that were there at the same time are two pictures.
    const auto apart = [&](int a, int b) { return m_all[a].seen < m_young[m_all[b].id].scan; };
    for (auto it = lost.begin(); it != lost.end(); ++it) {
        auto &a = it.value(), &b = found[it.key()];
        // Several with the same size and time: the name decides, and when it does not, nothing is guessed.
        const auto all = a;
        std::erase_if(a, [&](int i) {
            const auto named = [&](int k) { return m_all[k].name() == m_all[i].name(); };
            const auto fits = [&](int k) { return named(k) && apart(i, k); };
            if (std::count_if(all.begin(), all.end(), named) != 1 || std::count_if(b.begin(), b.end(), fits) != 1) return false;
            const auto to = std::find_if(b.begin(), b.end(), fits);
            pairs.emplace_back(i, *to);
            b.erase(to);
            return true;
        });
        if (a.size() != 1) continue;
        // Under another name only what came just now: raw pictures of one series can have the same size and time.
        std::erase_if(b, [&](int k) { return !apart(a[0], k) || m_young[m_all[k].id].when < QDateTime::currentMSecsSinceEpoch() - 300'000; });
        if (b.size() == 1 && m_all[a[0]].kind() == m_all[b[0]].kind() && m_all[a[0]].taken == m_all[b[0]].taken) pairs.emplace_back(a[0], b[0]);
    }
    if (pairs.empty()) return 0;

    // A folder that moved as a whole takes its star, its place in the panel and the rules of smart albums along.
    QHash<QString, QSet<QString>> folders;
    for (const auto &[a, b] : pairs) {
        QString from = m_all[a].folder(), to = m_all[b].folder();
        while (from != to && gone(from)) {
            folders[from] << to;
            const QString up = folderOf(from), there = folderOf(to);
            if (from.section(u'/', -1) != to.section(u'/', -1) || up == from || there == to) break;
            from = up;
            to = there;
        }
    }
    QSet<QString> old; // folders that had pictures before
    for (const Picture &p : m_all)
        if (p.id > 0 && !m_young.contains(p.id)) for (QString f = p.folder(); !old.contains(f); f = folderOf(f)) old.insert(f);
    QStringList from = folders.keys();
    std::sort(from.begin(), from.end(), [](const QString &a, const QString &b) { return a.size() < b.size(); });
    std::vector<std::pair<QString, QString>> moved;
    for (const QString &f : std::as_const(from)) {
        if (std::any_of(moved.begin(), moved.end(), [&](const auto &m) { return under(f, m.first); })) continue;
        if (folders[f].size() != 1 || old.contains(*folders[f].cbegin())) continue;
        moved.emplace_back(f, *folders[f].cbegin());
    }
    std::vector<Moved> files;
    std::vector<std::pair<int, Picture>> rows;
    for (const auto &[a, b] : pairs) {
        files.push_back({m_all[a].path, m_all[b].path, m_all[a].modified});
        rows.emplace_back(m_all[a].id, m_all[b]);
    }
    if (!m_store.movePictures(rows)) { m_store.takeError(); return 0; } // the next scan finds the same again
    for (const auto &[f, t] : moved) if (m_store.moveFolder(f, t)) followRename(f, t);
    m_store.takeError();
    if (onMoved) m_renamer = QtConcurrent::run([this, files] { onMoved(files); });
    reload([](QString p) { return p; });
    exportAlbums();
    emit startChanged();
    emit hiddenSectionsChanged();
    emit scopeChanged();
    return int(pairs.size());
}

// Reads the index again and keeps the guests and what is selected.
void Library::reload(const std::function<QString(QString)> &moved)
{
    std::vector<Picture> guests;
    QHash<int, int> seen;
    for (Picture &p : m_all) if (p.id < 0) guests.push_back(std::move(p)); else if (p.seen) seen.insert(p.id, p.seen);
    load();
    for (Picture &p : m_all) p.seen = seen.value(p.id);
    m_guests.clear();
    for (Picture &p : guests) {
        p.path = moved(p.path);
        m_guests.insert(p.path, int(m_all.size()));
        m_byId.insert(p.id, int(m_all.size()));
        m_all.push_back(std::move(p));
    }
    QSet<int> kept; // some rows became one
    for (int id : std::as_const(m_selection)) if (m_byId.contains(id)) kept.insert(id);
    m_selection = kept;
    ++m_marks;
    emit selectionChanged();
}

// ---- a picture opened from the system

// In a folder of the library the picture is shown there. Any other folder is only looked at: nothing of it is written down.
void Library::openFile(const QString &path)
{
    const QFileInfo f(QDir::cleanPath(QFileInfo(path).absoluteFilePath()));
    if (f.isDir()) return addFolder(QUrl::fromLocalFile(f.filePath()));
    if (!f.isFile()) { emit failed(tr("%1 is not there").arg(f.fileName())); return; }
    Picture p = fresh(f);
    Metadata::read(p);
    if (!p.width && !Metadata::suffixes().contains(f.suffix().toLower())) { emit failed(tr("%1 is not a picture this program can read").arg(f.fileName())); return; }

    setSearch({});
    setFilter({});
    const QString folder = p.folder();
    QString root;
    for (const QString &r : std::as_const(m_roots))
        if (under(p.path, r)) root = r;
    if (!root.isEmpty()) {
        const QStringList inside = p.path.mid(root.size()).split(u'/', Qt::SkipEmptyParts);
        if (std::any_of(inside.begin(), inside.end(), [](const QString &n) { return n.startsWith(u'.') || never().contains(n) || n.endsWith(u".photoslibrary"); })) root.clear(); // a scan leaves these out
        // also what it reaches only through a link, and names it does not know: it would call the picture gone
        if (!Metadata::suffixes().contains(f.suffix().toLower())) root.clear();
        for (QString up = p.path; !root.isEmpty() && under(up, root); up = folderOf(up)) if (QFileInfo(up).isSymLink()) root.clear();
    }
    int id = 0;
    if (!root.isEmpty()) {
        const auto it = m_byPath.constFind(p.path);
        if (it == m_byPath.cend() || m_all[*it].missing || m_all[*it].modified != p.modified || (!m_all[*it].width && p.width)) take({p});
        if (!m_byPath.contains(p.path)) root.clear(); // the index could not be written
    }
    if (!root.isEmpty()) {
        id = m_all[m_byPath.value(p.path)].id;
        for (QString up = folder; under(up, root); up = folderOf(up)) m_flipped.insert(QStringLiteral("folder:") + folderOf(up)); // so that its row is seen
        m_scope = m_last = QStringLiteral("folder:") + folder;
        m_save.start();
    } else {
        m_guest = folder;
        takeGuests({p});
        id = m_all[m_guests.value(p.path)].id;
        m_scope = QStringLiteral("opened");
        readGuests();
    }
    m_anchor = 0;
    clearSelection();
    refresh();
    rebuildTrees();
    emit scopeChanged();
    emit fileOpened(indexOf(id));
}

void Library::takeGuests(std::vector<Picture> batch)
{
    for (Picture &p : batch) {
        const auto it = m_guests.constFind(p.path);
        if (it != m_guests.cend()) {
            p.id = m_all[*it].id;
            m_all[*it] = std::move(p);
        } else {
            p.id = --m_lastGuest;
            m_guests.insert(p.path, int(m_all.size()));
            m_byId.insert(p.id, int(m_all.size()));
            m_all.push_back(std::move(p));
        }
    }
}

// The other pictures of the folder, without those in its subfolders.
void Library::readGuests()
{
    if (m_guestStop) *m_guestStop = true;
    auto stop = m_guestStop = std::make_shared<std::atomic<bool>>(false);
    QHash<QString, std::pair<qint64, qint64>> known;
    for (int i : std::as_const(m_guests))
        if (!m_all[i].missing) known.insert(m_all[i].path, {m_all[i].modified, m_all[i].bytes});
    m_guestWork = QtConcurrent::run([this, stop, known, folder = m_guest] {
        std::vector<Picture> batch;
        QSet<QString> seen;
        auto send = [&](bool last) {
            QtConcurrent::blockingMap(batch, Metadata::read);
            QMetaObject::invokeMethod(this, [this, stop, folder, last, seen, b = std::move(batch)]() mutable {
                if (*stop) return;
                const bool some = !b.empty();
                takeGuests(std::move(b));
                std::vector<int> gone;
                if (last)
                    for (int i : std::as_const(m_guests))
                        if (!m_all[i].missing && m_all[i].folder() == folder && !seen.contains(m_all[i].path)) gone.push_back(m_all[i].id);
                if (!gone.empty()) setMissing(gone, true);
                else if (some) { refresh(); rebuildTrees(); }
            }, Qt::QueuedConnection);
            batch = {};
        };
        const auto entries = QDir(folder).entryInfoList(QDir::Files, QDir::NoSort);
        for (const QFileInfo &e : entries) {
            if (*stop) return;
            if (e.fileName().startsWith(u"._")) continue;
            Picture p = fresh(e);
            const auto it = known.constFind(p.path);
            if (it == known.cend() && !Metadata::suffixes().contains(e.suffix().toLower())) continue;
            seen.insert(p.path);
            if (it != known.cend() && it->first == p.modified && it->second == p.bytes) continue;
            batch.push_back(std::move(p));
            if (batch.size() >= 200) send(false);
        }
        send(true);
    });
}

void Library::keepGuest()
{
    if (m_guest.isEmpty()) return;
    const QString folder = std::exchange(m_guest, QString());
    addFolder(QUrl::fromLocalFile(folder));
    setScope(QStringLiteral("folder:") + folder);
    rebuildTrees();
}

// ---- the Trash

QStringList Library::paths(int index) const
{
    if (index < -1) return {};
    if (index >= 0) { const Picture *p = at(index); return p ? QStringList{p->path} : QStringList{}; }
    QStringList out;
    for (int i : m_shown)
        if (m_selection.contains(m_all[i].id)) out << m_all[i].path;
    return out;
}

// Only marked: when the file comes back, its star and albums come back with it.
void Library::setMissing(const std::vector<int> &ids, bool missing)
{
    std::vector<int> stored;
    for (int id : ids) {
        const auto it = m_byId.constFind(id);
        if (it == m_byId.cend()) continue;
        m_all[*it].missing = missing;
        if (m_scanning) m_touched.insert(m_all[*it].path);
        if (id > 0) stored.push_back(id);
    }
    if (!stored.empty()) saved(m_store.setMissing(stored, missing));
    refresh();
    rebuildTrees();
}

void Library::trash(int index)
{
    std::vector<Gone> files;
    if (index < -1) return;
    if (copiesShown()) { // the last one of the same files never goes from here
        if (index < 0) removeCopies(m_selection);
        else if (const Picture *p = at(index)) removeCopies({p->id});
        return;
    }
    if (index >= 0) { if (const Picture *p = at(index)) files.push_back({p->id, p->path, {}}); }
    else for (int i : m_shown) if (m_selection.contains(m_all[i].id)) files.push_back({m_all[i].id, m_all[i].path, {}});
    remove(std::move(files), false);
}

void Library::deleteForever() { remove(std::exchange(m_refused, {}), true); }

static bool bringBack(const QString &from, const QString &to)
{
    if (!QFile::rename(from, to)) return false; // never writes over another file
    const QFileInfo bin(from); // the note of the system about it
#if defined(Q_OS_WIN)
    if (bin.fileName().startsWith(u"$R")) QFile::remove(bin.path() + QStringLiteral("/$I") + bin.fileName().mid(2));
#elif !defined(Q_OS_MACOS)
    if (bin.path().endsWith(u"/files")) QFile::remove(bin.path().chopped(5) + QStringLiteral("info/") + bin.fileName() + QStringLiteral(".trashinfo"));
#endif
    return true;
}

void Library::remove(std::vector<Gone> files, bool forGood)
{
    std::erase_if(files, [this](const Gone &g) { return m_busy.contains(g.path); });
    if (files.empty()) return;
    if (!m_rename.first.isEmpty()) { emit failed(tr("Files are being moved. Try again in a moment.")); return; }
    for (const Gone &g : files) m_busy.insert(g.path);
    if (m_moving) { m_queue.push_back({std::move(files), forGood}); return; }
    m_moving = true;
    const bool compared = std::any_of(files.begin(), files.end(), [](const Gone &g) { return g.heir; });
    if (compared) { m_comparing = true; emit copySearchChanged(); }
    m_mover = QtConcurrent::run([this, forGood, compared, files = std::move(files), copies = m_copyWork]() mutable {
        std::vector<Gone> gone, kept, vanished, away, unsure;
        if (compared) copies.waitForFinished();
        for (Gone &g : files) {
            // Read once more, byte by byte: a sum from the index says nothing about what is on the disk now.
            if (g.heir && !Copies::certain(g.path, g.keep)) { unsure.push_back(std::move(g)); continue; }
            QFile f(g.path);
            const bool ok = forGood ? f.remove() : f.moveToTrash();
            if (ok && !forGood && f.fileName() != g.path) g.bin = f.fileName();
            // The other one went with it, so they were one file after all: back at once.
            if (ok && !g.bin.isEmpty() && g.heir && !QFile::exists(g.keep) && bringBack(g.bin, g.path)) { unsure.push_back(std::move(g)); continue; }
            if (ok) gone.push_back(std::move(g));
            else if (QFile::exists(g.path)) kept.push_back(std::move(g));
            else (QFileInfo(QFileInfo(g.path).path()).isDir() ? vanished : away).push_back(std::move(g)); // its disk does not answer: nobody knows
        }
        QMetaObject::invokeMethod(this, [this, forGood, gone = std::move(gone), kept = std::move(kept), vanished = std::move(vanished), away = std::move(away), unsure = std::move(unsure)]() mutable {
            m_moving = false;
            if (std::exchange(m_comparing, false)) emit copySearchChanged();
            for (const auto *list : {&gone, &kept, &vanished, &away, &unsure})
                for (const Gone &g : *list) m_busy.remove(g.path);
            std::vector<int> ids;
            const int n = int(gone.size());
            give(gone, false);
            for (const auto *list : {&gone, &vanished})
                for (const Gone &g : *list) ids.push_back(g.id);
            if (!ids.empty()) setMissing(ids, true);
            std::erase_if(gone, [](const Gone &g) { return g.bin.isEmpty(); });
            const bool back = !gone.empty();
            if (back) { m_undo.push_back(std::move(gone)); emit undoChanged(); }
            if (n) { if (forGood) emit deleted(n); else emit trashed(n, back); }
            const auto refused = [this](const std::vector<Gone> &list) {
                if (!list.empty()) emit failed(list.size() == 1 ? tr("%1 could not be deleted").arg(QFileInfo(list.front().path).fileName()) : tr("%n pictures could not be deleted", nullptr, int(list.size())));
            };
            refused(away);
            if (!unsure.empty()) emit failed(unsure.size() == 1 ? tr("%1 stays, because its copy could not be confirmed").arg(QFileInfo(unsure.front().path).fileName())
                                                                : tr("%n pictures stay, because their copies could not be confirmed", nullptr, int(unsure.size())));
            if (forGood) refused(kept);
            else if (!kept.empty()) {
                const QString name = QFileInfo(kept.front().path).fileName();
                m_refused = std::move(kept);
                emit cannotTrash(int(m_refused.size()), name);
            }
            if (!m_queue.empty()) {
                auto [files, forGood] = std::move(m_queue.front());
                m_queue.erase(m_queue.begin());
                for (const Gone &g : files) m_busy.remove(g.path);
                remove(std::move(files), forGood);
            } else lookForCopies();
        }, Qt::QueuedConnection);
    });
}

void Library::undo()
{
    if (m_undo.empty() || m_moving || !m_rename.first.isEmpty()) return;
    m_moving = true;
    std::vector<Gone> files = std::move(m_undo.back());
    m_undo.pop_back();
    emit undoChanged();
    m_mover = QtConcurrent::run([this, files = std::move(files)]() mutable {
        std::vector<int> back;
        std::vector<Gone> came;
        QString lost;
        for (const Gone &g : files) {
            if (!bringBack(g.bin, g.path)) { lost = QFileInfo(g.path).fileName(); continue; }
            back.push_back(g.id);
            came.push_back(g);
        }
        QMetaObject::invokeMethod(this, [this, back, lost, came = std::move(came)]() mutable {
            m_moving = false;
            if (!back.empty()) {
                give(came, true);
                setMissing(back, false);
                int first = -1;
                for (int id : back)
                    if (const int i = indexOf(id); i >= 0 && (first < 0 || i < first)) first = i;
                emit restored(first, int(back.size()));
            }
            if (!lost.isEmpty()) emit failed(tr("%1 could not be restored. Look for it in the Trash.").arg(lost));
            if (!m_queue.empty()) {
                auto [files, forGood] = std::move(m_queue.front());
                m_queue.erase(m_queue.begin());
                for (const Gone &g : files) m_busy.remove(g.path);
                remove(std::move(files), forGood);
            } else lookForCopies();
        }, Qt::QueuedConnection);
    });
}

// ---- copies

// Which pictures are the same file, from the sums that are known.
void Library::makeCopies()
{
    m_copies.clear();
    m_copyOf.clear();
    m_spare = 0;
    QHash<QByteArray, std::vector<int>> same; // positions in m_all
    for (auto it = m_sums.cbegin(); it != m_sums.cend(); ++it) {
        const auto at = m_byId.constFind(it.key());
        if (it->whole.isEmpty() || at == m_byId.cend()) continue;
        if (const Picture &p = m_all[*at]; visible(p) && p.bytes == it->bytes && p.modified == it->modified) same[it->whole].push_back(*at);
    }
    for (auto it = same.begin(); it != same.end(); ++it) {
        if (it->size() < 2) continue;
        std::sort(it->begin(), it->end(), [this](int a, int b) { return Copies::better(m_all[a], m_all[b]); });
        Copy c;
        c.sum = it.key();
        for (int i : *it) c.ids.push_back(m_all[i].id);
        if (const auto choice = m_choices.constFind(c.sum); choice != m_choices.cend()) {
            for (int id : c.ids) if (choice->contains(0) || choice->contains(id)) c.stay.insert(id);
        }
        if (c.stay.isEmpty()) c.stay.insert(c.ids.front());
        for (int id : c.ids) m_copyOf.insert(id, int(m_copies.size()));
        m_spare += int(c.ids.size() - c.stay.size());
        m_copies.push_back(std::move(c));
    }
}

// Known ones that a folder has a part in. Folders where nobody wants to hear of them do not count.
int Library::copiesIn(const QString &folder) const
{
    if (folder.isEmpty()) return 0;
    int n = 0;
    const auto quiet = [this](const Picture &p) { return std::any_of(m_quiet.begin(), m_quiet.end(), [&](const QString &q) { return q.startsWith(u'=') ? p.folder() == QStringView(q).mid(1) : under(p.path, q); }); };
    for (const Copy &c : m_copies) {
        if (std::any_of(c.ids.begin(), c.ids.end(), [&](int id) { const Picture &p = m_all[m_byId.value(id)]; return inside(p, folder) && !quiet(p); })) n += int(c.ids.size() - c.stay.size());
    }
    return n;
}

void Library::findCopies(const QString &folder)
{
    if (m_quiet.removeAll(folder) + m_quiet.removeAll(u'=' + folder)) m_save.start(); // who looks for them wants to hear of them again
    setSearch({});
    setFilter({});
    setScope(folder.isEmpty() ? QStringLiteral("duplicates") : QStringLiteral("duplicates:") + folder);
}

void Library::hideCopies()
{
    if (!m_scope.startsWith(u"folder:") || !m_folderCopies) return;
    m_quiet << (m_folderCopiesDeep ? m_scope.mid(7) : u'=' + m_scope.mid(7));
    m_save.start();
    relayout();
}

std::vector<int> Library::spares() const
{
    std::vector<int> out;
    if (!copiesShown()) return out;
    for (int i : m_shown) {
        const auto it = m_copyOf.constFind(m_all[i].id);
        if (it != m_copyOf.cend() && !m_copies[*it].stay.contains(m_all[i].id)) out.push_back(m_all[i].id);
    }
    return out;
}

QString Library::spareSize() const
{
    qint64 sum = 0;
    for (int id : spares()) sum += m_all[m_byId.value(id)].bytes;
    return QLocale(Words::the().language()).formattedDataSize(sum, 1, QLocale::DataSizeSIFormat);
}

void Library::stopCopies()
{
    if (!m_copyStop) return;
    *m_copyStop = true;
    m_copyStop.reset();
    emit copySearchChanged();
}

// Only while they are looked at. Reads files that share their size with another one, and each of them once.
void Library::lookForCopies()
{
    if (!copiesShown() || m_copyStop || m_moving || !m_rename.first.isEmpty()) return;
    std::vector<Copies::File> files;
    const QString folder = copiesFolder();
    for (const Picture &p : m_all) {
        if (!visible(p) || m_busy.contains(p.path)) continue;
        Copies::File f{p.id, p.path, p.bytes, p.modified, folder.isEmpty() || inside(p, folder), {}};
        if (const auto it = m_sums.constFind(p.id); it != m_sums.cend() && it->bytes == p.bytes && it->modified == p.modified) f.known = *it;
        files.push_back(std::move(f));
    }
    auto groups = Copies::toRead(files);
    if (groups.empty()) return;
    m_copiesRead = m_copiesToRead = 0;
    QHash<int, std::pair<qint64, qint64>> states;
    for (const auto &g : groups) for (const auto &f : g) { ++m_copiesToRead; states.insert(f.id, {f.bytes, f.modified}); }
    m_copyStop = std::make_shared<std::atomic<bool>>(false);
    emit copySearchChanged();
    m_copyWork = QtConcurrent::run([this, stop = m_copyStop, groups = std::move(groups), states = std::move(states), before = m_copyWork]() mutable {
        before.waitForFinished();
        std::vector<std::pair<int, Sum>> found;
        QElapsedTimer time;
        time.start();
        const auto send = [&](bool last) {
            QMetaObject::invokeMethod(this, [this, stop, last, found = std::exchange(found, {})] {
                std::vector<std::pair<int, Sum>> alive;
                for (const auto &f : found) if (m_byId.contains(f.first)) alive.push_back(f);
                if (!alive.empty() && m_problem.isEmpty()) { m_store.setSums(alive); m_store.takeError(); } // not written down: read again the next time
                bool changed = false;
                for (const auto &[id, s] : alive) {
                    if (s.head.isEmpty()) changed |= m_sums.remove(id) > 0;
                    else { changed |= !s.whole.isEmpty(); m_sums.insert(id, s); }
                }
                if (stop != m_copyStop) return; // another search or none
                m_copiesRead += int(found.size());
                if (last) m_copyStop.reset();
                if (changed || last) { refresh(); rebuildTrees(); }
                emit copySearchChanged();
            }, Qt::QueuedConnection);
        };
        Copies::read(groups, *stop, [&](int id, const Sum &sum) {
            found.emplace_back(id, sum);
            std::tie(found.back().second.bytes, found.back().second.modified) = states.value(id);
            if (time.elapsed() > 300) { send(false); time.restart(); }
        });
        send(true);
    });
}

void Library::setStay(const Copy &c, const QSet<int> &stay)
{
    const QByteArray sum = c.sum;
    const QList<int> choice = stay.size() == qsizetype(c.ids.size()) ? QList<int>{0} : QList<int>(stay.begin(), stay.end());
    if (!saved(m_store.setChoice(sum, choice))) return;
    m_choices.insert(sum, choice);
    refresh();
    rebuildTrees();
}

void Library::keepCopy(int index)
{
    if (const Picture *p = at(index); p && m_copyOf.contains(p->id)) setStay(m_copies[m_copyOf.value(p->id)], {p->id});
}

void Library::keepAllCopies(int index)
{
    if (const Picture *p = at(index); p && m_copyOf.contains(p->id)) { const Copy &c = m_copies[m_copyOf.value(p->id)]; setStay(c, QSet<int>(c.ids.begin(), c.ids.end())); }
}

void Library::tickCopy(int index)
{
    const Picture *p = at(index);
    if (!p || !m_copyOf.contains(p->id)) return;
    const Copy &c = m_copies[m_copyOf.value(p->id)];
    QSet<int> stay = c.stay;
    if (!stay.remove(p->id)) stay.insert(p->id);
    if (stay.isEmpty()) emit failed(tr("One of the copies has to stay"));
    else setStay(c, stay);
}

void Library::trashCopies()
{
    const auto ids = spares();
    removeCopies(QSet<int>(ids.begin(), ids.end()));
}

void Library::removeCopies(const QSet<int> &ids)
{
    QSet<int> groups;
    for (int id : ids) if (const auto it = m_copyOf.constFind(id); it != m_copyOf.cend()) groups.insert(*it);
    std::vector<Gone> files;
    for (int g : std::as_const(groups)) {
        const Copy &c = m_copies[g];
        // One always stays: the first that is ticked, or another one when those are what should go.
        const auto first = [&](bool ticked, bool free) {
            const auto it = std::find_if(c.ids.begin(), c.ids.end(), [&](int id) { return (!ticked || c.stay.contains(id)) && (!free || (!ids.contains(id) && !m_busy.contains(m_all[m_byId.value(id)].path))); });
            return it == c.ids.end() ? 0 : *it;
        };
        int heir = first(true, true);
        if (!heir) heir = first(false, true);
        if (!heir) heir = first(true, false);
        for (int id : c.ids)
            if (ids.contains(id) && id != heir) files.push_back({id, m_all[m_byId.value(id)].path, {}, heir, m_all[m_byId.value(heir)].path});
    }
    if (files.empty()) return;
    stopCopies();
    remove(std::move(files), false);
}

// The star, albums and covers of those that went belong to the one that stays, and go back with them.
void Library::give(std::vector<Gone> &gone, bool back)
{
    std::vector<Given> gifts;
    QHash<int, QSet<int>> got; // albums and, as 0, the star that an earlier one already brought
    for (Gone &g : gone) {
        if (!g.heir || !m_byId.contains(g.id) || !m_byId.contains(g.heir)) continue;
        if (!back) {
            g.given = {g.id, g.heir, false, {}, {}};
            auto &has = got[g.heir];
            if (m_all[m_byId.value(g.id)].starred && !m_all[m_byId.value(g.heir)].starred && !has.contains(0)) { g.given.star = true; has.insert(0); }
            for (auto it = m_inAlbum.cbegin(); it != m_inAlbum.cend(); ++it)
                if (it->contains(g.id) && !it->contains(g.heir) && !has.contains(it.key())) { g.given.albums.push_back(it.key()); has.insert(it.key()); }
            for (const Album &a : m_albums) if (a.cover == g.id) g.given.covers.push_back(a.id);
        }
        if (g.given.star || !g.given.albums.empty() || !g.given.covers.empty()) gifts.push_back(g.given);
    }
    if (gifts.empty()) return;
    if (!saved(m_store.give(gifts, back))) { for (Gone &g : gone) g.given = {}; return; }
    for (const Given &g : gifts) {
        if (g.star) m_all[m_byId.value(g.to)].starred = !back;
        for (int a : g.albums) {
            if (back) m_inAlbum[a].remove(g.to); else m_inAlbum[a].insert(g.to);
            m_ownOrder.remove(a);
        }
    }
    readAlbums();
    exportAlbums();
}

// ---- desktop

namespace {
// The picture is decoded only when another program asks for it.
class PictureData : public QMimeData
{
public:
    explicit PictureData(const QStringList &paths) : m_path(paths.size() == 1 ? paths.front() : QString())
    {
        QList<QUrl> urls;
        for (const QString &p : paths) urls << QUrl::fromLocalFile(p);
        setUrls(urls);
    }
    bool hasFormat(const QString &type) const override { return (type == image() && !m_path.isEmpty()) || QMimeData::hasFormat(type); }
    QStringList formats() const override { return m_path.isEmpty() ? QMimeData::formats() : QMimeData::formats() << image(); }

protected:
    QVariant retrieveData(const QString &type, QMetaType wanted) const override
    {
        if (type != image()) return QMimeData::retrieveData(type, wanted);
        if (m_image.isNull() && !m_path.isEmpty()) m_image = Thumbnails::decode(m_path, 8192, nullptr);
        return m_image;
    }

private:
    static QString image() { return QStringLiteral("application/x-qt-image"); }
    QString m_path;
    mutable QImage m_image;
};
}

void Library::copy(int index) const
{
    if (const QStringList files = paths(index); !files.isEmpty()) QGuiApplication::clipboard()->setMimeData(new PictureData(files));
}

QVariantMap Library::dragData(int index) const
{
    QStringList urls;
    for (const QString &p : paths(index)) urls << QUrl::fromLocalFile(p).toString(QUrl::FullyEncoded);
    return urls.isEmpty() ? QVariantMap{} : QVariantMap{{"text/uri-list", urls.join(QStringLiteral("\r\n"))}};
}

QString Library::dragPicture(int index) const
{
    return thumb(index, 1).replace(QStringLiteral("image://picture/t/320/"), QStringLiteral("image://dragged/"));
}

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
