#include "WinFrame.h"
#include <QFontDatabase>
#include <QGuiApplication>
#include <QOperatingSystemVersion>
#include <windows.h>
#include <windowsx.h>
#include <dwmapi.h>

WinFrame::WinFrame()
{
    // The material came with Windows 11 22H2.
    m_glass = QOperatingSystemVersion::current() >= QOperatingSystemVersion(QOperatingSystemVersion::Windows, 10, 0, 22621);
    m_icons = QFontDatabase::hasFamily(QStringLiteral("Segoe Fluent Icons")) ? QStringLiteral("Segoe Fluent Icons") : QStringLiteral("Segoe MDL2 Assets");
    if (m_glass) {
        QQuickWindow::setDefaultAlphaBuffer(true);
        QFont font = QGuiApplication::font(); // coloured edges of letters need a solid ground
        font.setStyleStrategy(QFont::StyleStrategy(font.styleStrategy() | QFont::NoSubpixelAntialias));
        QGuiApplication::setFont(font);
    }
    qApp->installNativeEventFilter(this);
}
WinFrame::~WinFrame() { if (qApp) qApp->removeNativeEventFilter(this); }

int WinFrame::border() const
{
    const UINT dpi = GetDpiForWindow(HWND(m_handle));
    return GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
}

void WinFrame::take(QQuickWindow *window)
{
    m_window = window;
    const UINT dpi = UINT(qRound(window->devicePixelRatio() * 96));
    const int top = GetSystemMetricsForDpi(SM_CYCAPTION, dpi) + GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
    window->setProperty("_q_windowsCustomMargins", QVariant::fromValue(QMargins(0, -top, 0, 0))); // Qt reads it when it makes the window
    m_handle = quintptr(window->winId());
    const HWND w = HWND(m_handle);
    if (m_glass) {
        // Without the system menu in its style the system draws no buttons of its own under ours. The menu itself still opens.
        SetWindowLongPtrW(w, GWL_STYLE, GetWindowLongPtrW(w, GWL_STYLE) & ~WS_SYSMENU);
        const MARGINS all{-1, -1, -1, -1};
        DwmExtendFrameIntoClientArea(w, &all);
        const DWM_SYSTEMBACKDROP_TYPE mica = DWMSBT_MAINWINDOW;
        DwmSetWindowAttribute(w, DWMWA_SYSTEMBACKDROP_TYPE, &mica, sizeof mica);
    }
    look();
}

void WinFrame::shown()
{
    // Qt counted with the usual bar when it made the window, so it has to measure again.
    const HWND w = HWND(m_handle);
    RECT r;
    GetWindowRect(w, &r);
    const UINT flags = SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE;
    SetWindowPos(w, nullptr, 0, 0, r.right - r.left, r.bottom - r.top + 1, flags | SWP_FRAMECHANGED);
    SetWindowPos(w, nullptr, 0, 0, r.right - r.left, r.bottom - r.top, flags);
    InvalidateRect(w, nullptr, TRUE);
}

void WinFrame::dark(bool on)
{
    const BOOL value = on;
    DwmSetWindowAttribute(HWND(m_handle), DWMWA_USE_IMMERSIVE_DARK_MODE, &value, sizeof value);
}

void WinFrame::toggle() { ShowWindow(HWND(m_handle), IsZoomed(HWND(m_handle)) ? SW_RESTORE : SW_MAXIMIZE); }

void WinFrame::look()
{
    const bool zoomed = IsZoomed(HWND(m_handle));
    const qreal in = zoomed ? border() / m_window->devicePixelRatio() : 0;
    if (zoomed == m_maximized && in == m_inset) return;
    m_maximized = zoomed; m_inset = in;
    emit changed();
}

void WinFrame::middle(bool over, bool down)
{
    if (over == m_over && down == m_down) return;
    m_over = over; m_down = down;
    emit changed();
}

bool WinFrame::nativeEventFilter(const QByteArray &, void *message, qintptr *result)
{
    const MSG &m = *static_cast<MSG *>(message);
    if (!m_handle || quintptr(m.hwnd) != m_handle) return false;
    switch (m.message) {
    case WM_ERASEBKGND: { // the system leaves white, which would hide its material; black without a cover is see-through there
        if (!m_glass) return false;
        RECT r;
        GetClientRect(m.hwnd, &r);
        FillRect(HDC(m.wParam), &r, HBRUSH(GetStockObject(BLACK_BRUSH)));
        *result = 1;
        return true;
    }
    case WM_SIZE:
    case WM_DPICHANGED:
        QMetaObject::invokeMethod(this, &WinFrame::look, Qt::QueuedConnection); // after Qt has taken it in
        return false;
    case WM_NCHITTEST: {
        const LRESULT hit = DefWindowProcW(m.hwnd, m.message, m.wParam, m.lParam);
        if (hit == HTLEFT || hit == HTRIGHT || hit == HTBOTTOM || hit == HTBOTTOMLEFT || hit == HTBOTTOMRIGHT) { *result = hit; return true; }
        POINT p{GET_X_LPARAM(m.lParam), GET_Y_LPARAM(m.lParam)};
        ScreenToClient(m.hwnd, &p);
        RECT r;
        GetClientRect(m.hwnd, &r);
        const qreal k = m_window->devicePixelRatio();
        const int edge = border(), side = int(8 * k);
        if (!m_maximized && p.y < edge) { *result = p.x < side ? HTTOPLEFT : p.x >= r.right - side ? HTTOPRIGHT : HTTOP; return true; }
        if (p.y >= (bar + m_inset) * k) { *result = HTCLIENT; return true; }
        const int place = int((r.right - p.x) / (button * k)); // 0 close, 1 maximize, 2 minimize
        *result = place == 1 ? HTMAXBUTTON : place <= 2 ? HTCLIENT : HTCAPTION;
        return true;
    }
    case WM_NCMOUSEMOVE: {
        middle(m.wParam == HTMAXBUTTON, m_down && m.wParam == HTMAXBUTTON);
        TRACKMOUSEEVENT t{sizeof t, TME_LEAVE | TME_NONCLIENT, m.hwnd, 0};
        TrackMouseEvent(&t);
        return false;
    }
    case WM_NCMOUSELEAVE:
    case WM_MOUSEMOVE:
        middle(false, false);
        return false;
    case WM_NCLBUTTONDOWN:
    case WM_NCLBUTTONDBLCLK:
        if (m.wParam != HTMAXBUTTON) return false;
        middle(true, true);
        *result = 0;
        return true;
    case WM_NCLBUTTONUP:
        if (m.wParam != HTMAXBUTTON) return false;
        if (m_down) { middle(false, false); toggle(); }
        *result = 0;
        return true;
    case WM_NCRBUTTONUP:
        if (m.wParam != HTCAPTION) return false;
        {
            HMENU menu = GetSystemMenu(m.hwnd, FALSE);
            const auto can = [&](UINT what, bool on) { EnableMenuItem(menu, what, MF_BYCOMMAND | (on ? MF_ENABLED : MF_GRAYED)); };
            can(SC_RESTORE, m_maximized); can(SC_MAXIMIZE, !m_maximized); can(SC_MOVE, !m_maximized); can(SC_SIZE, !m_maximized); can(SC_MINIMIZE, true); can(SC_CLOSE, true);
            if (const int what = TrackPopupMenu(menu, TPM_RETURNCMD, GET_X_LPARAM(m.lParam), GET_Y_LPARAM(m.lParam), 0, m.hwnd, nullptr)) PostMessageW(m.hwnd, WM_SYSCOMMAND, WPARAM(what), 0);
        }
        *result = 0;
        return true;
    }
    return false;
}
