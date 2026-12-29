#include "Updater.h"

#include <QCoreApplication>
#include <QDesktopServices>
#include <QDebug>
#include <QDir>
#include <QFileInfo>
#include <QNetworkReply>
#include <QVersionNumber>

#ifdef BAMBOO_WINSPARKLE
#include <winsparkle.h>
#endif

static constexpr qint64 day = 24 * 3600;

Updater::Updater(const QString &dataFolder, bool on, const QString &site)
    : m_kept(dataFolder + QStringLiteral("/updates.ini"), QSettings::IniFormat), m_site(site), m_on(on)
{
    m_automatic = m_kept.value("automatic", true).toBool();
    m_found = m_kept.value("found").toString();
#ifdef BAMBOO_WINSPARKLE
    // Only the installer can replace the program; a copy from the ZIP is told and replaced by hand.
    m_installs = on && QFileInfo::exists(QCoreApplication::applicationDirPath() + QStringLiteral("/uninstall.exe"));
    if (m_installs) {
        m_found.clear();
        win_sparkle_set_appcast_url(BAMBOO_FEED);
        win_sparkle_set_eddsa_public_key(BAMBOO_ED_KEY);
        win_sparkle_set_app_details(L"Red Panda", L"Bamboo Pictures", QStringLiteral(BAMBOO_VERSION).toStdWString().c_str());
        win_sparkle_set_registry_path("Software\\Red Panda\\Bamboo Pictures\\Updates");
        win_sparkle_set_automatic_check_for_updates(m_automatic);
        win_sparkle_set_update_check_interval(int(day));
        // Both come on a thread of WinSparkle.
        win_sparkle_set_can_shutdown_callback([] { return 1; });
        win_sparkle_set_shutdown_request_callback([] { QMetaObject::invokeMethod(qApp, [] { QCoreApplication::quit(); }, Qt::QueuedConnection); });
        win_sparkle_init();
        return;
    }
#endif
    m_timer.setSingleShot(true);
    connect(&m_timer, &QTimer::timeout, this, [this] { ask(false); });
    later();
}

Updater::~Updater()
{
#ifdef BAMBOO_WINSPARKLE
    if (m_installs) win_sparkle_cleanup();
#endif
}

// A day after the last time, and never right at the start, when the window has other work.
void Updater::later()
{
    m_timer.stop();
    if (!m_on || !m_automatic || m_installs) return;
    const qint64 since = QDateTime::currentSecsSinceEpoch() - m_kept.value("asked", 0).toLongLong();
    m_timer.start(int((since < 0 ? 0 : std::max<qint64>(0, day - since)) + 10) * 1000);
}

void Updater::setAutomatic(bool on)
{
    if (on == m_automatic) return;
    m_automatic = on;
    m_kept.setValue("automatic", on);
#ifdef BAMBOO_WINSPARKLE
    if (m_installs) win_sparkle_set_automatic_check_for_updates(on);
#endif
    later();
    emit changed();
}

void Updater::check()
{
#ifdef BAMBOO_WINSPARKLE
    if (m_installs) { win_sparkle_check_update_with_ui(); return; }
#endif
    if (m_state != u"asking") ask(true);
}

// The page of the newest release answers with the address of that release. Nothing else is read, and nothing is sent but the question.
void Updater::ask(bool byHand)
{
    if (byHand) { m_state = QStringLiteral("asking"); emit changed(); }
    if (!m_net) m_net = std::make_unique<QNetworkAccessManager>();
    QNetworkRequest q{QUrl(m_site)};
    q.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
    q.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("Bamboo Pictures"));
    q.setTransferTimeout(20'000);
    auto *answer = m_net->head(q);
    connect(answer, &QNetworkReply::finished, this, [this, answer, byHand] {
        answer->deleteLater();
        if (answer->error() != QNetworkReply::NoError) qWarning() << "newest version:" << answer->errorString();
        const QString found = versionIn(answer->url().resolved(QUrl::fromEncoded(answer->rawHeader("location"))));
        m_kept.setValue("asked", QDateTime::currentSecsSinceEpoch());
        if (!found.isEmpty()) { m_found = found; m_kept.setValue("found", found); }
        if (byHand) m_state = found.isEmpty() ? QStringLiteral("failed") : newer().isEmpty() ? QStringLiteral("newest") : QString();
        else if (!newer().isEmpty()) m_state.clear();
        later();
        emit changed();
    });
}

void Updater::get()
{
#ifdef BAMBOO_WINSPARKLE
    if (m_installs) { win_sparkle_check_update_with_ui(); return; }
#endif
    QDesktopServices::openUrl(QUrl(m_site));
}

bool Updater::isNewer(const QString &a, const QString &b)
{
    const auto x = QVersionNumber::fromString(a), y = QVersionNumber::fromString(b);
    return !x.isNull() && x > y;
}

QString Updater::versionIn(const QUrl &page)
{
    const QString last = page.path().section(u'/', -1);
    if (!page.path().contains(u"/releases/tag/") || !last.startsWith(u'v')) return {};
    const auto v = QVersionNumber::fromString(last.mid(1));
    return v.segmentCount() < 2 ? QString() : v.toString();
}
