#pragma once
#include <QAbstractNativeEventFilter>
#include <QQuickWindow>

// The window of a modern Windows program: a bar of 40 points as in Explorer (measured) instead of the 32 of the system, and Mica behind it on Windows 11.
// The system still moves, snaps and resizes the window; it only is told where the bar and its buttons are.
class WinFrame : public QObject, public QAbstractNativeEventFilter
{
    Q_OBJECT
    Q_PROPERTY(bool glass READ glass CONSTANT)          // the system draws its material behind the window
    Q_PROPERTY(QString icons READ icons CONSTANT)       // font with the signs of the buttons
    Q_PROPERTY(qreal inset READ inset NOTIFY changed)   // a maximized window reaches over the edge of the screen by this
    Q_PROPERTY(bool maximized READ maximized NOTIFY changed)
    Q_PROPERTY(bool over READ over NOTIFY changed)      // the mouse is on the middle button; the system asks for it because of its layouts
    Q_PROPERTY(bool down READ down NOTIFY changed)
public:
    static constexpr int bar = 40, button = 46;
    WinFrame();
    ~WinFrame() override;
    void take(QQuickWindow *window); // before it is shown
    void shown();                    // and after it
    bool glass() const { return m_glass; }
    QString icons() const { return m_icons; }
    qreal inset() const { return m_inset; }
    bool maximized() const { return m_maximized; }
    bool over() const { return m_over; }
    bool down() const { return m_down; }
    Q_INVOKABLE void dark(bool on);
    Q_INVOKABLE void toggle();
    bool nativeEventFilter(const QByteArray &type, void *message, qintptr *result) override;
signals:
    void changed();

private:
    void look();
    void middle(bool over, bool down);
    int border() const;
    QQuickWindow *m_window = nullptr;
    quintptr m_handle = 0;
    QString m_icons;
    qreal m_inset = 0;
    bool m_glass = false, m_maximized = false, m_over = false, m_down = false;
};
