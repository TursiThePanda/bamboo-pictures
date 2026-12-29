#include "Grouping.h"
#include "Copies.h"
#include "Decoder.h"
#include "Library.h"
#include "Updater.h"
#include <utility>
#include "Metadata.h"
#include "Thumbnails.h"
#include "Words.h"
#include <QBuffer>
#include <QClipboard>
#include <QDateTime>
#include <QDirIterator>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonArray>
#include <QRegularExpression>
#include <QMimeData>
#include <QImage>
#include <QSignalSpy>
#include <QSqlDatabase>
#include <QSqlQuery>
#include <QTemporaryDir>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTest>
#include <QTimeZone>
#include <QtConcurrent>
#include <exiv2/exiv2.hpp>
#ifndef Q_OS_WIN
#include <unistd.h>
#endif

static qint64 ms(int y, int m, int d, int h = 12) { return QDateTime(QDate(y, m, d), QTime(h, 5), QTimeZone::UTC).toMSecsSinceEpoch(); }

class CoreTests : public QObject
{
    Q_OBJECT
    static void picture(const QString &path, int w = 60, int h = 40)
    {
        QDir().mkpath(QFileInfo(path).path());
        QImage i(w, h, QImage::Format_RGB32);
        i.fill(Qt::darkGreen);
        QVERIFY(i.save(path));
    }
    static void settle(Library &l) { QTRY_VERIFY_WITH_TIMEOUT(!l.scanning(), 10000); }
    static int find(Library &l, const QString &name)
    {
        for (int i = 0; i < l.count(); ++i)
            if (l.info(i).value("name") == name) return i;
        return -1;
    }

private slots:
    void initTestCase()
    {
        Metadata::init();
        Words::preferred = {"en"};
        Words::the().use("system");
    }

    static QStringList parts(const QString &s)
    {
        QStringList out;
        static const QRegularExpression part("%[0-9n]");
        for (auto it = part.globalMatch(s); it.hasNext();) out << it.next().captured();
        out.sort();
        return out;
    }
    // Every text of all three systems is in every language, with the same parts.
    void languagesAreComplete()
    {
        QSet<QString> texts, plurals;
        static const QRegularExpression call("(?:qsTr|\\btrn?)\\(\"((?:[^\"\\\\]|\\\\.)*)\""); // no raw string: moc loses its way in one with quotes
        int files = 0;
        for (const char *folder : {"/qml", "/src", "/mac/App", "/mac/Core"})
            for (QDirIterator it(SOURCES + QLatin1String(folder), {"*.qml", "*.cpp", "*.swift"}, QDir::Files); it.hasNext();) {
                QFile f(it.next());
                QVERIFY(f.open(QIODevice::ReadOnly));
                ++files;
                for (auto m = call.globalMatch(QString::fromUtf8(f.readAll())); m.hasNext();) {
                    const QString k = m.next().captured(1);
                    if (k != "Bamboo Pictures") (k.contains("%n") ? plurals : texts) << k;
                }
            }
        QVERIFY2(files > 40 && texts.size() > 180 && plurals.size() == 12, qPrintable(QString("%1 %2 %3").arg(files).arg(texts.size()).arg(plurals.size())));
        for (const QString &code : Words::codes()) {
            QFile f(":/i18n/" + code + ".json");
            QVERIFY(f.open(QIODevice::ReadOnly));
            const QJsonObject t = QJsonDocument::fromJson(f.readAll()).object(), p = t["plurals"].toObject(), x = t["texts"].toObject();
            QCOMPARE(t["dates"].toObject()["months"].toArray().size(), 12);
            const int forms = code == "cs" || code == "pl" ? 3 : 2;
            for (auto it = p.begin(); it != p.end(); ++it) {
                const QJsonArray a = it.value().toArray();
                QVERIFY2(a.size() == forms || it.key() == "%n pictures could not be deleted", qPrintable(code + ": " + it.key()));
                QVERIFY2(parts(a.last().toString()) == parts(it.key()), qPrintable(code + ": " + it.key()));
            }
            for (const QString &k : std::as_const(plurals)) QVERIFY2(p.contains(k), qPrintable(code + ": " + k));
            if (code == "en") continue;
            Words::the().use(code);
            for (const QString &k : std::as_const(texts)) QVERIFY2(Words::the().knows(k), qPrintable(code + ": " + k));
            for (auto it = x.begin(); it != x.end(); ++it) QVERIFY2(!it.value().toString().isEmpty() && parts(it.value().toString()) == parts(it.key()), qPrintable(code + ": " + it.key()));
            for (const QString &page : QDir(":/docs/help").entryList({"*.md"})) QVERIFY2(QFile::exists(":/docs/help/" + code + "/" + page), qPrintable(code + ": " + page));
        }
        Words::the().use("system");
    }
    // A page that leads to a release tells the newest version. Without an answer nothing is claimed.
    void newVersion()
    {
        QVERIFY(Updater::isNewer("0.3", "0.2.0") && Updater::isNewer("0.10.0", "0.9.4") && !Updater::isNewer("0.2.0", "0.2.0") && !Updater::isNewer("0.1.9", "0.2.0") && !Updater::isNewer("", "0.2.0"));
        QCOMPARE(Updater::versionIn(QUrl("https://github.com/a/b/releases/tag/v0.3.0")), "0.3.0");
        for (const char *no : {"", "https://github.com/a/b/releases", "https://github.com/login", "https://github.com/a/b/releases/tag/nightly"}) QCOMPARE(Updater::versionIn(QUrl(no)), "");
        QTemporaryDir dir;
        QTcpServer server;
        QVERIFY(server.listen(QHostAddress::LocalHost));
        QByteArray tag = "v99.1.0", asked;
        connect(&server, &QTcpServer::newConnection, &server, [&] {
            auto *s = server.nextPendingConnection();
            connect(s, &QTcpSocket::readyRead, s, [&, s] {
                asked += s->readAll();
                if (!asked.endsWith("\r\n\r\n")) return;
                s->write("HTTP/1.1 302 Found\r\nLocation: /a/b/releases/tag/" + tag + "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                s->disconnectFromHost();
            });
        });
        const QString page = QString("http://127.0.0.1:%1/a/b/releases/latest").arg(server.serverPort());
        {
            Updater u(dir.path(), false, page);
            QVERIFY(u.newer().isEmpty() && u.automatic() && !u.installs());
            u.check();
            QCOMPARE(u.state(), "asking");
            QTRY_COMPARE(u.newer(), "99.1.0");
            QCOMPARE(u.state(), "");
            QVERIFY2(asked.startsWith("HEAD /a/b/releases/latest ") && !asked.contains("Cookie"), asked);
            u.setAutomatic(false);
        }
        Updater u(dir.path(), false, page); // it is remembered
        QVERIFY(u.newer() == "99.1.0" && !u.automatic());
        tag = "v" BAMBOO_VERSION; asked.clear();
        u.check();
        QTRY_COMPARE(u.state(), "newest");
        QVERIFY(u.newer().isEmpty());
        server.close();
        u.check();
        QTRY_COMPARE(u.state(), "failed");
    }
    void wordsAndDates()
    {
        Words &w = Words::the();
        const auto n = [&](int i) { return w.translate("", "%n pictures", "", i); };
        QCOMPARE(n(1), "1 picture");
        QCOMPARE(n(0), "%n pictures");
        const qint64 day = ms(2024, 7, 15);
        w.use("cs");
        QCOMPARE(n(1), "1 obrázek");
        QCOMPARE(n(3), "%n obrázky");
        QCOMPARE(n(5), "%n obrázků");
        QCOMPARE(n(22), "%n obrázků");
        QCOMPARE(w.translate("", "MOVE TO TRASH"), "Přesunout do koše");
        QCOMPARE(Grouping::dayText(day), "15. července 2024");
        QCOMPARE(Grouping::title(day, Group::Month), "Červenec 2024");
        QVERIFY(Grouping::searchText(day).contains("července") && Grouping::searchText(day).contains("July"));
        w.use("pl");
        QCOMPARE(n(22), "%n obrazy");
        QCOMPARE(n(12), "%n obrazów");
        w.use("fr");
        QCOMPARE(n(0), "%n image");
        Words::preferred = {"sk-SK", "de-AT", "cs"};
        w.use("system");
        QCOMPARE(w.language(), "de");
        Words::preferred = {"en"};
        w.use("system");
        QCOMPARE(Grouping::dayText(day), "15 July 2024");
    }

    void weekStartsOnMonday()
    {
        QCOMPARE(Grouping::title(ms(2027, 1, 3), Group::Week), "Week 53, 28 December 2026 to 3 January 2027");
        QCOMPARE(Grouping::key(ms(2026, 12, 28), Group::Week), Grouping::key(ms(2027, 1, 3), Group::Week));
        QVERIFY(Grouping::key(ms(2027, 1, 4), Group::Week) != Grouping::key(ms(2027, 1, 3), Group::Week));
        QCOMPARE(Grouping::title(ms(2026, 7, 14, 9), Group::Hour), "14 July 2026, 9:00");
    }

    void tiles_data()
    {
        QTest::addColumn<int>("mode");
        QTest::addColumn<double>("gap");
        QTest::addColumn<double>("size");
        QTest::addColumn<bool>("grouped");
        for (int m : {0, 1, 2})
            for (double g : {0.0, 1.0, 6.0, 24.0})
                for (double s : {0.4, 1.0, 2.4})
                    for (bool b : {false, true}) QTest::addRow("mode %d gap %g size %g grouped %d", m, g, s, b) << m << g << s << b;
    }
    void tiles()
    {
        QFETCH(int, mode);
        QFETCH(double, gap);
        QFETCH(double, size);
        QFETCH(bool, grouped);
        std::vector<TileLayout::Item> items;
        for (int i = 0; i < 400; ++i) items.push_back({i % 17 == 0 ? 6.0 : i % 5 == 0 ? 0.66 : 1.5, grouped ? i / 23 : 0});
        TileLayout l;
        l.build(items, {TileLayout::Mode(mode), 1048, gap, size, grouped});
        const double pad = TileLayout::margin(TileLayout::Mode(mode), gap);
        const auto &r = l.rects();
        for (size_t i = 0; i < r.size(); ++i) {
            QVERIFY(r[i].width() > 0 && r[i].height() > 0);
            QVERIFY(r[i].left() >= pad - 0.01 && r[i].right() <= 1048 - pad + 0.01);
            QVERIFY(r[i].bottom() <= l.length() - pad + 0.01);
            if (i && r[i].top() == r[i - 1].top()) QCOMPARE(r[i].left() - r[i - 1].right(), gap);
            else if (i) QVERIFY(r[i].top() >= r[i - 1].bottom());
        }
        QCOMPARE(int(l.headings().size()), grouped ? 18 : 0);
        for (double y = 0; y < l.length(); y += 333) {
            const auto [a, b] = l.visible(y, y + 800);
            QVERIFY(b - a + 1 <= l.mostVisible(800));
            for (int i = 0; i < int(r.size()); ++i) QCOMPARE(i >= a && i <= b, r[i].bottom() >= y && r[i].top() <= y + 800);
        }
    }

    void arrowsMoveBetweenRows()
    {
        TileLayout l;
        l.build(std::vector<TileLayout::Item>(20, {1.0, 0}), {TileLayout::Squares, 1048, 6, 1, false});
        const int below = l.neighbour(1, 0, 1);
        QCOMPARE(l.rects()[below].left(), l.rects()[1].left());
        QCOMPARE(l.neighbour(below, 0, -1), 1);
        QCOMPARE(l.neighbour(0, 0, -1), 0);
        QCOMPARE(l.neighbour(19, 1, 0), 19);
    }

    void folderAlbumsAndReturn()
    {
        QTemporaryDir pics, data;
        const QString root = QDir(pics.path()).absolutePath() + "/one day/Obrázky"; // the search does not look above the folder of the library
        for (const char *n : {"a.png", "b.jpg", "Trip/c.jpg", "Trip/Day 1/d.jpg", ".hidden/x.jpg", "notes.txt.jpgx"})
            if (QString(n).endsWith("x")) { QFile f(root + "/" + n); QVERIFY(f.open(QIODevice::WriteOnly)); }
            else picture(root + "/" + n);
        int inner = 0;
        {
            Library l(data.path());
            l.addFolder(QUrl::fromLocalFile(root));
            settle(l);
            QCOMPARE(l.total(), 4);
            QCOMPARE(l.folderRows().size(), 1);
            l.flip("folder:" + root);
            QCOMPARE(l.folderRows().size(), 2);
            QCOMPARE(l.folderRows()[1].toMap()["count"].toInt(), 2);
            l.setScope("folder:" + root + "/Trip");
            QCOMPARE(l.count(), 2);
            l.setScope("all");
            l.setSearch("trip day");
            QStringList found;
            for (int i = 0; i < l.count(); ++i) found << l.info(i)["folder"].toString() + "/" + l.info(i)["name"].toString() + " " + l.info(i)["camera"].toString() + " " + l.info(i)["when"].toString();
            QVERIFY2(l.count() == 1, qPrintable(found.join(", ")));
            l.setSearch("day");
            QCOMPARE(l.count(), 1);
            l.setSearch("OBRAZKY"); // its own name fits, also without accents
            QCOMPARE(l.count(), 4);
            l.setSearch("obrázky");
            QCOMPARE(l.count(), 4);
            l.setSearch("");

            const int top = l.createAlbum("Mountains", 0);
            inner = l.createAlbum(" Tatras ", top);
            l.addToAlbum(top, find(l, "a.png"));
            l.addToAlbum(inner, find(l, "a.png"));
            l.addToAlbum(inner, find(l, "c.jpg"));
            QCOMPARE(l.albumRows()[0].toMap()["count"].toInt(), 2); // each picture once
            QCOMPARE(l.albumRows()[1].toMap()["name"].toString(), "Tatras");
            l.setScope(QString("album:%1").arg(top));
            QCOMPARE(l.count(), 2);
            l.star(find(l, "c.jpg"));
            QCOMPARE(l.starredCount(), 1);
            QVERIFY(QFile::exists(data.path() + "/albums.json"));
        }
        // The file goes away and comes back: star and album must survive it.
        QVERIFY(QFile::rename(root + "/Trip/c.jpg", pics.path() + ".c.jpg"));
        {
            Library l(data.path());
            settle(l);
            QCOMPARE(l.total(), 3);
            QCOMPARE(l.starredCount(), 0);
        }
        QVERIFY(QFile::rename(pics.path() + ".c.jpg", root + "/Trip/c.jpg"));
        {
            Library l(data.path());
            settle(l);
            QCOMPARE(l.total(), 4);
            QCOMPARE(l.starredCount(), 1);
            l.setScope(QString("album:%1").arg(inner));
            QCOMPARE(l.count(), 2);
            l.deleteAlbum(l.albumRows()[0].toMap()["id"].toInt());
            QCOMPARE(l.albumRows().size(), 0);
            QCOMPARE(l.scope(), "all");
            QCOMPARE(l.total(), 4);
            l.removeFolder(root);
            QCOMPARE(l.total(), 0);
        }
        QVERIFY(QFile::exists(root + "/a.png"));
    }

    // The overview, stars of albums and folders, covers, own order, smart albums and the start. The same cases as in ../mac/Tests/main.swift.
    static QStringList names(Library &l) { QStringList n; for (int i = 0; i < l.count(); ++i) n << l.info(i)["name"].toString(); return n; }
    static QStringList cards(Library &l) { QStringList n; for (const QVariant &v : l.cards()) { const auto c = v.toMap(); n << QStringLiteral("%1 %2 %3 %4").arg(c["kind"].toString(), c["name"].toString()).arg(c["count"].toInt()).arg(c["inside"].toInt()); } return n; }
    static QString coverOf(Library &l, int card) { const int id = l.cards()[card].toMap()["cover"].toInt(); return QString::fromUtf8(QByteArray::fromBase64(l.cover(id, 100).section(u'/', -1).toUtf8(), QByteArray::Base64UrlEncoding)); }
    static int countOf(Library &l, int album) { for (const QVariant &v : l.albumTree()) if (v.toMap()["id"].toInt() == album) return v.toMap()["count"].toInt(); return -1; }
    static QVariantList ids(Library &l, std::initializer_list<int> at) { QVariantList o; for (int i : at) o << l.info(i)["id"]; return o; }
    void albumsAndStart()
    {
        QTemporaryDir pics, data;
        const QString root = pics.path();
        int w = 60;
        for (const char *n : {"a.jpg", "b.jpg", "c.jpg", "d.jpg", "Deep/Inner/e.png"}) picture(root + u'/' + n, w++);
        int top, inner, smart;
        {
            Library l(data.path());
            l.addFolder(QUrl::fromLocalFile(root));
            settle(l);
            l.setSort("name");
            top = l.createAlbum("Top", 0); inner = l.createAlbum("Inner", top); l.createAlbum("Blank", 0);
            for (const char *n : {"a.jpg", "b.jpg", "c.jpg"}) l.addToAlbum(top, find(l, n));
            l.addToAlbum(inner, find(l, "d.jpg"));
            l.setScope("albums");
            QCOMPARE(cards(l), QStringList({"album Blank 0 0", "album Top 4 1"})); QCOMPARE(l.count(), 0);
            QVERIFY(l.cards()[1].toMap()["cover"].toInt() > 0); QCOMPARE(l.cards()[0].toMap()["cover"].toInt(), 0);
            l.setMode("film"); QVERIFY(l.length() > 100); l.setMode("tiles");
            l.setSearch("INN"); QCOMPARE(cards(l), QStringList{"album Inner 1 0"}); l.setSearch({});
            l.setPaneWidth(700); QCOMPARE(l.cardColumns(), 2); QCOMPARE(l.cardAt(21, 21), 0); QCOMPARE(l.cardAt(5, 5), -1);

            l.setScope(QStringLiteral("album:%1").arg(top));
            QCOMPARE(cards(l), QStringList{"album Inner 1 0"}); QCOMPARE(names(l), QStringList({"a.jpg", "b.jpg", "c.jpg", "d.jpg"}));
            QVERIFY(l.rect(0).top() > l.cardRect(0).bottom());
            l.setCover(top, find(l, "b.jpg")); l.setScope("albums"); QVERIFY2(coverOf(l, 1).contains("b.jpg"), qPrintable(coverOf(l, 1)));
            { QFile bad(root + "/broken.jpg"); QVERIFY(bad.open(QIODevice::WriteOnly)); bad.write("no picture"); }
            l.rescan(); settle(l); const int broken = l.createAlbum("Broken", 0); l.setScope("all"); l.addToAlbum(broken, find(l, "broken.jpg")); l.addToAlbum(broken, find(l, "a.jpg")); l.setScope("albums");
            QVERIFY2(coverOf(l, 1).contains("a.jpg"), qPrintable(coverOf(l, 1))); // the newer one cannot be read
            l.deleteAlbum(broken); QVERIFY(QFile::remove(root + "/broken.jpg")); l.rescan(); settle(l);
            l.setScope(QStringLiteral("album:%1").arg(top));

            // Groups by folder: from A to Z also when the dates go down, twins with the folder they are in
            {
                const QString old = l.scope(); l.setScope("all"); l.setGroup("folder");
                QStringList titles, folders; int n = 0;
                for (int i = 0; i < l.headingCount(); ++i) { titles << l.heading(i, 0)["title"].toString(); n += l.heading(i, 0)["count"].toInt(); }
                for (int i = 0; i < l.count(); ++i) { const QString f = l.info(i, 0)["path"].toString().section('/', 0, -2); if (folders.isEmpty() || folders.last() != f) folders << f; }
                QCOMPARE(n, l.count()); QCOMPARE(folders.size(), titles.size()); QCOMPARE(QSet<QString>(folders.begin(), folders.end()).size(), folders.size());
                for (int i = 0; i < titles.size(); ++i) QCOMPARE(titles[i].section(" / ", -1), folders[i].section('/', -1));
                QStringList sorted = titles; std::sort(sorted.begin(), sorted.end(), [](const QString &a, const QString &b) { return a.section(" / ", -1).compare(b.section(" / ", -1), Qt::CaseInsensitive) < 0; });
                QVERIFY(titles.size() > 1); QCOMPARE(titles, sorted); QVERIFY(titles.contains("Inner"));
                const QStringList before = titles; l.setAscending(!l.ascending()); titles.clear(); for (int i = 0; i < l.headingCount(); ++i) titles << l.heading(i, 0)["title"].toString();
                QCOMPARE(titles, before); l.setAscending(!l.ascending());
                QVERIFY(QDir().mkpath(root + "/Twin/Inner")); QVERIFY(QFile::copy(root + "/a.jpg", root + "/Twin/Inner/twin.jpg")); l.rescan(); settle(l);
                titles.clear(); for (int i = 0; i < l.headingCount(); ++i) titles << l.heading(i, 0)["title"].toString();
                QVERIFY2(titles.contains("Deep / Inner") && titles.contains("Twin / Inner") && !titles.contains("Inner"), qPrintable(titles.join(", ")));
                // Only one folder: what is new or gone elsewhere is not looked at
                QSignalSpy said(&l, &Library::folderScanned); const int had = l.count();
                QVERIFY(QFile::copy(root + "/a.jpg", root + "/Twin/Inner/second.jpg") && QFile::copy(root + "/a.jpg", root + "/Deep/other.jpg") && QFile::remove(root + "/Twin/Inner/twin.jpg"));
                for (const char *n : {"/Twin/Inner/second.jpg", "/Deep/other.jpg"}) { QFile f(root + n); QVERIFY(f.open(QIODevice::ReadWrite)); f.setFileTime(QDateTime::fromSecsSinceEpoch(1'600'000'000 + int(strlen(n))), QFileDevice::FileModificationTime); } // Windows copies the time too, and that would be a moved picture
                l.setAutoLook(false); l.scanFolder(root + "/Twin"); settle(l); QTRY_COMPARE(said.size(), 1);
                QCOMPARE(said[0], QVariantList({"Twin", 1, true})); QVERIFY(find(l, "second.jpg") >= 0 && find(l, "twin.jpg") < 0 && find(l, "other.jpg") < 0); QCOMPARE(l.count(), had);
                l.scanFolder(root + "/Twin"); l.scanFolder(root + "/Deep"); l.scanFolder(root + "/Deep"); QTRY_COMPARE(said.size(), 3); // the second one waits
                QCOMPARE(said[1], QVariantList({"Twin", 0, true})); QCOMPARE(said[2], QVariantList({"Deep", 1, true})); QVERIFY(find(l, "other.jpg") >= 0);
                l.scanFolder("/somewhere"); QVERIFY(!l.scanning());
                QVERIFY(QFile::remove(root + "/Deep/other.jpg")); QVERIFY(QDir(root + "/Twin").removeRecursively());
                l.scanFolder(root + "/Twin"); QTRY_COMPARE(said.size(), 4); QCOMPARE(said[3], QVariantList({"Twin", 0, false})); QVERIFY(find(l, "second.jpg") >= 0); // cannot be read: stays as it was
                l.setAutoLook(true); settle(l); l.rescan(); settle(l); l.setGroup("none"); l.setScope(old);
                l.hideSection(QStringLiteral("album:%1").arg(inner), true); l.hideSection("folder:" + root + "/Deep", true);
                const auto keys = [](const QVariantList &rows) { QStringList k; for (const QVariant &r : rows) k << r.toMap()["key"].toString(); return k; };
                QVERIFY(!keys(l.albumRows()).contains(QStringLiteral("album:%1").arg(inner)) && keys(l.albumRows()).contains(QStringLiteral("album:%1").arg(top))); QCOMPARE(l.hiddenRows().size(), 2); QVERIFY(!keys(l.folderRows()).join(' ').contains("/Deep"));
                QCOMPARE(l.albumTree().size(), 3); // menus still offer it
                l.unfold(inner); QVERIFY(keys(l.albumRows()).contains(QStringLiteral("album:%1").arg(inner))); QCOMPARE(l.hiddenRows().size(), 1); l.hideSection("folder:" + root + "/Deep", false); QVERIFY(l.hiddenRows().isEmpty());
                l.setPanelWidth(1000); QCOMPARE(l.panelWidth(), 480.0); l.setPanelWidth(10); QCOMPARE(l.panelWidth(), 180.0); l.setPanelWidth(232);
            }

            // Own order, also with pictures of the inner album
            l.setGroup("year"); QVERIFY(l.grouped());
            l.moveTo(ids(l, {3}), 0, false);
            QVERIFY(l.ownOrder() && !l.grouped() && !l.headingCount()); QCOMPARE(names(l), QStringList({"d.jpg", "a.jpg", "b.jpg", "c.jpg"}));
            l.moveTo(ids(l, {0, 1}), 3, true); QCOMPARE(names(l), QStringList({"b.jpg", "c.jpg", "d.jpg", "a.jpg"}));
            l.moveTo(ids(l, {0, 2}), 2, false); QCOMPARE(names(l), QStringList({"c.jpg", "b.jpg", "d.jpg", "a.jpg"}));
            l.setSearch("a.jpg"); QCOMPARE(l.count(), 1); l.setSearch({}); QCOMPARE(l.count(), 4);
            l.setSort("name"); QCOMPARE(names(l), QStringList({"a.jpg", "b.jpg", "c.jpg", "d.jpg"})); QVERIFY(!l.ownOrder());
            l.setOwnOrder(true); QCOMPARE(names(l), QStringList({"c.jpg", "b.jpg", "d.jpg", "a.jpg"}));
            l.setScope("all"); QVERIFY(!l.ownOrder() && l.grouped());
            l.addToAlbum(top, find(l, "e.png")); l.setScope(QStringLiteral("album:%1").arg(top)); QCOMPARE(names(l).last(), "e.png");
            l.setGroup("none");

            // Stars
            l.starPlace(QStringLiteral("album:%1").arg(inner)); l.starPlace("folder:" + root + "/Deep/Inner"); l.setScope("starred");
            QCOMPARE(cards(l), QStringList({"album Inner 1 0", "folder Inner 1 0"})); QCOMPARE(l.starredCount(), 0); QCOMPARE(l.count(), 0);
            QCOMPARE(QDir(root + "/Deep/Inner").entryList(QDir::AllEntries | QDir::Hidden | QDir::NoDotAndDotDot), QStringList{"e.png"}); // nothing is written there

            // Smart albums
            l.setScope("all"); QVERIFY(!l.canSaveRule());
            l.setFilter({{"kind", "jpg"}}); QVERIFY(l.canSaveRule()); smart = l.createSmartAlbum(" Photos ", l.currentRule());
            const QString key = QStringLiteral("album:%1").arg(smart), topKey = QStringLiteral("album:%1").arg(top);
            l.setFilter({}); l.setScope(key); QCOMPARE(l.count(), 4); QVERIFY(l.scopeSmart());
            l.addIds(smart, {1, 2}); QCOMPARE(countOf(l, smart), 4);
            picture(root + "/new.jpg"); l.rescan(); settle(l); QTRY_COMPARE(l.count(), 5); QCOMPARE(countOf(l, smart), 5);
            const auto within = [&] { return l.place(key)["rule"].toMap()["within"].toString(); };
            QVariantMap r = l.place(key)["rule"].toMap(); r["within"] = topKey; l.setRule(smart, r); QCOMPARE(l.count(), 4);
            r["within"] = key; l.setRule(smart, r); QCOMPARE(within(), topKey);
            const int second = l.createSmartAlbum("Second", {{"search", "a.jpg"}, {"within", key}}); QCOMPARE(countOf(l, second), 1);
            r["within"] = QStringLiteral("album:%1").arg(second); l.setRule(smart, r); QCOMPARE(within(), topKey);
            l.deleteAlbum(second);
            l.setStart("albums");
        }
        {
            Library l(data.path());
            settle(l);
            l.goToStart(); QCOMPARE(l.scope(), "albums"); QCOMPARE(cards(l), QStringList({"album Blank 0 0", "smart Photos 4 0", "album Top 5 1"})); QVERIFY(coverOf(l, 2).contains("b.jpg"));
            l.setScope(QStringLiteral("album:%1").arg(top)); QCOMPARE(names(l), QStringList({"c.jpg", "b.jpg", "d.jpg", "a.jpg", "e.png"}));
            QFile f(data.path() + "/albums.json"); QVERIFY(f.open(QIODevice::ReadOnly)); const QByteArray text = f.readAll();
            QVERIFY(text.contains("starredFolders") && text.contains("\"cover\"") && text.contains("\"order\"") && text.contains("\"rule\""));
            l.setStart("last"); l.setScope("folder:" + root + "/Deep");
        }
        { Library l(data.path()); l.goToStart(); QCOMPARE(l.scope(), "folder:" + root + "/Deep"); settle(l); l.setStart("folder:" + root); }
        const QString moved = root + "-moved";
        QVERIFY(QDir().rename(root, moved));
        {
            Library l(data.path());
            QSignalSpy said(&l, &Library::failed);
            l.goToStart(); QTRY_COMPARE(l.scope(), "all"); QCOMPARE(said.size(), 1); QVERIFY(said[0][0].toString().contains("not connected")); QCOMPARE(l.start(), "folder:" + root);
            l.setScope("starred"); QTRY_VERIFY(l.cards().last().toMap()["away"].toBool());
            settle(l);
        }
        QVERIFY(QDir().rename(moved, root));
        {
            Library l(data.path());
            QSignalSpy said(&l, &Library::failed);
            settle(l);
            l.setStart(QStringLiteral("album:%1").arg(inner)); l.deleteAlbum(inner); l.goToStart(); QCOMPARE(l.scope(), "all"); QCOMPARE(said.size(), 1);
            l.removeFolder(root); l.setScope("starred"); QCOMPARE(l.cards().size(), 0);
        }
    }

    void selection()
    {
        QTemporaryDir pics, data;
        for (int i = 0; i < 9; ++i) picture(pics.path() + QString("/%1.png").arg(i));
        Library l(data.path());
        l.addFolder(QUrl::fromLocalFile(pics.path()));
        settle(l);
        l.toggle(2, true); // Shift with nothing selected sets the start
        l.toggle(5, true);
        QCOMPARE(l.selected(), 4);
        l.toggle(3, false);
        QCOMPARE(l.selected(), 3);
        QVERIFY(!l.isSelected(3));
        l.selectAll();
        QCOMPARE(l.selected(), 9);
        l.setSearch("4.png");
        QCOMPARE(l.selected(), 1); // what is hidden is not selected
        l.setScope("starred");
        QCOMPARE(l.selected(), 0);
    }

    void newFileAppears()
    {
        QTemporaryDir pics, data;
        picture(pics.path() + "/a.png");
        Library l(data.path());
        l.addFolder(QUrl::fromLocalFile(pics.path()));
        settle(l);
        QCOMPARE(l.total(), 1);
        picture(pics.path() + "/b.png");
        QTRY_COMPARE_WITH_TIMEOUT(l.total(), 2, 8000);
    }

    // The same cases as in ../mac/Tests/main.swift.
    void filters()
    {
        for (const QString c : {"2024|2024-01-01|2024-12-31", "2024-02|2024-02-01|2024-02-29", "2024-12|2024-12-01|2024-12-31", "2024-07-15|2024-07-15|2024-07-15", "15. 7. 2024|2024-07-15|2024-07-15", "7/2024|2024-07-01|2024-07-31", " 2024 |2024-01-01|2024-12-31", "2023-02-29||", "24||", "yesterday||", "2024-07-15-3||", "-2024||"}) {
            const QStringList p = c.split('|');
            const auto day = [&](bool end) { const auto d = Filter::date(p[0], end); return d ? QDateTime::fromMSecsSinceEpoch(*d, QTimeZone::UTC).date().toString(Qt::ISODate) : QString(); };
            QCOMPARE(day(false), p[1]);
            QCOMPARE(day(true), p[2]);
        }
        QCOMPARE(*Filter::date("2024-07-15", true) - *Filter::date("2024-07-15", false), 86399999);
        QCOMPARE(*Filter::number("2,5"), 2.5);
        for (const char *n : {"-1", "nan", "x"}) QVERIFY(!Filter::number(n));
        Picture p;
        p.path = "/a/b.JPEG"; p.camera = "Pixel 9"; p.bytes = 2500000; p.width = 4000; p.height = 3000; p.taken = ms(2024, 7, 15);
        const auto passes = [&](const QVariantMap &f) { return Filter(f).passes(p); };
        QVERIFY(passes({{"from", "2024"}, {"to", "2024"}}) && !passes({{"from", "2025"}}) && !passes({{"to", "2024-06"}}));
        QVERIFY(passes({{"minSize", "2,5"}, {"maxSize", "2.5"}}) && !passes({{"minSize", "3"}}) && !passes({{"maxSize", "2"}}));
        QVERIFY(passes({{"minMp", "12"}, {"maxMp", "12"}}) && !passes({{"minMp", "13"}}) && !passes({{"maxMp", "11"}}));
        QVERIFY(passes({{"kind", "jpg"}, {"camera", "Pixel 9"}, {"shape", "landscape"}}));
        QVERIFY(!passes({{"kind", "png"}}) && !passes({{"camera", "Pixel"}}) && !passes({{"shape", "portrait"}}) && !passes({{"starred", true}}));
        const Filter f({{"from", "soon"}, {"minSize", "1"}, {"shape", "square"}});
        QCOMPARE(f.active(), 2);
        QCOMPARE(f.wrong(), QStringList("from"));
    }

    void sorting()
    {
        QTemporaryDir pics, data;
        const auto day = [](int d) { return QDateTime::fromSecsSinceEpoch(1700000000 + d * 86400); };
        for (const auto &[n, d] : {std::pair{"img 10.png", 3}, {"img 9.jpg", 1}, {"Img 2.png", 2}}) {
            picture(pics.path() + "/" + n);
            QFile f(pics.path() + "/" + n);
            QVERIFY(f.open(QIODevice::ReadWrite) && f.setFileTime(day(d), QFileDevice::FileModificationTime));
        }
        {
            Library l(data.path());
            l.addFolder(QUrl::fromLocalFile(pics.path()));
            settle(l);
            const auto names = [&] { QStringList out; for (int i = 0; i < l.count(); ++i) out << l.info(i)["name"].toString(); return out; };
            l.setSort("name");
            QVERIFY(l.ascending());
            QCOMPARE(names(), QStringList({"Img 2.png", "img 9.jpg", "img 10.png"}));
            l.setAscending(false);
            QCOMPARE(names(), QStringList({"img 10.png", "img 9.jpg", "Img 2.png"}));
            l.setSort("modified");
            QCOMPARE(names(), QStringList({"img 10.png", "Img 2.png", "img 9.jpg"}));
            l.setAscending(true);
            l.setGroup("day");
            QCOMPARE(l.headingCount(), 3);
            QCOMPARE(names(), QStringList({"img 9.jpg", "Img 2.png", "img 10.png"}));
            l.setGroup("none");
            l.setSort("kind");
            QCOMPARE(names(), QStringList({"img 9.jpg", "Img 2.png", "img 10.png"}));
            for (const char *s : {"created", "added", "size", "dimensions", "taken"}) { l.setSort(s); QCOMPARE(l.count(), 3); QVERIFY(!l.ascending()); }
            l.setSort("name");
            picture(pics.path() + "/img 9a.png");
            l.rescan();
            QTRY_COMPARE(l.total(), 4);
            QCOMPARE(names(), QStringList({"Img 2.png", "img 9.jpg", "img 9a.png", "img 10.png"}));
        }
        // An index from before the date of creation was kept gets it at the next look.
        const auto sql = [&](const QString &q) {
            QVariant out;
            {
                auto db = QSqlDatabase::addDatabase("QSQLITE", "old");
                db.setDatabaseName(data.path() + "/library.sqlite");
                if (db.open()) { QSqlQuery r(db); if (r.exec(q)) out = r.next() ? r.value(0) : QVariant(true); }
            }
            QSqlDatabase::removeDatabase("old");
            return out;
        };
        QVERIFY(sql("ALTER TABLE pictures DROP COLUMN created").toBool());
        {
            Library l(data.path());
            QCOMPARE(l.sort(), "name");
            settle(l);
            QCOMPARE(l.scanned(), 0);
        }
        QCOMPARE(sql("SELECT count(*) FROM pictures WHERE created > 0").toInt(), 4);
    }

    void looksByTheClock()
    {
        const int before = std::exchange(Library::lookEvery, 200);
        QTemporaryDir pics, data;
        picture(pics.path() + "/a.png");
        Library l(data.path());
        l.addFolder(QUrl::fromLocalFile(pics.path()));
        settle(l);
        int looks = 0;
        connect(&l, &Library::scanChanged, this, [&] { looks += l.scanning(); });
        QTRY_VERIFY_WITH_TIMEOUT(looks >= 2, 5000);
        l.setAutoLook(false);
        settle(l);
        QTest::qWait(300);
        looks = 0;
        picture(pics.path() + "/b.png");
        QTest::qWait(2200);
        QCOMPARE(looks, 0);
        l.rescan();
        QTRY_COMPARE(l.total(), 2);
        Library::lookEvery = before;
    }

    // A folder that another computer writes to: BAMBOO_REMOTE=<empty folder>, then put a picture there from elsewhere.
    void remoteFolder()
    {
        const QString remote = qEnvironmentVariable("BAMBOO_REMOTE");
        if (remote.isEmpty()) QSKIP("BAMBOO_REMOTE is not set");
        const int before = std::exchange(Library::lookEvery, 3000);
        QTemporaryDir data;
        Library l(data.path());
        l.addFolder(QUrl::fromLocalFile(remote));
        settle(l);
        QCOMPARE(l.total(), 0);
        QTRY_COMPARE_WITH_TIMEOUT(l.total(), 1, 40000);
        Library::lookEvery = before;
    }

    void trashAndBack()
    {
        QTemporaryDir pics(QDir::homePath() + "/.bamboo-test-XXXXXX"), data; // a disk for temporary files may have no Trash
        const QString root = QDir(pics.path()).absolutePath();
        for (const char *n : {"a.png", "b.png", "In/c.png"}) picture(root + "/" + n);
        Library l(data.path());
        QSignalSpy trashed(&l, &Library::trashed), refused(&l, &Library::cannotTrash), failed(&l, &Library::failed), restored(&l, &Library::restored);
        l.addFolder(QUrl::fromLocalFile(root));
        settle(l);
        const int album = l.createAlbum("Kept", 0);
        l.addToAlbum(album, find(l, "a.png"));
        l.star(find(l, "a.png"));
        const QDateTime time = QFileInfo(root + "/a.png").lastModified();
        l.toggle(find(l, "a.png"), false);
        l.toggle(find(l, "c.png"), false);
        l.rescan(); // a scan that runs meanwhile must not bring them back
        l.trash();
        QTRY_COMPARE(trashed.size() + refused.size(), 1);
        QCOMPARE(refused.size(), 0);
        QCOMPARE(l.total(), 1);
        QVERIFY(!QFile::exists(root + "/a.png") && !QFile::exists(root + "/In/c.png") && QFile::exists(root + "/b.png"));
        QCOMPARE(l.selected(), 0);
        settle(l);
        QTest::qWait(50);
        QCOMPARE(l.total(), 1);
        QCOMPARE(l.albumRows()[0].toMap()["count"].toInt(), 0);
        QVERIFY(l.canUndo());
        l.undo();
        QTRY_COMPARE(restored.size(), 1);
        QCOMPARE(l.total(), 3);
        QCOMPARE(l.starredCount(), 1);
        QCOMPARE(l.albumRows()[0].toMap()["count"].toInt(), 1);
        QVERIFY(QFileInfo(root + "/a.png").lastModified() == time);
        QVERIFY(!l.canUndo());

        // Another file has taken the place: it is not written over.
        l.trash(find(l, "b.png"));
        QTRY_COMPARE(trashed.size(), 2);
        picture(root + "/b.png", 10, 10);
        l.undo();
        QTRY_COMPARE(failed.size(), 1);
        QCOMPARE(QImage(root + "/b.png").width(), 10);
    }

    // ---- copies

    static void bytes(const QString &path, const QByteArray &what, qint64 age = 0)
    {
        QDir().mkpath(QFileInfo(path).path());
        QFile f(path);
        QVERIFY(f.open(QIODevice::ReadWrite | QIODevice::Truncate) && f.write(what) == what.size() && f.flush());
        QVERIFY(f.setFileTime(QDateTime::currentDateTime().addDays(-age), QFileDevice::FileModificationTime));
    }
    static QByteArray png(int w, QColor c, qsizetype size) // with something behind the picture, to choose its size
    {
        QImage i(w, 40, QImage::Format_RGB32);
        i.fill(c);
        QByteArray out;
        QBuffer b(&out);
        b.open(QIODevice::WriteOnly);
        i.save(&b, "PNG");
        return out.leftJustified(size, 'x');
    }
    static void searched(Library &l) { settle(l); QTRY_VERIFY_WITH_TIMEOUT(!l.copySearch() && !l.comparing(), 20000); }
    static QString state(Library &l, const QString &name) { const int i = find(l, name); return i < 0 ? QStringLiteral("none") : l.info(i).value("copy").toString(); }

    void copiesAreFound()
    {
        QTemporaryDir pics, data;
        const QString root = QDir(pics.path()).canonicalPath();
        const QByteArray one = png(60, Qt::red, 300000);
        QByteArray end = one, begin = one;
        end[end.size() - 1] = 'y'; // the same size and the same beginning
        begin[begin.size() / 100] = 'y';
        bytes(root + "/A/one.png", one, 5);
        bytes(root + "/B/one (1).png", one, 9); // older, but its name says what it is
        bytes(root + "/B/other.png", one, 3);
        bytes(root + "/end.png", end, 5);
        bytes(root + "/begin.png", begin, 5);
        bytes(root + "/small.png", png(50, Qt::blue, 4000), 2);
        bytes(root + "/small copy.png", png(50, Qt::blue, 4000), 2);
        QVERIFY(QFile::link(root + "/end.png", root + "/link.png"));
        {
            Library l(data.path());
            l.addFolder(QUrl::fromLocalFile(root));
            searched(l);
            QCOMPARE(l.spare(), 0); // nothing is read before anybody asks
            l.setScope("duplicates");
            searched(l);
            QCOMPARE(l.spare(), 3);
            QCOMPARE(l.count(), 5);
            QCOMPARE(l.headingCount(), 2);
            QCOMPARE(state(l, "one.png"), "stays");
            QCOMPARE(state(l, "one (1).png"), "goes");
            QCOMPARE(state(l, "other.png"), "goes");
            QCOMPARE(state(l, "small.png"), "stays");
            QCOMPARE(state(l, "end.png"), "none");
            QCOMPARE(l.heading(0).value("pos").toDouble() < l.rect(0).y(), true);
            l.setSearch("other"); // a search shows the whole group, not a copy without the one that stays
            QCOMPARE(l.count(), 3);
            QCOMPARE(l.shownSpare(), 2);
            l.setSearch({});
            l.keepCopy(find(l, "other.png"));
            QCOMPARE(state(l, "other.png"), "stays");
            QCOMPARE(state(l, "one.png"), "goes");
            l.keepAllCopies(find(l, "small.png"));
            QCOMPARE(state(l, "small copy.png"), "stays");
            QCOMPARE(l.spare(), 2);
            // Ticks: more may stay, one always does.
            l.tickCopy(find(l, "one.png"));
            QCOMPARE(state(l, "one.png") + state(l, "other.png") + state(l, "one (1).png"), "staysstaysgoes");
            QCOMPARE(l.spare(), 1);
            const int where = find(l, "one.png");
            l.tickCopy(where);
            QCOMPARE(find(l, "one.png"), where); // the row does not jump away
            QSignalSpy refused(&l, &Library::failed);
            l.tickCopy(find(l, "other.png"));
            QCOMPARE(state(l, "other.png"), "stays");
            QCOMPARE(refused.size(), 1);
            QCOMPARE(l.spare(), 2);
            l.tickCopy(find(l, "one (1).png"));
            l.setSort("name");
            l.setScope("all");
            l.setScope("duplicates");
            QCOMPARE(l.info(l.count() - 1).value("name").toString().startsWith("small"), true); // those that stay whole are at the end
        }
        Library l(data.path()); // remembered, without reading again
        QCOMPARE(l.spare(), 1);
        l.setScope("duplicates");
        QCOMPARE(state(l, "other.png") + state(l, "one (1).png") + state(l, "one.png"), "staysstaysgoes");
        l.tickCopy(find(l, "one (1).png"));
        searched(l);
        bytes(root + "/B/other.png", png(60, Qt::green, 300000), 1); // changed: not a copy any more
        l.rescan();
        searched(l);
        QCOMPARE(state(l, "other.png"), "none");
        QCOMPARE(l.spare(), 1);
        QCOMPARE(state(l, "one.png"), "stays");
    }

    void copiesOfAFolder()
    {
        QTemporaryDir pics, data;
        const QString root = QDir(pics.path()).canonicalPath();
        for (const char *n : {"A/a.png", "B/a.png"}) bytes(root + "/" + n, png(60, Qt::red, 200000), 5);
        for (const char *n : {"B/b.png", "C/b.png"}) bytes(root + "/" + n, png(60, Qt::blue, 210000), 5);
        const QString a = "folder:" + root + "/A", b = "folder:" + root + "/B", c = "folder:" + root + "/C";
        {
            Library l(data.path());
            l.addFolder(QUrl::fromLocalFile(root));
            settle(l);
            l.setScope(a);
            QCOMPARE(l.folderCopies(), 0);
            const double top = l.rect(0).y();
            l.findCopies(root + "/A");
            searched(l);
            QCOMPARE(l.scope(), "duplicates:" + root + "/A");
            QCOMPARE(l.count(), 2); // also the one that lies elsewhere
            QCOMPARE(l.spare(), 1); // nothing else was read
            l.setScope(a);
            QCOMPARE(l.folderCopies(), 1);
            QVERIFY(l.rect(0).y() > top && l.rect(0).y() >= 58);
            l.setGroup("folder");
            const double titled = l.rect(0).y();
            l.hideCopies();
            QCOMPARE(l.rect(0).y(), titled); // beside a title it takes no room
            l.findCopies(root + "/A");
            searched(l);
            l.setScope(a);
            l.setGroup("none");
            QCOMPARE(l.folderCopies(), 1);
            l.hideCopies();
            QCOMPARE(l.folderCopies(), 0);
            QCOMPARE(l.rect(0).y(), top);
            l.setScope(b);
            QCOMPARE(l.folderCopies(), 1); // hidden only there
            l.findCopies();
            searched(l);
            QCOMPARE(l.spare(), 2);
            l.setScope("folder:" + root);
            QCOMPARE(l.folderCopies(), 2);
            // By "Include Subfolders": the number, the place behind it, and what is hidden.
            QVERIFY(l.folderCopiesDeep());
            l.setSubfolders(false);
            QCOMPARE(l.folderCopies(), 0); // no picture lies in the folder itself
            l.findCopies(root);
            searched(l);
            QCOMPARE(l.count(), 0);
            l.setSubfolders(true);
            searched(l);
            QCOMPARE(l.count(), 4);
            l.setScope(c);
            QVERIFY(l.folderCopies() == 1 && !l.folderCopiesDeep()); // it has none
            l.setScope("folder:" + root);
            l.hideCopies(); // for all below
            l.setScope(c);
            QCOMPARE(l.folderCopies(), 0);
            l.findCopies(root);
            searched(l);
            l.setScope(c);
            QCOMPARE(l.folderCopies(), 1);
            QSignalSpy renamed(&l, &Library::folderRenamed);
            l.renameFolder(root + "/A", "Z");
            QTRY_COMPARE(renamed.size(), 1);
            settle(l);
        }
        Library l(data.path());
        l.setScope("folder:" + root + "/Z");
        QCOMPARE(l.count(), 1);
        QCOMPARE(l.folderCopies(), 0); // still hidden, under the new name
        l.findCopies(root + "/Z"); // looking for them brings the line back
        searched(l);
        l.setScope("folder:" + root + "/Z");
        QCOMPARE(l.folderCopies(), 1);
        l.setScope("duplicates");
        l.keepAllCopies(find(l, "a.png"));
        l.setScope(c);
        QCOMPARE(l.folderCopies(), 1);
        l.setScope("folder:" + root + "/Z");
        QCOMPARE(l.folderCopies(), 0);
    }

    void onePathIsNotACopy()
    {
        QTemporaryDir pics;
        const QString root = QDir(pics.path()).canonicalPath();
        bytes(root + "/a.png", png(60, Qt::red, 200000), 5);
        bytes(root + "/b.png", png(60, Qt::red, 200000), 5);
        QVERIFY(Copies::certain(root + "/a.png", root + "/b.png"));
        QVERIFY(!Copies::certain(root + "/a.png", root + "/a.png"));
        QVERIFY(!Copies::certain(root + "/a.png", root + "/none.png"));
#ifndef Q_OS_WIN
        QVERIFY(QDir().mkpath(root + "/real") && QFile::link(root + "/real", root + "/again"));
        bytes(root + "/real/c.png", png(60, Qt::red, 200000), 5);
        QVERIFY(!Copies::certain(root + "/real/c.png", root + "/again/c.png"));
        QVERIFY(!link((root + "/a.png").toUtf8(), (root + "/hard.png").toUtf8()));
        QVERIFY(!Copies::certain(root + "/a.png", root + "/hard.png"));
        QTemporaryDir data; // the search leaves the second path out too
        Library l(data.path());
        l.addFolder(QUrl::fromLocalFile(root));
        settle(l);
        l.setScope("duplicates");
        searched(l);
        for (int i = 0; i < l.count(); ++i) QVERIFY(!(find(l, "hard.png") >= 0 && find(l, "a.png") >= 0));
#endif
        // One share connected at two places: BAMBOO_TWO_PATHS=<file there>|<the same file here>
        if (const QStringList two = qEnvironmentVariable("BAMBOO_TWO_PATHS").split('|'); two.size() == 2) {
            QVERIFY(text(two[0]).size() > 0 && text(two[0]) == text(two[1]));
            QVERIFY(!Copies::certain(two[0], two[1]));
            qInfo("two paths to one file are told apart from a copy");
        }
    }

    void copiesGo()
    {
        QTemporaryDir pics(QDir::homePath() + "/.bamboo-test-XXXXXX"), data;
        const QString root = QDir(pics.path()).absolutePath();
        for (const char *n : {"a.png", "In/a (1).png", "In/a (2).png"}) bytes(root + "/" + n, png(60, Qt::red, 200000), 5);
        for (const char *n : {"b.png", "In/b (1).png"}) bytes(root + "/" + n, png(60, Qt::blue, 3000), 5);
        picture(root + "/c.png");
        Library l(data.path());
        QSignalSpy trashed(&l, &Library::trashed), failed(&l, &Library::failed), restored(&l, &Library::restored);
        l.addFolder(QUrl::fromLocalFile(root));
        settle(l);
        const int album = l.createAlbum("Kept", 0), both = l.createAlbum("Both", 0);
        l.addToAlbum(album, find(l, "a (1).png"));
        l.addToAlbum(both, find(l, "a.png"));
        l.addToAlbum(both, find(l, "a (2).png"));
        l.star(find(l, "a (2).png"));
        l.setScope(QStringLiteral("album:%1").arg(album));
        l.setCover(album, 0);
        l.setScope("duplicates");
        searched(l);
        const int kept = l.info(find(l, "a.png")).value("id").toInt(), gone = l.info(find(l, "a (1).png")).value("id").toInt();
        QCOMPARE(l.shownSpare(), 3);
        l.trashCopies();
        QTRY_COMPARE(trashed.size(), 1);
        QCOMPARE(trashed[0][0].toInt(), 3);
        QVERIFY(QFile::exists(root + "/a.png") && QFile::exists(root + "/b.png") && QFile::exists(root + "/c.png"));
        QVERIFY(QDir(root + "/In").entryList(QDir::Files).isEmpty());
        QCOMPARE(l.count(), 0);
        QCOMPARE(l.spare(), 0);
        const auto in = [&](int a) { l.setScope(QStringLiteral("album:%1").arg(a)); QSet<QString> s; for (int i = 0; i < l.count(); ++i) s << l.info(i).value("name").toString(); return s; };
        QCOMPARE(in(album), QSet<QString>{"a.png"}); // what the copies had
        QCOMPARE(in(both), QSet<QString>{"a.png"});
        QCOMPARE(l.starredCount(), 1);
        QCOMPARE(l.place(QStringLiteral("album:%1").arg(album)).value("cover").toInt(), kept);
        { Library again(data.path()); QCOMPARE(again.starredCount(), 1); QCOMPARE(again.albumTree()[1].toMap()["count"].toInt(), 1); } // written down
        l.undo();
        QTRY_COMPARE(restored.size(), 1);
        QCOMPARE(l.total(), 6);
        QCOMPARE(l.starredCount(), 1);
        QCOMPARE(in(album), QSet<QString>{"a (1).png"}); // and each has its own again
        QCOMPARE(in(both), (QSet<QString>{"a.png", "a (2).png"}));
        QCOMPARE(l.place(QStringLiteral("album:%1").arg(album)).value("cover").toInt(), gone);

        // Everything selected: one of each still stays.
        l.setScope("duplicates");
        searched(l);
        QCOMPARE(l.count(), 5);
        l.selectAll();
        l.trash();
        QTRY_COMPARE(trashed.size(), 2);
        QCOMPARE(trashed[1][0].toInt(), 3);
        QVERIFY(QFile::exists(root + "/a.png") && QFile::exists(root + "/b.png"));
        l.undo();
        QTRY_COMPARE(restored.size(), 2);
        // The proposed one itself can go; another one stays then.
        searched(l);
        l.trash(find(l, "b.png"));
        QTRY_COMPARE(trashed.size(), 3);
        QVERIFY(!QFile::exists(root + "/b.png") && QFile::exists(root + "/In/b (1).png"));
        l.undo();
        QTRY_COMPARE(restored.size(), 3);

        // Changed behind the back of the index, with the same size and time: only reading it again can tell.
        searched(l);
        QCOMPARE(l.shownSpare(), 3);
        const QString path = root + "/In/a (1).png";
        QByteArray other = png(60, Qt::red, 200000);
        other[150000] = 'y';
        const QDateTime time = QFileInfo(path).lastModified();
        { QFile f(path); QVERIFY(f.open(QIODevice::ReadWrite) && f.write(other) == other.size() && f.flush() && f.setFileTime(time, QFileDevice::FileModificationTime)); }
        QVERIFY(QFile::remove(root + "/b.png")); // and here the one that should stay is gone
        l.trashCopies();
        QTRY_COMPARE(trashed.size(), 4);
        QCOMPARE(trashed[3][0].toInt(), 1);
        QCOMPARE(failed.size(), 1);
        QVERIFY2(QFile::exists(path) && QFile::exists(root + "/a.png") && QFile::exists(root + "/In/b (1).png") && !QFile::exists(root + "/In/a (2).png"), qPrintable(failed[0][0].toString()));
        searched(l);
    }

    // ---- what must never be lost

    static QByteArray text(const QString &path) { QFile f(path); return f.open(QIODevice::ReadOnly) ? f.readAll() : QByteArray(); }
    static void sql(const QString &folder, const QStringList &what)
    {
        {
            QSqlDatabase db = QSqlDatabase::addDatabase("QSQLITE", "other");
            db.setDatabaseName(folder + "/library.sqlite");
            QVERIFY(db.open());
            for (const QString &w : what) { QSqlQuery q(db); QVERIFY2(q.exec(w), qPrintable(w)); }
        }
        QSqlDatabase::removeDatabase("other");
    }

    void damagedLibrary()
    {
        QTemporaryDir pics, data;
        picture(pics.path() + "/a.png");
        {
            Library l(data.path());
            l.addFolder(QUrl::fromLocalFile(pics.path()));
            settle(l);
            l.addToAlbum(l.createAlbum("Dear", 0), 0);
            l.star(0);
        }
        const QByteArray kept = text(data.path() + "/albums.json");
        QVERIFY(kept.contains("Dear") && kept.contains("starredPictures") && kept.count("a.png") == 2);
        for (const char *end : {"", "-wal", "-shm"}) QFile::remove(data.path() + "/library.sqlite" + end);
        {
            QFile f(data.path() + "/library.sqlite");
            QVERIFY(f.open(QIODevice::WriteOnly));
            f.write(QByteArray(20000, 'x'));
        }
        {
            Library l(data.path());
            QSignalSpy failed(&l, &Library::failed);
            QVERIFY(!l.problem().isEmpty());
            QCOMPARE(l.createAlbum("New", 0), 0);
            QCOMPARE(failed.size(), 1);
            QCOMPARE(text(data.path() + "/albums.json"), kept);
        }
        // The broken one is thrown away: the text of the old albums is put aside before anything is written over it.
        QVERIFY(QFile::remove(data.path() + "/library.sqlite"));
        Library l(data.path());
        QVERIFY(l.problem().isEmpty() && l.createAlbum("New", 0) > 0);
        const QStringList old = QDir(data.path()).entryList({"albums-before-*.json"});
        QCOMPARE(old.size(), 1);
        QCOMPARE(text(data.path() + '/' + old[0]), kept);
    }

    void failedWrite()
    {
        QTemporaryDir pics, data;
        picture(pics.path() + "/a.png");
        Library l(data.path());
        l.addFolder(QUrl::fromLocalFile(pics.path()));
        settle(l);
        const int album = l.createAlbum("One", 0);
        const QString no = "BEGIN SELECT RAISE(ABORT, 'the disk is full'); END";
        sql(data.path(), {"CREATE TRIGGER t1 BEFORE UPDATE OF starred ON pictures " + no, "CREATE TRIGGER t2 BEFORE INSERT ON album_pictures " + no, "CREATE TRIGGER t3 BEFORE INSERT ON pictures " + no});
        QSignalSpy failed(&l, &Library::failed);
        l.star(0);
        QCOMPARE(failed.size(), 1);
        QVERIFY(failed[0][0].toString().contains("the disk is full"));
        QCOMPARE(l.starredCount(), 0); // not shown as if it was saved
        l.addToAlbum(album, 0);
        QCOMPARE(failed.size(), 2);
        QCOMPARE(l.albumRows()[0].toMap()["count"].toInt(), 0);
        picture(pics.path() + "/b.png");
        l.rescan();
        settle(l);
        QTRY_COMPARE(failed.size(), 3);
        QCOMPARE(l.total(), 1);
        sql(data.path(), {"DROP TRIGGER t1", "DROP TRIGGER t2", "DROP TRIGGER t3"});
        l.rescan();
        settle(l);
        QTRY_COMPARE(l.total(), 2);
        l.star(find(l, "a.png"));
        QCOMPARE(l.starredCount(), 1);
        QCOMPARE(failed.size(), 3);
    }

    void orderKeepsWhatIsAway()
    {
        QTemporaryDir pics, data;
        const QString root = QDir(pics.path()).absolutePath();
        for (const char *n : {"a", "b", "c", "d"}) picture(root + '/' + n + ".png");
        Library l(data.path());
        l.addFolder(QUrl::fromLocalFile(root));
        settle(l);
        l.setSort("name"); l.setAscending(true);
        const int album = l.createAlbum("Own", 0);
        l.selectAll();
        l.addToAlbum(album, -1);
        l.clearSelection();
        l.setScope(QString("album:%1").arg(album));
        l.setOwnOrder(true);
        const auto names = [&] { QString s; for (int i = 0; i < l.count(); ++i) s += l.info(i)["name"].toString().left(1); return s; };
        QCOMPARE(names(), "abcd");
        QVERIFY(QFile::rename(root + "/b.png", root + "/b.away"));
        l.rescan(); settle(l); QTRY_COMPARE(names(), "acd");
        l.moveTo(l.dragIds(2), 0, false); // d to the front
        QCOMPARE(names(), "dac");
        QVERIFY(QFile::rename(root + "/b.away", root + "/b.png"));
        l.rescan(); settle(l); QTRY_COMPARE(names(), "dabc");

        // The number of a deleted album is not given to a new one.
        l.deleteAlbum(album);
        QVERIFY(l.createAlbum("Next", 0) > album);
    }

    void readAgain()
    {
        QTemporaryDir pics, data;
        const QString root = QDir(pics.path()).absolutePath(), place = root + QString::fromUtf8("/Dovolená ěšč");
        picture(root + "/x.jpg");
        {
            auto i = Exiv2::ImageFactory::open((root + "/x.jpg").toStdString());
            Exiv2::ExifData e;
            e["Exif.Photo.DateTimeOriginal"] = "2011:07:15 10:20:30";
            e["Exif.Image.Model"] = "Test Camera";
            i->setExifData(e);
            i->writeMetadata();
        }
        QVERIFY(QDir().mkpath(place) && QFile::rename(root + "/x.jpg", place + QString::fromUtf8("/žluť.jpg")));
        Library l(data.path());
        l.addFolder(QUrl::fromLocalFile(root));
        settle(l);
        QCOMPARE(l.info(0)["camera"].toString(), "Test Camera");
        QVERIFY(l.info(0)["when"].toString().contains("2011"));
#ifdef Q_OS_UNIX
        const QString shut = root + "/shut.png";
        picture(shut);
        QVERIFY(QFile::setPermissions(shut, {}));
        if (!QFile(shut).open(QIODevice::ReadOnly)) { // root reads everything
            l.rescan(); settle(l); QTRY_COMPARE(l.total(), 2);
            QVERIFY(!l.info(find(l, "shut.png"))["readable"].toBool());
            QVERIFY(QFile::setPermissions(shut, QFile::ReadOwner | QFile::WriteOwner));
            l.rescan(); settle(l); QTRY_VERIFY(l.info(find(l, "shut.png"))["readable"].toBool());
        }
#endif
        QCOMPARE(folderOf("/a/b.png"), "/a");
        QCOMPARE(folderOf("/b.png"), "/");
        QCOMPARE(folderOf("E:/b.png"), "E:/");
        QCOMPARE(folderOf("E:/a/b.png"), "E:/a");
    }

    void renameAFolder()
    {
        QTemporaryDir pics, data;
        const QString root = QDir(pics.path()).absolutePath() + "/Fotky ěšč";
        for (const char *n : {"Trip/a.png", "Trip/b.png", "Trip/Day/c.png", "Trip2/d.png", "e.png"}) picture(root + '/' + n);
        const QByteArray bytes = text(root + "/Trip/a.png");
        int album = 0, smart = 0, a = 0;
        {
            Library l(data.path());
            QSignalSpy failed(&l, &Library::failed), renamed(&l, &Library::folderRenamed);
            std::vector<Library::Moved> moved;
            l.onMoved = [&](const auto &m) { moved = m; };
            const auto done = [&](int n) { QTRY_COMPARE(renamed.size() + failed.size(), n); settle(l); };
            l.addFolder(QUrl::fromLocalFile(root));
            settle(l);
            QCOMPARE(l.total(), 5);
            album = l.createAlbum("One", 0);
            a = l.info(find(l, "a.png"))["id"].toInt();
            l.star(find(l, "a.png"));
            l.addToAlbum(album, find(l, "a.png"));
            l.addToAlbum(album, find(l, "c.png"));
            l.setCover(album, find(l, "a.png"));
            l.starPlace("folder:" + root + "/Trip");
            l.starPlace("folder:" + root + "/Trip/Day");
            l.hideSection("folder:" + root + "/Trip/Day", true);
            l.setStart("folder:" + root + "/Trip");
            smart = l.createSmartAlbum("Smart", {{"within", "folder:" + root + "/Trip/Day"}, {"search", ""}, {"filter", QVariantMap{}}});
            QVERIFY(smart > 0);
            l.setScope("folder:" + root + "/Trip");
            QCOMPARE(l.count(), 3);
            l.toggle(find(l, "a.png"), false);

            // Nothing is ever written over, not even an empty folder.
            l.renameFolder(root + "/Trip", "Trip2");
            done(1);
            QVERIFY(QDir().mkdir(root + "/Empty"));
            l.renameFolder(root + "/Trip", "Empty");
            done(2);
            for (const char *bad : {".hidden", "a/b", "..", "@eaDir"}) l.renameFolder(root + "/Trip", bad);
            QCOMPARE(failed.size(), 6);
            QVERIFY(QFile::exists(root + "/Trip/a.png") && QFile::exists(root + "/Trip2/d.png") && QDir(root + "/Empty").isEmpty());
            QCOMPARE(renamed.size(), 0);
            QCOMPARE(l.count(), 3);

            // While a scan runs, and with a sign of another language
            l.rescan();
            l.renameFolder(root + "/Trip", QString::fromUtf8(" Výlet "));
            done(7);
            const QString now = root + QString::fromUtf8("/Výlet");
            QCOMPARE(renamed.size(), 1);
            QVERIFY(!QFile::exists(root + "/Trip") && text(now + "/a.png") == bytes);
            QCOMPARE(l.scope(), "folder:" + now);
            QCOMPARE(l.start(), "folder:" + now);
            QCOMPARE(l.count(), 3);
            QCOMPARE(l.total(), 5);
            QCOMPARE(l.selected(), 1);
            QCOMPARE(int(moved.size()), 3);
            QCOMPARE(l.info(find(l, "a.png"))["id"].toInt(), a);
            QVERIFY(l.info(find(l, "a.png"))["starred"].toBool());
            QVERIFY(l.place("folder:" + now)["starred"].toBool() && l.place("folder:" + now + "/Day")["starred"].toBool());
            QVERIFY(l.hiddenSections().contains("folder:" + now + "/Day"));
            QVERIFY(text(data.path() + "/albums.json").contains(QString::fromUtf8("Výlet/a.png").toUtf8()) && !text(data.path() + "/albums.json").contains("Trip/"));

            // Only capitals differ
            l.renameFolder(now, QString::fromUtf8("VÝLET"));
            done(8);
            QCOMPARE(renamed.size(), 2);
            QCOMPARE(l.count(), 3);

            // The folder of the library itself; the one inside goes with it
            l.renameFolder(root, "Fotky 2");
            done(9);
            QCOMPARE(renamed.size(), 3);
            QCOMPARE(l.roots().size(), 1);
            QVERIFY(l.roots()[0].endsWith("/Fotky 2"));
            QCOMPARE(l.total(), 5);
        }
        {
            Library l(data.path());
            settle(l);
            QCOMPARE(l.total(), 5);
            QCOMPARE(l.starredCount(), 1);
            l.setScope(QString("album:%1").arg(album));
            QCOMPARE(l.count(), 2);
            QVERIFY(l.place(QString("album:%1").arg(album))["cover"].toInt() == a);
            l.setScope(QString("album:%1").arg(smart));
            QCOMPARE(l.count(), 1);
        }
        // The program ended after the disk and before the index.
        const QString top = QDir(pics.path()).absolutePath() + "/Fotky 2", left = QDir(pics.path()).absolutePath() + "/Fotky 3";
        sql(data.path(), {QString("INSERT INTO moves(old, new) VALUES('%1', '%2')").arg(top, left)});
        QVERIFY(QDir().rename(top, left));
        {
            Library l(data.path());
            settle(l);
            QCOMPARE(l.roots(), QStringList{left});
            QCOMPARE(l.total(), 5);
            QCOMPARE(l.starredCount(), 1);

            // The index cannot be written: the folder gets its old name back.
            QSignalSpy failed(&l, &Library::failed);
            sql(data.path(), {"CREATE TRIGGER t BEFORE UPDATE OF path ON pictures BEGIN SELECT RAISE(ABORT, 'the disk is full'); END"});
            l.renameFolder(left, "Fotky 4");
            QTRY_COMPARE(failed.size(), 1);
            settle(l);
            QVERIFY(QFile::exists(left + "/e.png") && !QFile::exists(QDir(pics.path()).absolutePath() + "/Fotky 4"));
            QCOMPARE(l.total(), 5);
            sql(data.path(), {"DROP TRIGGER t"});
        }
    }

    // The library folder is somewhere else now, and only the library has to follow.
    void folderElsewhere()
    {
        QTemporaryDir pics, data;
        const QString top = QDir(pics.path()).canonicalPath(), was = top + "/Old", now = top + "/New";
        for (const char *n : {"a.png", "Trip/b.png", "Trip/Day/c.png"}) picture(was + "/" + n);
        QVERIFY(QDir().mkpath(top + "/Wrong"));
        picture(top + "/Wrong/x.png");
        int album = 0, smart = 0, a = 0;
        {
            Library l(data.path());
            l.addFolder(QUrl::fromLocalFile(was));
            settle(l);
            QCOMPARE(l.total(), 3);
            album = l.createAlbum("One", 0);
            a = l.info(find(l, "b.png"))["id"].toInt();
            l.star(find(l, "b.png"));
            l.addToAlbum(album, find(l, "b.png"));
            l.starPlace("folder:" + was + "/Trip");
            l.setStart("folder:" + was + "/Trip");
            smart = l.createSmartAlbum("Smart", {{"within", "folder:" + was + "/Trip/Day"}});
        }
        QVERIFY(QDir().rename(was, now));
        {
            Library l(data.path());
            settle(l);
            QSignalSpy relocated(&l, &Library::folderRelocated), failed(&l, &Library::failed);
            l.relocateFolder(was, QUrl::fromLocalFile(top)); // around it
            QTRY_COMPARE(failed.size(), 1);
            l.relocateFolder(was, QUrl::fromLocalFile(top + "/Wrong"));
            QTRY_COMPARE(failed.size(), 2);
            settle(l);
            l.relocateFolder(was, QUrl::fromLocalFile(top + "/None")); // no such folder
            l.relocateFolder(was + "/Trip", QUrl::fromLocalFile(now + "/Trip")); // not one of the library
            QCOMPARE(l.roots(), QStringList{was});
            QVERIFY(QFile::exists(now + "/a.png") && QFile::exists(top + "/Wrong/x.png"));
            l.relocateFolder(was, QUrl::fromLocalFile(now));
            QTRY_COMPARE(relocated.size(), 1);
            settle(l);
            QCOMPARE(failed.size(), 2);
            QCOMPARE(l.roots(), QStringList{now});
            QCOMPARE(l.total(), 3);
            QCOMPARE(l.start(), "folder:" + now + "/Trip");
        }
        for (int round = 0; round < 2; ++round) {
            Library l(data.path());
            settle(l);
            const QString here = round ? top + "/Copy" : now;
            QCOMPARE(l.roots(), QStringList{here});
            QCOMPARE(l.total(), 3);
            QCOMPARE(l.starredCount(), 1);
            l.setScope("all");
            QCOMPARE(l.info(find(l, "b.png"))["id"].toInt(), a);
            QVERIFY(l.place("folder:" + here + "/Trip")["starred"].toBool());
            l.setScope(QString("album:%1").arg(album));
            QCOMPARE(l.count(), 1);
            l.setScope(QString("album:%1").arg(smart));
            QCOMPARE(l.count(), 1);
            if (round) break;
            // A copy that is in the library already: the two become one, and the old files stay.
            for (const char *n : {"a.png", "Trip/b.png", "Trip/Day/c.png"}) { QVERIFY(QDir().mkpath(QFileInfo(top + "/Copy/" + n).path())); QVERIFY(QFile::copy(now + "/" + n, top + "/Copy/" + n)); }
            l.addFolder(QUrl::fromLocalFile(top + "/Copy"));
            settle(l);
            QCOMPARE(l.total(), 6);
            QSignalSpy relocated(&l, &Library::folderRelocated);
            l.relocateFolder(now, QUrl::fromLocalFile(top + "/Copy"));
            QTRY_COMPARE(relocated.size(), 1);
            settle(l);
            QCOMPARE(l.total(), 3);
            QVERIFY(QFile::exists(now + "/Trip/b.png"));
        }
    }

    // A whole disk ends with a slash, "E:/".
    void diskWithAnotherLetter()
    {
        QTemporaryDir data;
        QString problem;
        {
            Store s;
            QVERIFY(s.open(data.path(), &problem));
            QVERIFY(s.setRoot("E:/", true) && s.setFolderStarred("E:/Trip", true));
        }
        sql(data.path(), {"INSERT INTO pictures(path) VALUES('E:/Trip/a.png')"});
        Store s;
        QVERIFY(s.open(data.path(), &problem));
        const auto at = [&] { const auto all = s.pictures(); return all.size() == 1 ? all[0].path : QString(); };
        QVERIFY(s.moveFolder("E:/", "F:/"));
        QCOMPARE(at(), QString("F:/Trip/a.png"));
        QCOMPARE(s.roots(), QStringList{"F:/"});
        QVERIFY(s.moveFolder("F:/", "G:/Photos"));
        QCOMPARE(at(), QString("G:/Photos/Trip/a.png"));
        QVERIFY(s.moveFolder("G:/Photos", "E:/"));
        QCOMPARE(at(), QString("E:/Trip/a.png"));
        QCOMPARE(s.starredFolders(), QSet<QString>{"E:/Trip"});
    }

    void smallPicturesMoveAlong()
    {
        QTemporaryDir pics, cache;
        const QString now = pics.path() + QString::fromUtf8("/žluť/a.png"), old = pics.path() + "/old/a.png";
        picture(old, 900, 600);
        Thumbnails t(cache.path());
        const auto ask = [&](const QString &path) {
            std::unique_ptr<QQuickImageResponse> r(t.requestImageResponse(Thumbnails::url(false, 320, 77, path).section(u'/', 3), {}));
            QSignalSpy done(r.get(), &QQuickImageResponse::finished);
            if (done.isEmpty()) done.wait(5000);
            std::unique_ptr<QQuickTextureFactory> f(r->textureFactory());
            return f ? f->textureSize() : QSize();
        };
        QCOMPARE(ask(old), QSize(320, 213));
        QCOMPARE(ask(now), QSize()); // there is no such file
        Thumbnails::follow(cache.path(), old, now, 77);
        QCOMPARE(ask(now), QSize(320, 213)); // only from the disk
    }

    // Pictures are read in another process. One that breaks it must not take anything else along.
    void anotherProcessReads()
    {
        QTemporaryDir d;
        const QString in = d.path() + u'/';
        const auto write = [&](const QString &name, const QByteArray &data) { QFile f(in + name); QVERIFY(f.open(QIODevice::WriteOnly)); f.write(data); };
        for (int i = 0; i < 24; ++i) picture(in + QString::number(i) + ".png", 90 + i, 60);
        write("crash.jpg", "BAMBOO CRASH");
        write("hang.jpg", "BAMBOO HANG");
        write("bad.jpg", "\xff\xd8\xff\xe0 no picture");
        write("secret.txt", "nobody else reads this");
        write("look.jpg", "BAMBOO LOOK " + (in + "secret.txt").toUtf8());
        qputenv("BAMBOO_TEST_DECODER", "3000");
        Decoder::use(QStringLiteral(PROGRAM));
        const auto off = qScopeGuard([] { Decoder::use({}); qunsetenv("BAMBOO_TEST_DECODER"); });

        QString problem;
        const QImage one = Thumbnails::decode(in + "3.png", 4096, &problem);
        QVERIFY2(!one.isNull(), qPrintable(problem));
        QFile same(in + "3.png");
        QVERIFY(same.open(QIODevice::ReadOnly));
        QCOMPARE(one, Thumbnails::decodeFrom(same, "3.png", 4096, nullptr)); // not a pixel differs
        QCOMPARE(one.size(), QSize(93, 60));
        QCOMPARE(Thumbnails::decode(in + "0.png", 45, nullptr).size(), QSize(45, 30));
        QVERIFY(Thumbnails::decode(in + "bad.jpg", 100, &problem).isNull());
        QVERIFY(!problem.isEmpty());

        std::vector<Picture> all(27);
        for (int i = 0; i < 24; ++i) all[i].path = in + QString::number(i) + ".png";
        all[24].path = in + "crash.jpg";
        all[25].path = in + "hang.jpg";
        all[26].path = in + "bad.jpg";
        QtConcurrent::blockingMap(all, Metadata::read);
        for (int i = 0; i < 24; ++i) QCOMPARE(all[i].width, 90 + i);
        for (int i = 24; i < 27; ++i) QVERIFY(!all[i].width && !all[i].shut); // asked, and not a picture

        Picture look;
        look.path = in + "look.jpg";
        Metadata::read(look);
        qInfo() << look.camera;
#ifdef Q_OS_WIN
        QVERIFY(look.camera == "can: read" || look.camera == "can: "); // Windows still lets it read
#else
        QCOMPARE(look.camera, "can: ");
#endif
        QVERIFY(!QFile::exists(in + "secret.txt.new"));
    }

    void formatFromTheFirstBytes()
    {
        const auto of = [](const char *b, int n, const char *name) { return Metadata::format(QByteArray(b, n), QString::fromLatin1(name)); };
        QCOMPARE(of("\xff\xd8\xff\xe1", 4, "a.png"), QByteArray("jpeg"));
        QCOMPARE(of("II*\0\x08", 5, "a.tif"), QByteArray("tiff"));
        QCOMPARE(of("II*\0\x10", 5, "a.CR2"), QByteArray("cr2"));
        QCOMPARE(of("MM\0*\0", 5, "a.dng"), QByteArray("dng"));
        QCOMPARE(of("IIU\0", 4, "a.rw2"), QByteArray("rw2"));
        QCOMPARE(of("\0\0\0\x18" "ftypheic", 12, "a.jpg"), QByteArray("heic"));
        QCOMPARE(of("\0\0\0\x18" "ftypmif1", 12, "a.heic"), QByteArray());
        QCOMPARE(of("hello", 5, "a.jpg"), QByteArray());
        QCOMPARE(of("", 0, "a.jpg"), QByteArray());
        // A wrong name does not matter, a wrong content does.
        QTemporaryDir d;
        picture(d.path() + "/a.png", 90, 60);
        QVERIFY(QFile::rename(d.path() + "/a.png", d.path() + "/a.jpg"));
        Picture p;
        p.path = d.path() + "/a.jpg";
        Metadata::read(p);
        QCOMPARE(QSize(p.width, p.height), QSize(90, 60));
        QCOMPARE(Thumbnails::decode(p.path, 45, nullptr).size(), QSize(45, 30));
    }

    // The engine deletes a response in its thread once it is finished. Heard in a worker, that would be under the worker's feet.
    void previewsEndInTheirThread()
    {
        QTemporaryDir pics, cache;
        picture(pics.path() + "/a.png", 900, 600);
        std::atomic<int> elsewhere = 0, ended = 0;
        {
            Thumbnails t(cache.path());
            for (int n = 0; n < 400; ++n) {
                QQuickImageResponse *r = t.requestImageResponse(Thumbnails::url(false, 320, n % 7, pics.path() + "/a.png").section(u'/', 3), {});
                connect(r, &QQuickImageResponse::finished, r, [&, r] { if (QThread::currentThread() != r->thread()) ++elsewhere; ++ended; r->deleteLater(); }, Qt::DirectConnection);
                if (n % 3 == 0) r->cancel();
                if (n % 50 == 49) QCoreApplication::processEvents();
            }
            QTRY_COMPARE_WITH_TIMEOUT(ended.load(), 400, 20000);
            QCOMPARE(elsewhere.load(), 0);
            // Gone before the picture is ready, as when the window closes.
            for (int n = 0; n < 50; ++n) delete t.requestImageResponse(Thumbnails::url(false, 640, n, pics.path() + "/a.png").section(u'/', 3), {});
        }
        QCoreApplication::processEvents();
    }

    void movedByOthers()
    {
        QTemporaryDir pics, data;
        const QString root = QDir(pics.path()).absolutePath();
        int n = 0;
        // Each has its own size and time, as pictures of a camera have.
        const auto put = [&](const QString &name) {
            picture(root + '/' + name, 60 + n, 40);
            QFile f(root + '/' + name);
            QVERIFY(f.open(QIODevice::Append));
            f.setFileTime(QDateTime::fromMSecsSinceEpoch(1700000000000 + 100000 * n++), QFileDevice::FileModificationTime);
        };
        for (const char *f : {"Trip/a.png", "Trip/b.png", "Trip/Day/c.png", "Other/d.png", "Other/e.png", "Far/f.png"}) put(f);
        int album = 0, a = 0, d = 0;
        const auto id = [&](Library &l, const char *name) { return l.info(find(l, name))["id"].toInt(); };
        {
            Library l(data.path());
            l.addFolder(QUrl::fromLocalFile(root));
            settle(l);
            QCOMPARE(l.listed(), 5);
            a = id(l, "a.png"); d = id(l, "d.png");
            for (const char *f : {"a.png", "c.png", "d.png"}) l.star(find(l, f));
            album = l.createAlbum("One", 0);
            for (const char *f : {"a.png", "c.png"}) l.addToAlbum(album, find(l, f));
            l.starPlace("folder:" + root + "/Trip");
            l.hideSection("folder:" + root + "/Trip/Day", true);

            // The whole folder gets a new name while the program runs. It is noticed by itself, and only what changed is read.
            QVERIFY(QDir().rename(root + "/Trip", root + "/Journey"));
            QTRY_VERIFY_WITH_TIMEOUT(l.info(find(l, "a.png"))["path"].toString() == root + "/Journey/a.png" && !l.scanning(), 10000);
            QCOMPARE(l.listed(), 3); // the one above, the new one and Day
            QCOMPARE(l.total(), 6);
            QCOMPARE(l.starredCount(), 3);
            QCOMPARE(id(l, "a.png"), a);
            QVERIFY(l.place("folder:" + root + "/Journey")["starred"].toBool());
            QVERIFY(l.hiddenSections().contains("folder:" + root + "/Journey/Day"));

            // One picture goes to another folder, another one gets a new name.
            QVERIFY(QFile::rename(root + "/Other/d.png", root + "/Far/d.png"));
            QVERIFY(QFile::rename(root + "/Other/e.png", root + "/Other/new name.png"));
            QTRY_VERIFY_WITH_TIMEOUT(find(l, "new name.png") >= 0 && find(l, "e.png") < 0 && l.info(find(l, "d.png"))["path"].toString().contains("/Far/") && !l.scanning(), 10000);
            QCOMPARE(l.listed(), 2);
            QCOMPARE(id(l, "d.png"), d);
            QCOMPARE(l.total(), 6);
            QCOMPARE(l.starredCount(), 3);

            // A new picture in one folder reads this folder only.
            put("Far/g.png");
            QTRY_VERIFY_WITH_TIMEOUT(l.total() == 7 && !l.scanning(), 10000);
            QCOMPARE(l.listed(), 1);
            // A folder that goes away takes its pictures along, and a copy is no move.
            QVERIFY(QFile::copy(root + "/Far/d.png", root + "/Far/copy.png"));
            QVERIFY(QDir(root + "/Other").removeRecursively());
            QTRY_VERIFY_WITH_TIMEOUT(l.total() == 7 && find(l, "copy.png") >= 0 && !l.scanning(), 10000);
            QVERIFY(!l.info(find(l, "copy.png"))["starred"].toBool());
        }
        // The same while the program does not run
        QVERIFY(QDir().rename(root + "/Journey", root + "/Trip 2"));
        QVERIFY(QDir().mkdir(root + "/Deep") && QFile::rename(root + "/Far/d.png", root + "/Deep/d.png"));
        Library l(data.path());
        settle(l);
        QTRY_COMPARE(l.starredCount(), 3);
        QCOMPARE(l.info(find(l, "a.png"))["path"].toString(), root + "/Trip 2/a.png");
        QCOMPARE(id(l, "d.png"), d);
        QVERIFY(l.place("folder:" + root + "/Trip 2")["starred"].toBool());
        l.setScope(QString("album:%1").arg(album));
        QCOMPARE(l.count(), 2);
    }

    void oneOfASeriesIsDeleted()
    {
        QTemporaryDir pics, data;
        const QString root = QDir(pics.path()).absolutePath();
        const QDateTime when = QDateTime::fromMSecsSinceEpoch(1700000000000);
        const auto put = [&](const QString &name) { picture(root + '/' + name); QFile f(root + '/' + name); QVERIFY(f.open(QIODevice::Append)); f.setFileTime(when, QFileDevice::FileModificationTime); };
        put("1.png"); put("In/2.png");
        Library l(data.path());
        l.addFolder(QUrl::fromLocalFile(root));
        settle(l);
        l.star(find(l, "1.png"));
        for (const char *next : {"In/2.png", "In/3.png"}) { // both came with the first scan; and one that comes when the first is known to be there
            put(next);
            l.rescan(); settle(l);
        }
        QCOMPARE(l.total(), 3);
        QVERIFY(QFile::remove(root + "/1.png"));
        l.rescan(); settle(l);
        QTRY_COMPARE(l.total(), 2);
        QCOMPARE(l.starredCount(), 0);
        QVERIFY(QFile::remove(root + "/In/2.png"));
        QTRY_COMPARE_WITH_TIMEOUT(l.total(), 1, 10000);
    }

    void twinsAreNotGuessed()
    {
        QTemporaryDir pics, data;
        const QString root = QDir(pics.path()).absolutePath();
        const QDateTime when = QDateTime::fromMSecsSinceEpoch(1700000000000);
        const auto put = [&](const QString &name) { picture(root + '/' + name); QFile f(root + '/' + name); QVERIFY(f.open(QIODevice::Append)); f.setFileTime(when, QFileDevice::FileModificationTime); };
        for (const char *f : {"A/1.png", "A/2.png", "B/3.png"}) put(f);
        {
            Library l(data.path());
            l.addFolder(QUrl::fromLocalFile(root));
            settle(l);
            l.star(find(l, "1.png"));
        }
        QVERIFY(QFile::rename(root + "/A/1.png", root + "/B/x.png") && QFile::rename(root + "/A/2.png", root + "/B/y.png"));
        {
            Library l(data.path());
            settle(l);
            QCOMPARE(l.total(), 3);
            QCOMPARE(l.starredCount(), 0);
        }
        // The names tell them apart.
        QVERIFY(QFile::rename(root + "/B/x.png", root + "/1.png") && QFile::rename(root + "/B/y.png", root + "/2.png"));
        Library l(data.path());
        settle(l);
        QCOMPARE(l.total(), 3);
        QTRY_COMPARE(l.starredCount(), 1);
        QVERIFY(l.info(find(l, "1.png"))["starred"].toBool());
    }

    void odd()
    {
        QTemporaryDir pics, data;
        const QString root = QDir(pics.path()).absolutePath();
        picture(root + "/a.png");
        picture(root + "/b.jpg");
        QVERIFY(QFile::rename(root + "/b.jpg", root + "/b.odd"));
        Library l(data.path());
        QSignalSpy opened(&l, &Library::fileOpened), trashed(&l, &Library::trashed), failed(&l, &Library::failed);
        l.addFolder(QUrl::fromLocalFile(root));
        settle(l);
        // A scan does not list this one, so it must not go into the library, where the next scan would call it gone.
        l.openFile(root + "/b.odd");
        QCOMPARE(l.scope(), "opened");
        l.rescan(); settle(l);
        QVERIFY(find(l, "b.odd") >= 0);
        QCOMPARE(l.total(), 1);
        // Deleted by someone else meanwhile: nothing was moved, so there is nothing to undo.
        l.setScope("all");
        QVERIFY(QFile::remove(root + "/a.png"));
        l.trash(0);
        QTRY_COMPARE(l.total(), 0);
        QCOMPARE(trashed.size(), 0);
        QVERIFY(!l.canUndo());
        // Less than -1 is a picture that is not there any more, never the selection.
        picture(root + "/c.png"); l.rescan(); settle(l); QTRY_COMPARE(l.count(), 1);
        l.selectAll(); l.trash(-2); l.star(-2); QTest::qWait(50);
        QVERIFY(QFile::exists(root + "/c.png") && l.starredCount() == 0);
    }

    void openedFromOutside()
    {
        QTemporaryDir pics, other, data;
        const QString root = QDir(pics.path()).absolutePath(), away = QDir(other.path()).absolutePath();
        picture(root + "/a.png");
        for (const char *n : {"x.png", "y.png", "Sub/z.png"}) picture(away + "/" + n);
        {
            Library l(data.path());
            QSignalSpy opened(&l, &Library::fileOpened), failed(&l, &Library::failed);
            l.addFolder(QUrl::fromLocalFile(root));
            settle(l);
            l.openFile(away + "/y.png");
            QCOMPARE(opened.size(), 1);
            QCOMPARE(l.info(opened[0][0].toInt())["name"].toString(), "y.png");
            QTRY_COMPARE(l.count(), 2); // without the subfolder
            QCOMPARE(l.total(), 1);
            QCOMPARE(l.guestCount(), 2);
            l.star(0);
            l.selectAll();
            l.addToAlbum(l.createAlbum("Empty", 0));
            QCOMPARE(l.starredCount(), 0);
            QCOMPARE(l.albumRows()[0].toMap()["count"].toInt(), 0);
            l.setScope("all");
            QCOMPARE(l.count(), 1);
            l.rescan();
            settle(l);
            QCOMPARE(l.total(), 1);
            QVERIFY(QFile::remove(away + "/x.png"));
            l.openFile(away + "/y.png");
            QTRY_COMPARE(l.count(), 1); // read again, and no picture twice
            // Just put into a folder of the library, before any scan has seen it.
            picture(root + "/New/n.png");
            l.openFile(root + "/New/n.png");
            QCOMPARE(l.scope(), "folder:" + root + "/New");
            QCOMPARE(l.info(opened.last()[0].toInt())["name"].toString(), "n.png");
            QCOMPARE(l.total(), 2);
            l.openFile(root + "/nothing.png");
            QCOMPARE(failed.size(), 1);
        }
        Library l(data.path());
        settle(l);
        QCOMPARE(l.total(), 2); // nothing of the other folder was kept
        QCOMPARE(l.roots().size(), 1);
        l.openFile(away + "/y.png");
        l.keepGuest();
        settle(l);
        QTRY_COMPARE(l.total(), 4);
        QCOMPARE(l.roots().size(), 2);
        QCOMPARE(l.guest(), QString());
    }

    void copied()
    {
        QTemporaryDir pics, data;
        const QString root = QDir(pics.path()).absolutePath();
        picture(root + "/a ž.png", 60, 40);
        picture(root + "/b.png", 60, 40);
        Library l(data.path());
        l.addFolder(QUrl::fromLocalFile(root));
        settle(l);
        l.copy(find(l, "a ž.png"));
        const QMimeData *m = QGuiApplication::clipboard()->mimeData();
        QCOMPARE(m->urls(), QList<QUrl>{QUrl::fromLocalFile(root + "/a ž.png")});
        QVERIFY(m->hasImage());
        QCOMPARE(qvariant_cast<QImage>(m->imageData()).size(), QSize(60, 40));
        l.selectAll();
        l.copy();
        m = QGuiApplication::clipboard()->mimeData();
        QCOMPARE(m->urls().size(), 2);
        QVERIFY(!m->hasImage());
        QGuiApplication::clipboard()->clear();
    }

    void brokenPictureStays()
    {
        QTemporaryDir pics, data;
        QFile f(pics.path() + "/broken.jpg");
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write("not a picture");
        f.close();
        Library l(data.path());
        l.addFolder(QUrl::fromLocalFile(pics.path()));
        settle(l);
        QCOMPARE(l.total(), 1);
        QVERIFY(!l.info(0)["readable"].toBool());
        QString error;
        QVERIFY(Thumbnails::decode(f.fileName(), 320, &error).isNull());
        QVERIFY(!error.isEmpty());
    }
};

QTEST_MAIN(CoreTests)
#include "core_tests.moc"
