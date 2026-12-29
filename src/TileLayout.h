#pragma once
#include <QRectF>
#include <QString>
#include <vector>

// Places every picture of the current view. Positions are exact for all pictures, so the scroll bar does
// not jump and the open animation always knows where a tile is, also when that tile is not on screen.
class TileLayout
{
public:
    enum Mode { Tiles, Squares, List, Film };
    struct Input {
        Mode mode = Tiles;
        double width = 1048;   // of the pane, with margins
        double gap = 6;
        double size = 1;       // tile size factor, 0.4 to 2.4
        bool grouped = false;
        double row = 1;        // size factor of the rows of the list, 0.7 to 5
        double top = 0;        // room above the pictures, for albums; not in the film strip
        bool tall = false;     // rows with room for the whole path, for duplicates
    };
    struct Item { double aspect; qint64 group; };
    struct Heading { double pos; int first; int count; };

    void build(const std::vector<Item> &items, const Input &in);

    static double margin(Mode mode, double gap);
    static double radius(double gap);

    const std::vector<QRectF> &rects() const { return m_rects; }
    const std::vector<Heading> &headings() const { return m_headings; }
    double length() const { return m_length; } // height, or width for the film strip
    // First and last item that touch [from, to]. Last is -1 when there is none.
    std::pair<int, int> visible(double from, double to) const;
    // The most items any window of this length can touch.
    int mostVisible(double window) const;
    int headingAt(double pos) const;
    int neighbour(int index, int dx, int dy) const;

private:
    double start(const QRectF &r) const { return m_across ? r.left() : r.top(); }
    double end(const QRectF &r) const { return m_across ? r.right() : r.bottom(); }
    std::vector<QRectF> m_rects;
    std::vector<Heading> m_headings;
    double m_length = 0;
    bool m_across = false;
};
