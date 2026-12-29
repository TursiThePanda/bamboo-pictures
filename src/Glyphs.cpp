#include "Glyphs.h"
#include <QPainter>
#include <QSvgRenderer>

// On a grid of 16 x 16.
static const QHash<QString, const char *> &paths()
{
    static const QHash<QString, const char *> p{
        {QStringLiteral("all"), "M3.5 3h9a1.5 1.5 0 0 1 1.5 1.5v7a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 11.500v-7A1.5 1.5 0 0 1 3.500 3zM2.500 11l3.500-3.500 3 3 2-2 2.500 2.500"},
        {QStringLiteral("star"), "M8 2.200l1.800 3.700 4 .6-2.900 2.800.7 4L8 11.400l-3.600 1.900.7-4L2.200 6.500l4-.6z"},
        {QStringLiteral("album"), "M3.500 5h9a1.500 1.500 0 0 1 1.500 1.500v6a1.500 1.500 0 0 1-1.500 1.500h-9A1.500 1.500 0 0 1 2 12.500v-6A1.500 1.500 0 0 1 3.500 5zM4 3h8"},
        {QStringLiteral("disk"), "M4 4h8l2 5v2.500a1.500 1.500 0 0 1-1.500 1.500h-9A1.500 1.500 0 0 1 2 11.500V9zM2 9h12M11 11h.8"},
        {QStringLiteral("help"), "M14 8a6 6 0 1 1-12 0 6 6 0 0 1 12 0zM6.200 6.300a1.850 1.850 0 1 1 2.700 1.750c-.6.300-.9.650-.9 1.250M8 11.300v.1"},
        {QStringLiteral("smart"), "M3.500 5h9a1.500 1.500 0 0 1 1.500 1.500v6a1.500 1.500 0 0 1-1.500 1.500h-9A1.500 1.500 0 0 1 2 12.500v-6A1.500 1.500 0 0 1 3.500 5zM4 3h8M8 7l.7 1.800 1.800.7-1.800.7L8 12l-.7-1.800-1.800-.7 1.800-.7z"},
        {QStringLiteral("folder"), "M2 4.500a1 1 0 0 1 1-1h3l1.500 1.500H13a1 1 0 0 1 1 1V12a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1z"},
        {QStringLiteral("eye"), "M1.500 8C3 5 5.300 3.500 8 3.500S13 5 14.500 8C13 11 10.700 12.500 8 12.500S3 11 1.500 8zM10 8a2 2 0 1 1-4 0a2 2 0 1 1 4 0z"},
        {QStringLiteral("open"), "M9.500 2.500h4v4M13.500 2.500L9 7M6.500 13.500h-4v-4M2.500 13.500L7 9"},
        {QStringLiteral("minus"), "M14 8a6 6 0 1 1-12 0a6 6 0 1 1 12 0zM5.500 8h5"},
        {QStringLiteral("copy"), "M6.500 5.500h6a1 1 0 0 1 1 1v6a1 1 0 0 1-1 1h-6a1 1 0 0 1-1-1v-6a1 1 0 0 1 1-1zM3.500 10.500a1 1 0 0 1-1-1v-6a1 1 0 0 1 1-1h6a1 1 0 0 1 1 1"},
        {QStringLiteral("link"), "M6.500 9.500a2.500 2.500 0 0 0 3.500 0l2.500-2.500a2.500 2.500 0 0 0-3.500-3.500l-.7.700M9.500 6.500a2.500 2.500 0 0 0-3.500 0L3.500 9a2.500 2.500 0 0 0 3.500 3.500l.7-.700"},
        {QStringLiteral("fit"), "M2.500 3.500h11v9h-11zM5 6h6v4h-6z"},
        {QStringLiteral("fill"), "M2.500 6v-3h3M10.500 3h3v3M13.500 10v3h-3M5.500 13h-3v-3"},
        {QStringLiteral("actual"), "M3 5l2-1.500v9M8 6.500v.200M8 10v.200M11 5l2-1.500v9"},
        {QStringLiteral("zoom"), "M11 7a4 4 0 1 1-8 0a4 4 0 1 1 8 0zM10 10l3.500 3.500M5.500 7h3M7 5.500v3"},
        {QStringLiteral("pencil"), "M3 13l.6-2.600L10.800 3.200l2 2L5.600 12.400zM9.300 4.700l2 2"},
        {QStringLiteral("home"), "M2.500 7.500L8 3l5.500 4.500M4 6.500V13h8V6.500M6.700 13V9.500h2.600V13"},
        {QStringLiteral("scan"), "M13 8a5 5 0 1 1-1.500-3.600M13 2.500v2.500h-2.500"},
        {QStringLiteral("eyeOff"), "M1.500 8C3 5 5.300 3.500 8 3.500S13 5 14.500 8C13 11 10.700 12.500 8 12.500S3 11 1.500 8zM10 8a2 2 0 1 1-4 0a2 2 0 1 1 4 0zM3 13.500L13 2.500"},
        {QStringLiteral("gear"), "M10.200 8a2.200 2.200 0 1 1-4.400 0a2.200 2.200 0 1 1 4.400 0zM8 1.800v2M8 12.200v2M1.800 8h2M12.200 8h2M3.600 3.600L5 5M11 11l1.400 1.400M3.600 12.400L5 11M11 5l1.400-1.400"},
        {QStringLiteral("search"), "M11 7a4 4 0 1 1-8 0a4 4 0 1 1 8 0zM10 10l3.500 3.500"},
        {QStringLiteral("tiles"), "M2 2h7v5H2zM11 2h3v5h-3zM2 9h3v5H2zM7 9h7v5H7z"},
        {QStringLiteral("squares"), "M2 2h5v5H2zM9 2h5v5H9zM2 9h5v5H2zM9 9h5v5H9z"},
        {QStringLiteral("filter"), "M2 4.500h12M4.500 8h7M7 11.500h2"},
        {QStringLiteral("sort"), "M5 13V3M2.500 5.500L5 3l2.500 2.500M11 3v10M8.500 10.500L11 13l2.500-2.500"},
        {QStringLiteral("list"), "M5 3h9M5 8h9M5 13h9M2 3h.01M2 8h.01M2 13h.01"},
        {QStringLiteral("film"), "M3 2.500h10a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1H3a1 1 0 0 1-1-1v-5a1 1 0 0 1 1-1zM2 13h2.500M6.800 13h2.500M11.500 13H14"},
        {QStringLiteral("plus"), "M8 3.500v9M3.500 8h9"},
        {QStringLiteral("chevron"), "M4 6l4 4 4-4"},
        {QStringLiteral("check"), "M3.500 8.500l3 3 6-7"},
        {QStringLiteral("trash"), "M3 4.500h10M6.300 4.500V2.800h3.400v1.700M4.300 4.500l.6 8.700h6.200l.6-8.700M6.800 7v3.700M9.200 7v3.700"},
        {QStringLiteral("close"), "M4 4l8 8M12 4l-8 8"},
        {QStringLiteral("back"), "M10 3L5 8l5 5"},
        {QStringLiteral("next"), "M6 3l5 5-5 5"},
        {QStringLiteral("info"), "M14 8a6 6 0 1 1-12 0a6 6 0 1 1 12 0zM8 7.300v3.700M8 5h.01"},
    };
    return p;
}

QImage Glyphs::requestImage(const QString &id, QSize *size, const QSize &)
{
    const QStringList part = id.split(u'/');
    const bool full = part.value(0) == u"starFull";
    const int px = std::clamp(part.value(1).toInt(), 1, 1024);
    const QColor colour(u'#' + part.value(2));
    QImage image(px, px, QImage::Format_ARGB32_Premultiplied);
    image.fill(Qt::transparent);
    const QByteArray name = colour.name().toLatin1();
    const QByteArray svg = QByteArray("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'><path stroke-width='1.4' stroke-linecap='round' stroke-linejoin='round' stroke='")
        + name + "' fill='" + (full ? name : QByteArray("none")) + "' d='" + paths().value(full ? QStringLiteral("star") : part.value(0), "") + "'/></svg>";
    QPainter painter(&image);
    painter.setOpacity(colour.alphaF());
    QSvgRenderer(svg).render(&painter, QRectF(0, 0, px, px));
    if (size) *size = image.size();
    return image;
}
