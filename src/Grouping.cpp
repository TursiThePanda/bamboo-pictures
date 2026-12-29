#include "Grouping.h"
#include "Words.h"
#include <QDateTime>
#include <QTimeZone>

static QDateTime at(qint64 taken) { return QDateTime::fromMSecsSinceEpoch(taken, QTimeZone::UTC); }
static QString day(const QDate &d, const Words::Dates &w = Words::the().dates())
{
    const QStringList &m = w.inside.isEmpty() ? w.months : w.inside;
    return w.day.arg(QString::number(d.day()), m.value(d.month() - 1), QString::number(d.year()));
}
static QString month(const QDate &d) { return Words::the().dates().month.arg(Words::the().dates().months.value(d.month() - 1), QString::number(d.year())); }

Group Grouping::fromName(const QString &n)
{
    if (n == u"hour") return Group::Hour;
    if (n == u"day") return Group::Day;
    if (n == u"week") return Group::Week;
    if (n == u"month") return Group::Month;
    if (n == u"year") return Group::Year;
    if (n == u"folder") return Group::Folder;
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
    case Group::Hour: return Words::the().dates().hour.arg(day(d), QString::number(t.time().hour()));
    case Group::Day: return day(d);
    case Group::Week: {
        const QDate monday = d.addDays(1 - d.dayOfWeek());
        return Words::the().dates().week.arg(QString::number(d.weekNumber()), day(monday), day(monday.addDays(6)));
    }
    case Group::Month: return month(d);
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

// Words of a date that a search finds: in the language of the program and in English.
QString Grouping::searchText(qint64 taken)
{
    static const Words::Dates english;
    const QDate d = at(taken).date();
    const QString text = d.toString(Qt::ISODate) + u' ' + day(d, english);
    return Words::the().language() == u"en" ? text : text + u' ' + day(d) + u' ' + month(d);
}
