#include "TileLayout.h"
#include <algorithm>
#include <cmath>

double TileLayout::margin(Mode mode, double gap)
{
    return mode == List ? 20.0 : std::min(20.0, std::round(gap * 20.0 / 6.0));
}
double TileLayout::radius(double gap) { return std::min(5.0, gap); }

void TileLayout::build(const std::vector<Item> &items, const Input &in)
{
    m_rects.assign(items.size(), QRectF());
    m_headings.clear();
    m_across = in.mode == Film;
    m_length = 0;
    const int n = int(items.size());
    if (!n) return;

    const double pad = margin(in.mode, in.gap), gap = in.gap;
    const bool snug = pad < 12;

    if (in.mode == Film) {
        const double thumb = 72, top = in.grouped ? 20 : 0;
        double x = 4;
        for (int i = 0; i < n; ++i) {
            if (i && items[i].group != items[i - 1].group) x += 16 - 6;
            if (!i || items[i].group != items[i - 1].group) m_headings.push_back({x, i, 0});
            m_headings.back().count++;
            const double w = std::clamp(std::round(items[i].aspect * thumb), 24.0, 260.0);
            m_rects[i] = QRectF(x, top, w, thumb);
            x += w + 6;
        }
        m_length = x - 6 + 4;
        return;
    }

    const double room = std::max(80.0, in.width - 2 * pad);
    const double target = (in.mode == Squares ? 196.0 : 232.0) * in.size;
    double y = pad + in.top;

    for (int first = 0; first < n;) {
        int last = first;
        while (last + 1 < n && items[last + 1].group == items[first].group) ++last;
        if (first) y += (snug ? gap : 22) - gap;
        if (in.grouped) {
            m_headings.push_back({y + (snug ? 16 : 0), first, last - first + 1});
            y += snug ? 16 + 21 + 8 + gap : 21 + 2 + gap;
        }
        if (in.mode == List) {
            const double h = std::round(in.tall ? 116 * std::max(1.0, in.row) : 46 * in.row);
            for (int i = first; i <= last; ++i, y += h + 2) m_rects[i] = QRectF(pad, y, room, h);
        } else {
            int row = first;
            double sum = 0;
            auto close = [&](int to, double h, bool full) {
                const double space = room - gap * (to - row);
                double c = 0, x0 = 0, x = pad;
                const double rh = std::round(h);
                for (int i = row; i <= to; ++i) {
                    c += in.mode == Squares ? 1.0 : std::clamp(items[i].aspect, 0.3, 4.0);
                    const double x1 = std::round(full ? c / sum * space : c * h);
                    m_rects[i] = QRectF(x, y, x1 - x0, rh);
                    x += x1 - x0 + gap;
                    x0 = x1;
                }
                y += rh + gap;
                row = to + 1;
                sum = 0;
            };
            for (int i = first; i <= last; ++i) {
                sum += in.mode == Squares ? 1.0 : std::clamp(items[i].aspect, 0.3, 4.0);
                const double h = (room - gap * (i - row)) / sum;
                if (h <= target * 1.12) close(i, h, true);
            }
            if (row <= last) close(last, std::min(target, (room - gap * (last - row)) / sum), false);
        }
        first = last + 1;
    }
    m_length = y - (in.mode == List ? 2 : gap) + pad;
}

std::pair<int, int> TileLayout::visible(double from, double to) const
{
    auto a = std::partition_point(m_rects.begin(), m_rects.end(), [&](const QRectF &r) { return end(r) < from; });
    auto b = std::partition_point(a, m_rects.end(), [&](const QRectF &r) { return start(r) <= to; });
    if (a == b) return {0, -1};
    return {int(a - m_rects.begin()), int(b - m_rects.begin()) - 1};
}

int TileLayout::mostVisible(double window) const
{
    int most = 0, a = 0;
    for (int b = 0; b < int(m_rects.size()); ++b) {
        while (end(m_rects[a]) < start(m_rects[b]) - window) ++a;
        most = std::max(most, b - a + 1);
    }
    return most;
}

int TileLayout::headingAt(double pos) const
{
    auto h = std::partition_point(m_headings.begin(), m_headings.end(), [&](const Heading &x) { return x.pos <= pos; });
    return std::max(0, int(h - m_headings.begin()) - 1);
}

int TileLayout::neighbour(int i, int dx, int dy) const
{
    const int n = int(m_rects.size());
    if (!n) return -1;
    i = std::clamp(i, 0, n - 1);
    if (dx || m_across) return std::clamp(i + (dx ? dx : dy), 0, n - 1);
    // Up and down: the picture of the next row whose middle is closest.
    const double y = m_rects[i].top(), mid = m_rects[i].center().x();
    int k = i;
    while (k >= 0 && k < n && m_rects[k].top() == y) k += dy;
    if (k < 0 || k >= n) return i;
    const double row = m_rects[k].top();
    int best = k;
    for (; k >= 0 && k < n && m_rects[k].top() == row; k += dy)
        if (std::abs(m_rects[k].center().x() - mid) < std::abs(m_rects[best].center().x() - mid)) best = k;
    return best;
}
