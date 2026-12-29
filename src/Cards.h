#pragma once
#include <QPointF>
#include <QRectF>
#include <algorithm>
#include <cmath>
#include <vector>

// Places of albums and folders shown as tiles above the pictures: a grid that does not stretch when there are few.
// The same rules as ../mac/Core/Cards.swift.
struct CardLayout {
    static constexpr double pad = 20, text = 42, between = 14, below = 18;
    std::vector<QRectF> rects;
    int columns = 1;
    double bottom = 0; // 0 without cards

    void build(int count, double width, double size)
    {
        rects.clear();
        columns = 1;
        bottom = 0;
        if (count <= 0) return;
        const double room = std::max(80.0, width - 2 * pad);
        columns = std::max(1, int((room + between) / (225 * size + between)));
        const double w = (room - between * (columns - 1)) / columns, h = std::round(w * 0.73) + text;
        for (int i = 0; i < count; ++i) {
            const double x = pad + (i % columns) * (w + between);
            rects.push_back(QRectF(std::round(x), pad + (i / columns) * (h + below), std::round(x + w) - std::round(x), h));
        }
        bottom = rects.back().bottom();
    }
    int at(const QPointF &p) const
    {
        for (int i = 0; i < int(rects.size()); ++i)
            if (rects[i].contains(p)) return i;
        return -1;
    }
};
