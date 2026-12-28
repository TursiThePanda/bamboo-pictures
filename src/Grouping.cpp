#include "Grouping.h"
#include <QDateTime>
#include <QLocale>
#include <QTimeZone>

static QDateTime at(qint64 taken) { return QDateTime::fromMSecsSinceEpoch(taken, QTimeZone::UTC); }
static QString day(const QDate &d) { return QLocale(QLocale::English).toString(d, QStringLiteral("d MMMM yyyy")); }

Group Grouping::fromName(const QString &n)
{
    if (n == u"hour") return Group::Hour;
    if (n == u"day") return Group::Day;
    if (n == u"week") return Group::Week;
    if (n == u"month") return Group::Month;
    if (n == u"year") return Group::Year;
    return Group::None;
}

qint64 Grouping::key(qint64 taken, Group group)
{
    if (group == Group::None) return 0;
    const QDateTime t = at(taken);
    const QDate d = t.date();
    switch (group) {
    case Group::Hour: return d.toJulianDay() * 24 + t.time().hour();
    case Group::Day: return d.toJulianDay();
    case Group::Week: return d.toJulianDay() - (d.dayOfWeek() - 1);
    case Group::Month: return qint64(d.year()) * 12 + d.month();
    case Group::Year: return d.year();
    default: return 0;
    }
}

QString Grouping::title(qint64 taken, Group group)
{
    const QDateTime t = at(taken);
    const QDate d = t.date();
    switch (group) {
    case Group::Hour: return day(d) + QStringLiteral(", %1:00").arg(t.time().hour());
    case Group::Day: return day(d);
    case Group::Week: {
        const QDate monday = d.addDays(1 - d.dayOfWeek());
        return QStringLiteral("Week %1, %2 to %3").arg(d.weekNumber()).arg(day(monday), day(monday.addDays(6)));
    }
    case Group::Month: return QLocale(QLocale::English).toString(d, QStringLiteral("MMMM yyyy"));
    case Group::Year: return QString::number(d.year());
    default: return {};
    }
}

qint64 Grouping::wallClock(qint64 ms)
{
    const QDateTime t = QDateTime::fromMSecsSinceEpoch(ms);
    return ms + qint64(t.offsetFromUtc()) * 1000;
}

QString Grouping::dayText(qint64 taken) { return day(at(taken).date()); }
QString Grouping::dateTimeText(qint64 taken) { return day(at(taken).date()) + at(taken).toString(QStringLiteral(", H:mm")); }
