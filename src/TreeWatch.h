#pragma once
#include <QStringList>
#include <atomic>
#include <functional>

/// Windows only. Watches a folder with all that is inside through one handle of the top folder. QFileSystemWatcher needs a handle
/// for every folder, and Windows does not let anybody rename a folder while a handle inside of it is open.
class TreeWatch
{
public:
    /// Called from another thread with the folders in which something changed; with none when the system lost count.
    using Told = std::function<void(const QStringList &)>;
    TreeWatch(const QString &folder, Told told);
    ~TreeWatch();
    TreeWatch(const TreeWatch &) = delete;
    TreeWatch &operator=(const TreeWatch &) = delete;
    /// False when the folder went away or its disk is being ejected.
    bool alive() const { return m_alive; }
    /// Closes the folder and waits a moment for it.
    void letGo();

private:
    void run();
    const QString m_folder;
    const Told m_told;
    std::atomic<bool> m_alive = true;
    void *m_stop, *m_closed, *m_thread; // handles
};
