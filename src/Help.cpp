#include "Help.h"
#include "Words.h"
#include <QFile>
#include <QRegularExpression>

static QString read(const QString &l, const QString &id)
{
    for (const QString &folder : {l == u"en" ? QString() : l + u'/', QString()})
        if (QFile f(QStringLiteral(":/docs/help/%1%2.md").arg(folder, id)); f.open(QIODevice::ReadOnly)) return QString::fromUtf8(f.readAll());
    return {};
}

static QString rich(const QString &line)
{
    static const QRegularExpression bold(QStringLiteral("\\*\\*(.+?)\\*\\*")), code(QStringLiteral("`(.+?)`")), link(QStringLiteral("\\[(.+?)\\]\\((.+?)\\)"));
    QString s = line.toHtmlEscaped();
    return s.replace(bold, QStringLiteral("<b>\\1</b>")).replace(code, QStringLiteral("<code>\\1</code>")).replace(link, QStringLiteral("<a href=\"\\2\">\\1</a>"));
}

QVariantList Help::pages(const QString &language, const QString &search)
{
    const QString l = Words::codes().contains(language) ? language : Words::the().language();
    QStringList ids{QStringLiteral("README")};
    static const QRegularExpression to(QStringLiteral("\\]\\((\\w+)\\.md\\)"));
    for (auto it = to.globalMatch(read(l, ids.first())); it.hasNext();) ids << it.next().captured(1);
    const QStringList words = search.simplified().split(u' ', Qt::SkipEmptyParts);
    QVariantList out;
    for (const QString &id : std::as_const(ids)) {
        const QString text = read(l, id);
        if (!std::all_of(words.begin(), words.end(), [&](const QString &w) { return text.contains(w, Qt::CaseInsensitive); })) continue;
        QString title;
        QVariantList blocks;
        int headings = 0, paragraphs = 0;
        for (const QString &line : text.split(u'\n', Qt::SkipEmptyParts)) {
            if (line.startsWith(u"# ")) { title = line.mid(2); continue; }
            if (line.startsWith(u"## ")) {
                if (id == u"shortcuts" && ++headings > 3) break; // those of the Mac
                blocks << QVariantMap{{"kind", "h"}, {"text", rich(line.mid(3))}};
            } else if (line.startsWith(u"- ")) blocks << QVariantMap{{"kind", "b"}, {"text", rich(line.mid(2))}};
            else if (id != u"README" || ++paragraphs == 1) blocks << QVariantMap{{"kind", "p"}, {"text", rich(line)}}; // the next one is for readers in the repository
        }
        out << QVariantMap{{"id", id}, {"title", title}, {"blocks", blocks}};
    }
    return out;
}
