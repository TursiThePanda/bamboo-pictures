#include "Words.h"
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QRegularExpression>

static const std::pair<const char *, const char *> known[] = {{"en", "English"}, {"cs", "Čeština"}, {"de", "Deutsch"}, {"fr", "Français"}, {"pl", "Polski"}, {"es", "Español"}, {"it", "Italiano"}};

Words &Words::the()
{
    static Words w;
    return w;
}

QStringList Words::codes()
{
    QStringList out;
    for (const auto &k : known) out << QString::fromLatin1(k.first);
    return out;
}

QString Words::nameOf(const QString &code)
{
    for (const auto &k : known) if (code == QLatin1String(k.first)) return QString::fromUtf8(k.second);
    return code;
}

static QJsonObject table(const QString &language)
{
    QFile f(QStringLiteral(":/i18n/%1.json").arg(language));
    return f.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(f.readAll()).object() : QJsonObject();
}

static QStringList strings(const QJsonValue &v)
{
    QStringList out;
    for (const QJsonValue &s : v.toArray()) out << s.toString();
    return out;
}

static QHash<QString, QStringList> plurals(const QJsonObject &t)
{
    QHash<QString, QStringList> out;
    const QJsonObject p = t["plurals"].toObject();
    for (auto it = p.begin(); it != p.end(); ++it) out.insert(it.key().toLower(), strings(it.value()));
    return out;
}

void Words::use(const QString &setting)
{
    QString language = QStringLiteral("en");
    if (codes().contains(setting)) language = setting;
    else for (const QString &l : preferred.isEmpty() ? QLocale::system().uiLanguages() : preferred)
        if (const QString code = l.section(QRegularExpression(QStringLiteral("[-_]")), 0, 0); codes().contains(code)) { language = code; break; }
    if (m_english.isEmpty()) m_english = plurals(table(QStringLiteral("en")));
    m_language = language;
    m_dates = {};
    m_texts.clear();
    m_plurals.clear();
    if (language == u"en") return;
    const QJsonObject t = table(language), texts = t["texts"].toObject(), d = t["dates"].toObject();
    for (auto it = texts.begin(); it != texts.end(); ++it) m_texts.insert(it.key().toLower(), it.value().toString());
    m_plurals = plurals(t);
    if (!d.isEmpty()) m_dates = {d["day"].toString(), d["month"].toString(), d["hour"].toString(), d["week"].toString(), strings(d["months"]), strings(d["inside"])};
}

bool Words::knows(const QString &text) const { return m_texts.contains(text.toLower()) || m_plurals.contains(text.toLower()); }

// 0 for one, 1 for more; Czech and Polish have a form for a few and one for many.
int Words::form(int n, const QString &l)
{
    if (l == u"cs") return n == 1 ? 0 : n >= 2 && n <= 4 ? 1 : 2;
    if (l == u"pl") return n == 1 ? 0 : n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) ? 1 : 2;
    if (l == u"fr") return n < 2 ? 0 : 1;
    return n == 1 ? 0 : 1;
}

QString Words::translate(const char *, const char *source, const char *, int n) const
{
    const QString key = QString::fromUtf8(source).toLower();
    if (n < 0) return m_texts.value(key); // empty = the English text
    QStringList forms = m_plurals.value(key);
    const int i = forms.isEmpty() ? int(n != 1) : form(n, m_language);
    if (forms.isEmpty()) forms = m_english.value(key);
    return forms.isEmpty() ? QString() : forms.value(std::min(i, int(forms.size()) - 1));
}
