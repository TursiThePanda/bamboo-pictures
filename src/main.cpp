#include "Library.h"
#include "Metadata.h"
#include "Thumbnails.h"
#include <QCommandLineParser>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QIcon>
#include <QImageReader>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>
#include <QQuickStyle>
#include <QStandardPaths>
#include <QtConcurrent>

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
};

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    QGuiApplication::setApplicationName(QStringLiteral("bamboo-pictures"));
    QGuiApplication::setApplicationDisplayName(QStringLiteral("Bamboo Pictures"));
    QGuiApplication::setApplicationVersion(QStringLiteral(BAMBOO_VERSION));
    QGuiApplication::setDesktopFileName(QStringLiteral("cz.red-panda.bamboo-pictures"));
    QGuiApplication::setWindowIcon(QIcon(QStringLiteral(":/assets/bamboo-pictures-light.png")));
    for (const char *f : {"Regular", "SemiBold"}) QFontDatabase::addApplicationFont(QStringLiteral(":/assets/fonts/Inter-%1.ttf").arg(QLatin1StringView(f)));
    QFont font(QStringLiteral("Inter"));
    font.setPixelSize(13);
    QGuiApplication::setFont(font);
    QQuickStyle::setStyle(QStringLiteral("Basic"));
    QImageReader::setAllocationLimit(1024); // MB, large panoramas

    QCommandLineParser args;
    args.addHelpOption();
    args.addVersionOption();
    const QCommandLineOption data(QStringLiteral("data"), QStringLiteral("Keep the library and previews in <folder>, for tests."), QStringLiteral("folder"));
    const QCommandLineOption formats(QStringLiteral("formats"), QStringLiteral("Print the picture formats this build reads."));
    const QCommandLineOption script(QStringLiteral("script"), QStringLiteral("Run a QML test script in the window."), QStringLiteral("file"));
    args.addOptions({data, formats, script});
    args.addPositionalArgument(QStringLiteral("folder"), QStringLiteral("Folder with pictures to add."), QStringLiteral("[folder...]"));
    args.process(app);

    Metadata::init();
    if (args.isSet(formats)) {
        printf("%s\n", qPrintable(Metadata::suffixes().join(u' ')));
        return 0;
    }

    const QString own = args.value(data);
    const QString dataFolder = own.isEmpty() ? QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) : own;
    const QString cache = (own.isEmpty() ? QStandardPaths::writableLocation(QStandardPaths::CacheLocation) : own) + QStringLiteral("/previews");

    Library library(dataFolder);
    for (const QString &folder : args.positionalArguments()) library.addFolder(QUrl::fromLocalFile(QFileInfo(folder).absoluteFilePath()));
    auto pruning = QtConcurrent::run([cache] { Thumbnails::prune(cache, 2'000'000'000); });

    Shots shots;
    QQmlApplicationEngine engine;
    shots.engine = &engine;
    if (args.isSet(script)) engine.rootContext()->setContextProperty(QStringLiteral("shots"), &shots);
    engine.addImageProvider(QStringLiteral("picture"), new Thumbnails(cache));
    engine.setInitialProperties({{"library", QVariant::fromValue(&library)}, {"script", args.isSet(script) ? QUrl::fromLocalFile(QFileInfo(args.value(script)).absoluteFilePath()) : QUrl()}});
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app, [] { QCoreApplication::exit(1); }, Qt::QueuedConnection);
    engine.loadFromModule("BambooPictures", "Main");
    const int code = app.exec();
    pruning.waitForFinished();
    return code;
}

#include "main.moc"
