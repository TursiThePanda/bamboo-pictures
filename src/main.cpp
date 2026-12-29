#include "Glyphs.h"
#include "Decoder.h"
#include "Library.h"
#include "Updater.h"
#include "Metadata.h"
#include "Thumbnails.h"
#include "Words.h"
#include <QWheelEvent>
#include <QPointingDevice>
#include <QCommandLineParser>
#include <QCryptographicHash>
#include <QDataStream>
#include <QDir>
#include <QFileInfo>
#include <QGuiApplication>
#include <QIcon>
#include <QImageReader>
#include <QLocalServer>
#include <QLocalSocket>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>
#include <QQuickStyle>
#include <QStandardPaths>
#include <QtConcurrent>
#include <cmath>

// KDE gives its own folder dialog only to a QApplication; a QGuiApplication gets the plain one of Qt.
#ifdef Q_OS_WIN
#include <windows.h>
#include <psapi.h>
#include "WinFrame.h"
#endif
#ifdef Q_OS_LINUX
#include <QApplication>
#include <QWidget>
#include <malloc.h>
using App = QApplication;
#else
using App = QGuiApplication;
#endif

#ifdef Q_OS_LINUX
// Qt on Wayland (6.11) registers a touchpad for the gestures and no mouse, and then gives the wheel of every mouse to that touchpad.
// The wheel is known by having no phases, which fingers always have. It is sent on as what it is.
class RealWheel : public QObject
{
    QPointingDevice m_mouse{QStringLiteral("mouse"), 2, QInputDevice::DeviceType::Mouse, QPointingDevice::PointerType::Generic,
                            QInputDevice::Capability::Position | QInputDevice::Capability::Hover | QInputDevice::Capability::Scroll, 1, 3};
public:
    bool eventFilter(QObject *to, QEvent *event) override
    {
        if (event->type() != QEvent::Wheel || !to->isWindowType()) return false;
        const auto *e = static_cast<QWheelEvent *>(event);
        if (e->deviceType() != QInputDevice::DeviceType::TouchPad || e->phase() != Qt::NoScrollPhase || e->source() != Qt::MouseEventNotSynthesized) return false;
        QWheelEvent wheel(e->position(), e->globalPosition(), e->pixelDelta(), e->angleDelta(), e->buttons(), e->modifiers(), e->phase(), e->inverted(), e->source(), &m_mouse);
        wheel.setTimestamp(e->timestamp());
        QCoreApplication::sendEvent(to, &wheel);
        event->setAccepted(wheel.isAccepted());
        return true;
    }
};
#endif

// Saves what the window shows. Only for test scripts.
class Shots : public QObject
{
    Q_OBJECT
public:
    QQmlApplicationEngine *engine = nullptr;
    Q_INVOKABLE void save(const QString &file)
    {
        if (auto *w = qobject_cast<QQuickWindow *>(engine->rootObjects().value(0))) w->grabWindow().save(file);
    }
    // Two fingers on a touchpad, as Wayland reports them.
    Q_INVOKABLE void fingers(QQuickWindow *w, qreal x, qreal y, int dx, int dy, int phase)
    {
        QWheelEvent e(QPointF(x, y), w->mapToGlobal(QPointF(x, y)), QPoint(dx, dy), QPoint(dx, dy) * 8, Qt::NoButton, Qt::NoModifier, Qt::ScrollPhase(phase), false);
        QCoreApplication::sendEvent(w, &e);
    }
    Q_INVOKABLE QString folder() const { return QDir::currentPath(); }
    // Megabytes that only this program holds, and the most it ever had. Without files of the disk that the system keeps for it.
    Q_INVOKABLE QVariantList memory() const
    {
#ifdef Q_OS_WIN
        PROCESS_MEMORY_COUNTERS_EX m{};
        K32GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS *>(&m), sizeof m);
        return {double(m.PrivateUsage >> 20), double(m.PeakWorkingSetSize >> 20)};
#else
        QFile f(QStringLiteral("/proc/self/status"));
        double now = 0, most = 0;
        if (f.open(QIODevice::ReadOnly)) for (const QByteArray &l : f.readAll().split('\n')) {
            if (l.startsWith("RssAnon:")) now = l.mid(8).trimmed().split(' ').value(0).toDouble() / 1024;
            if (l.startsWith("VmHWM:")) most = l.mid(6).trimmed().split(' ').value(0).toDouble() / 1024;
        }
        return {std::round(now), std::round(most)};
#endif
    }
    Q_INVOKABLE void saveWindow(QQuickWindow *w, const QString &file) { w->grabWindow().save(file); }
#ifdef Q_OS_LINUX
    // The dialog of the desktop, which is no part of QML. Its class name, or nothing.
    Q_INVOKABLE QString saveDialog(const QString &file)
    {
        for (QWidget *w : QApplication::topLevelWidgets()) {
            if (w->isVisible()) { w->grab().save(file); return QString::fromLatin1(w->metaObject()->className()); }
        }
        return {};
    }
#elif defined(Q_OS_WIN)
    Q_INVOKABLE QString saveDialog(const QString &)
    {
        QStringList found;
        EnumWindows([](HWND w, LPARAM out) -> BOOL {
            DWORD process = 0;
            wchar_t name[64] = {};
            GetWindowThreadProcessId(w, &process);
            GetClassNameW(w, name, 64);
            if (process == GetCurrentProcessId()) *reinterpret_cast<QStringList *>(out) << QString::fromWCharArray(name) + (IsWindowVisible(w) ? u"" : u" (hidden)");
            return TRUE;
        }, reinterpret_cast<LPARAM>(&found));
        // Hidden when the program runs without a desktop, as over ssh.
        if (found.contains(u"#32770") || found.contains(u"#32770 (hidden)")) return QStringLiteral("Windows dialog");
        qInfo() << "windows of the program:" << found;
        return {};
    }
#endif
};

// One program for one library. A second start hands its files over to the first and ends.
class Door : public QObject
{
    Q_OBJECT
public:
    explicit Door(const QString &library)
    {
        m_name = QStringLiteral("bamboo-pictures-") + QString::fromLatin1(QCryptographicHash::hash(QDir(library).absolutePath().toUtf8(), QCryptographicHash::Sha1).toHex().first(12));
#ifdef Q_OS_UNIX
        m_name.prepend(QStandardPaths::writableLocation(QStandardPaths::RuntimeLocation) + u'/');
#endif
    }
    bool handOver(const QStringList &files)
    {
        QLocalSocket s;
        s.connectToServer(m_name);
        if (!s.waitForConnected(500)) return false;
#ifdef Q_OS_WIN
        AllowSetForegroundWindow(ASFW_ANY); // or the first one could not come to the front
#endif
        QByteArray data;
        QDataStream out(&data, QIODevice::WriteOnly);
        out << files << qEnvironmentVariable("XDG_ACTIVATION_TOKEN");
        s.write(data);
        s.disconnectFromServer(); // after everything is written
        return s.state() == QLocalSocket::UnconnectedState || s.waitForDisconnected(5000);
    }
    void open()
    {
        QLocalServer::removeServer(m_name); // left by a crash; nobody answered on it
        m_server.setSocketOptions(QLocalServer::UserAccessOption);
        connect(&m_server, &QLocalServer::newConnection, this, [this] {
            QLocalSocket *s = m_server.nextPendingConnection();
            connect(s, &QLocalSocket::disconnected, this, [this, s] {
                QStringList files;
                QString token;
                QDataStream in(s->readAll());
                in >> files >> token;
                s->deleteLater();
                if (!token.isEmpty()) qputenv("XDG_ACTIVATION_TOKEN", token.toUtf8()); // Wayland lets a window come to the front only with it
                emit asked(files);
            });
        });
        if (!m_server.listen(m_name)) qWarning("%s", qPrintable(m_server.errorString()));
    }
    void close() { m_server.close(); }
signals:
    void asked(const QStringList &files);

private:
    QString m_name;
    QLocalServer m_server;
};

int main(int argc, char *argv[])
{
#ifdef __GLIBC__
    // Pictures are read by many threads, and the C library keeps what each of them gave back: gigabytes after a large library.
    // Blocks this large are asked from the system one by one and go back to it at once.
    mallopt(M_MMAP_THRESHOLD, 512 * 1024);
    mallopt(M_ARENA_MAX, 4);
#endif
    if (argc > 1 && !qstrcmp(argv[1], "--decode")) return Decoder::serve(argc, argv);
    App app(argc, argv);
    QGuiApplication::setApplicationName(QStringLiteral("bamboo-pictures"));
    QGuiApplication::setApplicationDisplayName(QStringLiteral("Bamboo Pictures"));
    QGuiApplication::setApplicationVersion(QStringLiteral(BAMBOO_VERSION));
    QGuiApplication::setDesktopFileName(QStringLiteral(BAMBOO_APP_ID));
#ifndef Q_OS_MACOS // there the bundle has its own
    QGuiApplication::setWindowIcon(QIcon(QStringLiteral(":/assets/bamboo-pictures.png")));
#endif
    QQuickStyle::setStyle(QStringLiteral("Basic"));
    QImageReader::setAllocationLimit(1024); // MB, large panoramas

    QCommandLineParser args;
    args.addHelpOption();
    args.addVersionOption();
    const QCommandLineOption data(QStringLiteral("data"), QStringLiteral("Keep the library and previews in <folder>, for tests."), QStringLiteral("folder"));
    const QCommandLineOption formats(QStringLiteral("formats"), QStringLiteral("Print the picture formats this build reads."));
    const QCommandLineOption script(QStringLiteral("script"), QStringLiteral("Run a QML test script in the window."), QStringLiteral("file"));
    args.addOptions({data, formats, script});
    args.addPositionalArgument(QStringLiteral("path"), QStringLiteral("A picture to open, or folders with pictures to add."), QStringLiteral("[path...]"));
    args.process(app);

    Metadata::init();
    if (args.isSet(formats)) {
        printf("%s\n", qPrintable(Metadata::suffixes().join(u' ')));
        return 0;
    }

    Decoder::use(QCoreApplication::applicationFilePath());

    const QString own = args.value(data);
    const QString dataFolder = own.isEmpty() ? QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) : own;
    const QString cache = (own.isEmpty() ? QStandardPaths::writableLocation(QStandardPaths::CacheLocation) : own) + QStringLiteral("/previews");
#ifdef Q_OS_LINUX
    // In a Flatpak this names the folder of the app. The Trash has to be the one of the user, where the file manager shows it.
    if (qEnvironmentVariableIsSet("FLATPAK_ID"))
        qputenv("XDG_DATA_HOME", qEnvironmentVariable("HOST_XDG_DATA_HOME", QDir::homePath() + QStringLiteral("/.local/share")).toLocal8Bit());
#endif

    QStringList files;
    for (const QString &f : args.positionalArguments()) files << QFileInfo(f.startsWith(u"file:") ? QUrl(f).toLocalFile() : f).absoluteFilePath();
    Door door(dataFolder);
    if (door.handOver(files)) return 0;
    door.open();

    Library library(dataFolder);
    if (args.isSet(script)) library.setLanguage(QStringLiteral("en")); // tests read the English texts
    app.installTranslator(&Words::the());
    // Of more pictures the first is opened; the others are beside it.
    auto take = [&library](const QStringList &files) {
        QString picture;
        for (const QString &f : files) {
            if (QFileInfo(f).isDir()) library.addFolder(QUrl::fromLocalFile(f));
            else if (picture.isEmpty()) picture = f;
        }
        if (!picture.isEmpty()) library.openFile(picture);
    };
    library.onMoved = [cache](const std::vector<Library::Moved> &files) { for (const auto &f : files) Thumbnails::follow(cache, f.from, f.to, f.modified); };
    auto pruning = QtConcurrent::run([cache] { Thumbnails::prune(cache, 2'000'000'000); });

    // Not in tests, which have a library of their own.
    Updater updater(dataFolder, own.isEmpty());
    Shots shots;
#ifdef Q_OS_WIN
    WinFrame frame; // has to outlive the window
#endif
#ifdef Q_OS_LINUX
    RealWheel realWheel;
    app.installEventFilter(&realWheel);
#endif
    QQmlApplicationEngine engine;
    shots.engine = &engine;
    if (args.isSet(script)) engine.rootContext()->setContextProperty(QStringLiteral("shots"), &shots);
    engine.addImageProvider(QStringLiteral("glyph"), new Glyphs);
    engine.addImageProvider(QStringLiteral("picture"), new Thumbnails(cache));
    engine.addImageProvider(QStringLiteral("dragged"), new Dragged(cache));
    engine.setInitialProperties({{"library", QVariant::fromValue(&library)}, {"updater", QVariant::fromValue(&updater)}, {"script", args.isSet(script) ? QUrl::fromLocalFile(QFileInfo(args.value(script)).absoluteFilePath()) : QUrl()}});
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app, [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);
    QObject::connect(&library, &Library::languageChanged, &engine, &QQmlApplicationEngine::retranslate);
#ifdef Q_OS_WIN
    const bool bare = args.isSet(script) && !qEnvironmentVariableIsSet("BAMBOO_FRAME"); // most tests count from the top of the window
    if (!bare) engine.setInitialProperties({{"library", QVariant::fromValue(&library)}, {"updater", QVariant::fromValue(&updater)}, {"script", args.isSet(script) ? QUrl::fromLocalFile(QFileInfo(args.value(script)).absoluteFilePath()) : QUrl()}, {"frame", QVariant::fromValue(&frame)}, {"visible", false}});
#endif
    engine.loadFromModule("BambooPictures", "Main");
#ifdef Q_OS_WIN
    if (auto *w = qobject_cast<QQuickWindow *>(engine.rootObjects().value(0)); w && !bare) { frame.take(w); w->show(); frame.shown(); }
#endif
    QObject::connect(&door, &Door::asked, &library, [&](const QStringList &files) {
        if (auto *w = qobject_cast<QQuickWindow *>(engine.rootObjects().value(0))) {
            if (w->visibility() == QWindow::Minimized) w->showNormal();
            w->raise();
            w->requestActivate();
        }
        take(files);
    });
    library.goToStart();
    take(files);
    const int code = app.exec();
    Decoder::stop();
    door.close(); // a program started now has to open its own window
    pruning.waitForFinished();
    return code;
}

#include "main.moc"
