#pragma once
#include "Picture.h"
#include <QStringList>
#include <QVariantMap>
#include <optional>

// Narrows the search. The fields are texts as typed; the same rules as ../mac/Core/Filter.swift.
// from, to: dates taken, "2024", "2024-07", "2024-07-15" or "15. 7. 2024". minSize, maxSize: MB. minMp, maxMp: megapixels.
// kind, camera: exactly. shape: landscape, portrait or square. starred: bool.
class Filter
{
public:
    Filter() = default;
    explicit Filter(const QVariantMap &fields);
    bool passes(const Picture &p) const;
    int active() const { return m_active; }              // how many of them narrow something
    QStringList wrong() const { return m_wrong; }        // fields that cannot be understood; they are left out

    static std::optional<qint64> date(const QString &text, bool end); // the first or last ms of the day, month or year
    static std::optional<double> number(const QString &text);

private:
    std::optional<qint64> m_from, m_to;
    std::optional<double> m_minSize, m_maxSize, m_minMp, m_maxMp;
    QString m_kind, m_camera, m_shape;
    bool m_starred = false;
    int m_active = 0;
    QStringList m_wrong;
};
