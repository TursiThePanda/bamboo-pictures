#pragma once
#include <QString>

enum class Group { None, Hour, Day, Week, Month, Year };

namespace Grouping {
Group fromName(const QString &name);
// Two pictures belong together when they have the same key.
qint64 key(qint64 taken, Group group);
QString title(qint64 taken, Group group);
QString dayText(qint64 taken);
QString dateTimeText(qint64 taken);
}
