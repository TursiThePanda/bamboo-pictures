#pragma once
#include <QObject>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

// The pages in ../docs/help, the same as on the Mac (../mac/App/HelpWindow.swift) and in the repository.
// They hold headings, paragraphs and lists; bold, code and links inside of a line.
class Help : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON
public:
    using QObject::QObject;
    // Those that have all the words: id, title and blocks with kind (h, p, b) and text.
    // The language is an argument so that QML asks again when it changes; "system" stands for the one in use.
    Q_INVOKABLE static QVariantList pages(const QString &language, const QString &search = {});
};
