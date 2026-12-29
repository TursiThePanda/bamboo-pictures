#pragma once
#include <QString>

enum class Group { None, Hour, Day, Week, Month, Year, Folder }; // Folder has no key and title here, the library knows them

namespace Grouping {
Group fromName(const QString &name);
// Two pictures belong together when they have the same key.
qint64 key(qint64 taken, Group group);
QString title(qint64 taken, Group group);
qint64 wallClock(qint64 ms); // a moment as the clock of this computer shows it, as ms as if it were UTC
QString dayText(qint64 taken);
QString dateTimeText(qint64 taken);
QString searchText(qint64 taken);
}
