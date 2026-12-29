#pragma once
#include <QDateTime>
#include <QNetworkAccessManager>
#include <QObject>
#include <QSettings>
#include <QTimer>
#include <QtQml/qqmlregistration.h>
#include <memory>

// Finds out once a day whether there is a newer version. A copy made by the installer of Windows updates itself with WinSparkle,
// which takes only what carries the right signature. Everywhere else the app only says so and opens the page of the release.
class Updater : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("made by the program")
    Q_PROPERTY(QString version READ version CONSTANT)
    Q_PROPERTY(QString newer READ newer NOTIFY changed)            // the version that can be had, or nothing
    Q_PROPERTY(QString state READ state NOTIFY changed)            // "", asking, newest or failed: what came of asking by hand
    Q_PROPERTY(bool automatic READ automatic WRITE setAutomatic NOTIFY changed)
    Q_PROPERTY(bool installs READ installs CONSTANT)
public:
    // on: false keeps it from asking by itself, for tests. site: the page that leads to the newest release.
    Updater(const QString &dataFolder, bool on, const QString &site = QStringLiteral("https://github.com/TursiThePanda/bamboo-pictures/releases/latest"));
    ~Updater() override;

    QString version() const { return QStringLiteral(BAMBOO_VERSION); }
    QString newer() const { return isNewer(m_found, version()) ? m_found : QString(); }
    QString state() const { return m_state; }
    bool automatic() const { return m_automatic; }
    void setAutomatic(bool on);
    bool installs() const { return m_installs; }

    Q_INVOKABLE void check(); // asked by hand, the answer is always shown
    Q_INVOKABLE void get();   // the newer version

    static bool isNewer(const QString &a, const QString &b);
    // The version in the address of a release, ".../releases/tag/v0.3.0".
    static QString versionIn(const QUrl &page);

signals:
    void changed();

private:
    void ask(bool byHand);
    void later();

    QSettings m_kept;
    QString m_site, m_found, m_state;
    bool m_on, m_automatic, m_installs = false;
    QTimer m_timer;
    std::unique_ptr<QNetworkAccessManager> m_net; // made when it is needed
};
