#include "TreeWatch.h"
#include <QDir>
#include <vector>
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <cfgmgr32.h>
#include <process.h>

// The disk is to be ejected, which an open folder would prevent.
static DWORD CALLBACK onDisk(HCMNOTIFICATION, void *watch, CM_NOTIFY_ACTION action, PCM_NOTIFY_EVENT_DATA, DWORD)
{
    if (action == CM_NOTIFY_ACTION_DEVICEQUERYREMOVE) static_cast<TreeWatch *>(watch)->letGo();
    return ERROR_SUCCESS;
}

TreeWatch::TreeWatch(const QString &folder, Told told)
    : m_folder(folder), m_told(std::move(told)), m_stop(CreateEventW(nullptr, TRUE, FALSE, nullptr)), m_closed(CreateEventW(nullptr, TRUE, FALSE, nullptr))
{
    m_thread = reinterpret_cast<HANDLE>(_beginthreadex(nullptr, 0, [](void *watch) -> unsigned { static_cast<TreeWatch *>(watch)->run(); return 0; }, this, 0, nullptr));
    if (!m_thread) m_alive = false;
}

TreeWatch::~TreeWatch()
{
    SetEvent(m_stop);
    if (m_thread) {
        while (WaitForSingleObject(m_thread, 200) == WAIT_TIMEOUT) CancelSynchronousIo(m_thread); // a server that does not answer
        CloseHandle(m_thread);
    }
    CloseHandle(m_stop);
    CloseHandle(m_closed);
}

void TreeWatch::letGo()
{
    SetEvent(m_stop);
    WaitForSingleObject(m_closed, 2000);
}

void TreeWatch::run()
{
    const std::wstring path = QDir::toNativeSeparators(m_folder).toStdWString();
    const HANDLE dir = CreateFileW(path.c_str(), FILE_LIST_DIRECTORY, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
                                   FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OVERLAPPED, nullptr);
    if (dir == INVALID_HANDLE_VALUE) {
        m_alive = false;
        SetEvent(m_closed);
        return;
    }
    CM_NOTIFY_FILTER filter{};
    filter.cbSize = sizeof filter;
    filter.FilterType = CM_NOTIFY_FILTER_TYPE_DEVICEHANDLE;
    filter.u.DeviceHandle.hTarget = dir;
    HCMNOTIFICATION notice = nullptr;
    if (CM_Register_Notification(&filter, this, onDisk, &notice) != CR_SUCCESS) notice = nullptr; // as with a folder on a server

    const QString base = m_folder.endsWith(u'/') ? m_folder : m_folder + u'/';
    std::vector<DWORD> buffer(16 * 1024); // 64 KB, the most that a server takes
    OVERLAPPED io{};
    io.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    for (;;) {
        ResetEvent(io.hEvent);
        if (!ReadDirectoryChangesW(dir, buffer.data(), DWORD(buffer.size() * sizeof(DWORD)), TRUE,
                                   FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_DIR_NAME | FILE_NOTIFY_CHANGE_SIZE | FILE_NOTIFY_CHANGE_LAST_WRITE, nullptr, &io, nullptr)) break;
        const HANDLE both[] = {m_stop, io.hEvent};
        DWORD bytes = 0;
        if (WaitForMultipleObjects(2, both, FALSE, INFINITE) != WAIT_OBJECT_0 + 1) {
            CancelIoEx(dir, &io);
            GetOverlappedResult(dir, &io, &bytes, TRUE); // the buffer is in use until then
            break;
        }
        if (!GetOverlappedResult(dir, &io, &bytes, FALSE)) {
            if (GetLastError() != ERROR_NOTIFY_ENUM_DIR) break;
            bytes = 0;
        }
        QStringList folders;
        for (const char *at = reinterpret_cast<const char *>(buffer.data()); bytes;) {
            const auto *n = reinterpret_cast<const FILE_NOTIFY_INFORMATION *>(at);
            const QString full = base + QDir::fromNativeSeparators(QString::fromWCharArray(n->FileName, n->FileNameLength / sizeof(WCHAR)));
            // A folder counts as changed when something in it did, and that is told on its own.
            const DWORD kind = n->Action == FILE_ACTION_MODIFIED ? GetFileAttributesW(QDir::toNativeSeparators(full).toStdWString().c_str()) : 0;
            if (kind == INVALID_FILE_ATTRIBUTES || !(kind & FILE_ATTRIBUTE_DIRECTORY)) {
                const QString in = full.left(full.lastIndexOf(u'/'));
                const QString folder = in.size() < m_folder.size() ? m_folder : in; // C:/ keeps its slash
                if (!folders.contains(folder)) folders << folder;
            }
            if (!n->NextEntryOffset) break;
            at += n->NextEntryOffset;
        }
        if (!bytes || !folders.isEmpty()) m_told(folders);
    }
    m_alive = false;
    CloseHandle(io.hEvent);
    CloseHandle(dir);
    SetEvent(m_closed); // first this: the notice below waits for a call that may be waiting for it
    if (notice) CM_Unregister_Notification(notice);
}
