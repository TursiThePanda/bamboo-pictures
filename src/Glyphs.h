#pragma once
#include <QQuickImageProvider>

// Line icons of the design: image://glyph/<name>/<pixels>/<colour without #>.
// Drawn on the processor: QtQuick.Shapes left most of them out with Direct3D.
class Glyphs : public QQuickImageProvider
{
public:
    Glyphs() : QQuickImageProvider(QQuickImageProvider::Image) {}
    QImage requestImage(const QString &id, QSize *size, const QSize &) override;
};
