#pragma once
#include <QHash>
#include <QStringList>
#include <QTranslator>

// Texts of the program in its language. The English text is the key; case does not matter in it. The tables are in ../i18n and
// the Mac version reads the same ones (../mac/Core/Words.swift).
class Words : public QTranslator
{
public:
    struct Dates {
        QString day = "%1 %2 %3", month = "%1 %2", hour = "%1, %2:00", week = "Week %1, %2 to %3";
        QStringList months{"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"};
        QStringList inside; // as they stand inside of a date, where that differs
    };
    static Words &the();
    static QStringList codes();
    static QString nameOf(const QString &code); // in the language itself
    static inline QStringList preferred;        // instead of the languages of the system, for tests
    void use(const QString &setting);           // system or a code
    QString language() const { return m_language; }
    const Dates &dates() const { return m_dates; }
    bool knows(const QString &text) const;
    static int form(int n, const QString &language);

    bool isEmpty() const override { return false; }
    QString translate(const char *context, const char *source, const char *note = nullptr, int n = -1) const override;

private:
    QString m_language = QStringLiteral("en");
    Dates m_dates;
    QHash<QString, QString> m_texts;
    QHash<QString, QStringList> m_plurals, m_english;
};
