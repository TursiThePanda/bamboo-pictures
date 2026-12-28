#include "Filter.h"
#include <QDateTime>
#include <QRegularExpression>
#include <QTimeZone>

std::optional<qint64> Filter::date(const QString &text, bool end)
{
    static const QRegularExpression form(QStringLiteral("^\\s*\\d+(\\s*[-./ ]\\s*\\d+){0,2}\\s*\\.?\\s*$")), gap(QStringLiteral("\\D+"));
    if (!form.match(text).hasMatch()) return {};
    QStringList n = text.split(gap, Qt::SkipEmptyParts);
    if (n.first().size() != 4) std::reverse(n.begin(), n.end());
    if (n.first().size() != 4) return {};
    const QDate first(n[0].toInt(), n.value(1, "1").toInt(), n.value(2, "1").toInt());
    if (!first.isValid()) return {};
    const QDate next = n.size() == 1 ? first.addYears(1) : n.size() == 2 ? first.addMonths(1) : first.addDays(1);
    return end ? QDateTime(next, QTime(0, 0), QTimeZone::UTC).toMSecsSinceEpoch() - 1 : QDateTime(first, QTime(0, 0), QTimeZone::UTC).toMSecsSinceEpoch();
}

std::optional<double> Filter::number(const QString &text)
{
    bool ok = false;
    const double d = QString(text).replace(u',', u'.').trimmed().toDouble(&ok);
    return ok && d >= 0 && std::isfinite(d) ? std::optional(d) : std::nullopt;
}

Filter::Filter(const QVariantMap &f)
{
    const auto read = [&](const char *name, auto &to, auto parse) {
        const QString text = f.value(QLatin1String(name)).toString();
        if (text.trimmed().isEmpty()) return;
        to = parse(text);
        if (to) ++m_active;
        else m_wrong << QLatin1String(name);
    };
    read("from", m_from, [](const QString &t) { return date(t, false); });
    read("to", m_to, [](const QString &t) { return date(t, true); });
    read("minSize", m_minSize, number);
    read("maxSize", m_maxSize, number);
    read("minMp", m_minMp, number);
    read("maxMp", m_maxMp, number);
    m_kind = f.value("kind").toString();
    m_camera = f.value("camera").toString();
    m_shape = f.value("shape").toString();
    m_starred = f.value("starred").toBool();
    m_active += !m_kind.isEmpty() + !m_camera.isEmpty() + !m_shape.isEmpty() + m_starred;
}

bool Filter::passes(const Picture &p) const
{
    if (!m_active) return true;
    const double size = p.bytes / 1e6, mp = double(p.width) * p.height / 1e6;
    if (m_starred && !p.starred) return false;
    if (m_from && p.taken < *m_from) return false;
    if (m_to && p.taken > *m_to) return false;
    if (m_minSize && size < *m_minSize) return false;
    if (m_maxSize && size > *m_maxSize) return false;
    if (m_minMp && mp < *m_minMp) return false;
    if (m_maxMp && mp > *m_maxMp) return false;
    if (!m_kind.isEmpty() && p.kind() != m_kind) return false;
    if (!m_camera.isEmpty() && p.camera != m_camera) return false;
    if (!m_shape.isEmpty()) {
        if (p.width <= 0 || p.height <= 0) return false;
        if (m_shape != (p.width > p.height ? u"landscape" : p.width < p.height ? u"portrait" : u"square")) return false;
    }
    return true;
}
