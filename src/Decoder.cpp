#include "Decoder.h"
#include "Metadata.h"
#include "Picture.h"
#include "Thumbnails.h"
#include <QCoreApplication>
#include <QDataStream>
#include <QDeadlineTimer>
#include <QElapsedTimer>
#include <QFile>
#include <QImageReader>
#include <QLibraryInfo>
#include <QMutex>
#include <QThread>
#include <QWaitCondition>
#include <algorithm>
#include <functional>
#include <memory>
#include <thread>
#include <vector>
#ifdef Q_OS_WIN
#include <windows.h>
#include <sddl.h>
#include <io.h>
#include <fcntl.h>
#else
#include <cerrno>
#include <csignal>
#include <fcntl.h>
#include <spawn.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>
#endif
#ifdef Q_OS_LINUX
#include <cstddef>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/landlock.h>
#include <linux/seccomp.h>
#include <sched.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#endif

namespace {
constexpr quint32 mostText = 1 << 20;      // bytes of an answer without pixels
// ms for one file, also from a slow disk. The tests cannot wait so long.
qint64 patience() { static const qint64 ms = qEnvironmentVariableIntValue("BAMBOO_TEST_DECODER"); return ms > 1 ? ms : 60'000; }
constexpr qint64 idleTime = 30'000;        // ms without work until the process ends and gives its memory back
constexpr int control = 3;                 // the first connection, number of the file in the new process

// ---- one connection: whole messages, with an open file or another connection beside them

#ifdef Q_OS_WIN
using Handle = HANDLE;
const Handle none = nullptr;
struct Wire { Handle in = none, out = none; };
void shut(Handle &h) { if (h != none) CloseHandle(h); h = none; }

bool put(const Wire &w, const void *data, qint64 size)
{
    for (auto *p = static_cast<const char *>(data); size > 0;) {
        DWORD n = 0;
        if (!WriteFile(w.out, p, DWORD(std::min<qint64>(size, 1 << 20)), &n, nullptr) || !n) return false;
        p += n; size -= n;
    }
    return true;
}
bool get(const Wire &w, void *data, qint64 size)
{
    for (auto *p = static_cast<char *>(data); size > 0;) {
        DWORD n = 0;
        if (!ReadFile(w.in, p, DWORD(std::min<qint64>(size, 1 << 20)), &n, nullptr) || !n) return false;
        p += n; size -= n;
    }
    return true;
}
#else
using Handle = int;
constexpr Handle none = -1;
struct Wire { Handle in = none, out = none; }; // both the same socket
void shut(Handle &h) { if (h != none) ::close(h); h = none; }

#ifdef MSG_NOSIGNAL
constexpr int quiet = MSG_NOSIGNAL;
#else
constexpr int quiet = 0;
#endif
bool put(const Wire &w, const void *data, qint64 size)
{
    // Only the process that decodes writes here: it may not send, and ignores the signal about an end that is gone.
    for (auto *p = static_cast<const char *>(data); size > 0;) {
        ssize_t n = ::write(w.out, p, size_t(size));
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return false;
        p += n; size -= n;
    }
    return true;
}
bool get(const Wire &w, void *data, qint64 size)
{
    for (auto *p = static_cast<char *>(data); size > 0;) {
        const ssize_t n = ::read(w.in, p, size_t(size));
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return false;
        p += n; size -= n;
    }
    return true;
}
// A message whose first byte carries an open file.
bool putWith(const Wire &w, const QByteArray &data, Handle file)
{
    char room[CMSG_SPACE(sizeof(int))] = {};
    iovec part{const_cast<char *>(data.data()), size_t(data.size())};
    msghdr m{};
    m.msg_iov = &part; m.msg_iovlen = 1; m.msg_control = room; m.msg_controllen = sizeof room;
    cmsghdr *c = CMSG_FIRSTHDR(&m);
    c->cmsg_level = SOL_SOCKET; c->cmsg_type = SCM_RIGHTS; c->cmsg_len = CMSG_LEN(sizeof(int));
    memcpy(CMSG_DATA(c), &file, sizeof(int));
    ssize_t n;
    do n = sendmsg(w.out, &m, quiet); while (n < 0 && errno == EINTR);
    for (qint64 done = n; n > 0 && done < data.size(); done += n) n = send(w.out, data.data() + done, size_t(data.size() - done), quiet);
    return n > 0;
}
bool getWith(const Wire &w, void *data, qint64 size, Handle &file)
{
    char room[CMSG_SPACE(sizeof(int))] = {};
    iovec part{data, size_t(size)};
    msghdr m{};
    m.msg_iov = &part; m.msg_iovlen = 1; m.msg_control = room; m.msg_controllen = sizeof room;
    ssize_t n;
    do n = recvmsg(w.in, &m, 0); while (n < 0 && errno == EINTR);
    if (n <= 0) return false;
    if (cmsghdr *c = CMSG_FIRSTHDR(&m); c && c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_RIGHTS) memcpy(&file, CMSG_DATA(c), sizeof(int));
    return get(w, static_cast<char *>(data) + n, size - n);
}
#endif

template <typename... T> QByteArray packed(const T &...values)
{
    QByteArray body;
    QDataStream out(&body, QIODevice::WriteOnly);
    (out << ... << values);
    const quint32 size = quint32(body.size());
    return QByteArray(reinterpret_cast<const char *>(&size), sizeof size) + body;
}

// ---- the process, as the program sees it

struct Host {
#ifdef Q_OS_WIN
    HANDLE process = nullptr, job = nullptr;
#else
    pid_t process = -1;
#endif
    Wire door;                  // for new connections
    std::vector<Wire> idle, all;
    int busy = 0;
    bool broken = false;

    bool alive() const {
#ifdef Q_OS_WIN
        return process;
#else
        return process > 0;
#endif
    }
    bool start(const QString &program);
    bool connect(Wire &mine);
    void end();                 // whoever waits for an answer gets an end of file
    ~Host()
    {
        end();
#ifdef Q_OS_WIN
        for (Wire &w : all) { shut(w.in); shut(w.out); }
        shut(door.out); shut(process); shut(job);
#else
        for (Wire &w : all) shut(w.in);
        shut(door.in);
        if (process > 0) for (int i = 0; i < 50 && waitpid(process, nullptr, WNOHANG) == 0; ++i) QThread::msleep(2);
#endif
    }
};

#ifdef Q_OS_WIN
bool Host::start(const QString &program)
{
    SECURITY_ATTRIBUTES inherit{sizeof inherit, nullptr, TRUE};
    HANDLE theirs = nullptr;
    if (!CreatePipe(&theirs, &door.out, &inherit, 0)) return false;
    SetHandleInformation(door.out, HANDLE_FLAG_INHERIT, 0);
    std::wstring line = (u'"' + QString(program).replace(u'/', u'\\') + u"\" --decode " + QString::number(quintptr(theirs))).toStdWString();
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
    std::vector<char> room(size);
    STARTUPINFOEXW s{};
    s.StartupInfo.cb = sizeof s;
    s.lpAttributeList = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(room.data());
    PROCESS_INFORMATION made{};
    // Of all open handles only this one goes over.
    bool ok = InitializeProcThreadAttributeList(s.lpAttributeList, 1, 0, &size);
    if (ok) {
        ok = UpdateProcThreadAttribute(s.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, &theirs, sizeof theirs, nullptr, nullptr)
            && CreateProcessW(nullptr, line.data(), nullptr, nullptr, TRUE, EXTENDED_STARTUPINFO_PRESENT | CREATE_SUSPENDED | CREATE_NO_WINDOW, nullptr, nullptr, &s.StartupInfo, &made);
        DeleteProcThreadAttributeList(s.lpAttributeList);
    }
    CloseHandle(theirs);
    if (!ok) return false;
    process = made.hProcess;
    // It cannot start other programs, touch windows or the clipboard, and it ends with this program.
    job = CreateJobObjectW(nullptr, nullptr);
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limit{};
    limit.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_ACTIVE_PROCESS | JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_DIE_ON_UNHANDLED_EXCEPTION;
    limit.BasicLimitInformation.ActiveProcessLimit = 1;
    JOBOBJECT_BASIC_UI_RESTRICTIONS ui{JOB_OBJECT_UILIMIT_HANDLES | JOB_OBJECT_UILIMIT_READCLIPBOARD | JOB_OBJECT_UILIMIT_WRITECLIPBOARD | JOB_OBJECT_UILIMIT_SYSTEMPARAMETERS
                                       | JOB_OBJECT_UILIMIT_DISPLAYSETTINGS | JOB_OBJECT_UILIMIT_GLOBALATOMS | JOB_OBJECT_UILIMIT_DESKTOP | JOB_OBJECT_UILIMIT_EXITWINDOWS};
    ok = job && SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limit, sizeof limit) && SetInformationJobObject(job, JobObjectBasicUIRestrictions, &ui, sizeof ui)
        && AssignProcessToJobObject(job, process);
    if (ok) ResumeThread(made.hThread);
    CloseHandle(made.hThread);
    return ok;
}

bool Host::connect(Wire &mine)
{
    HANDLE theirIn = nullptr, theirOut = nullptr;
    if (!CreatePipe(&theirIn, &mine.out, nullptr, 0)) return false;
    if (!CreatePipe(&mine.in, &theirOut, nullptr, 1 << 20)) { CloseHandle(theirIn); shut(mine.out); return false; }
    HANDLE in = nullptr, out = nullptr;
    const HANDLE me = GetCurrentProcess();
    const bool a = DuplicateHandle(me, theirIn, process, &in, 0, FALSE, DUPLICATE_SAME_ACCESS | DUPLICATE_CLOSE_SOURCE);
    const bool b = DuplicateHandle(me, theirOut, process, &out, 0, FALSE, DUPLICATE_SAME_ACCESS | DUPLICATE_CLOSE_SOURCE);
    const quint64 names[2] = {quint64(quintptr(in)), quint64(quintptr(out))};
    if (a && b && put(door, names, sizeof names)) return true;
    shut(mine.in); shut(mine.out);
    return false;
}

void Host::end()
{
    broken = true;
    if (process) TerminateProcess(process, 1);
}
#else
bool Host::start(const QString &program)
{
    int ends[2];
#ifdef SOCK_CLOEXEC
    if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, ends)) return false;
#else
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, ends)) return false;
    fcntl(ends[0], F_SETFD, FD_CLOEXEC); fcntl(ends[1], F_SETFD, FD_CLOEXEC);
#endif
    if (ends[0] == control) std::swap(ends[0], ends[1]); // the end that goes over gets this number
    door.in = door.out = ends[0];
    posix_spawn_file_actions_t files;
    posix_spawn_file_actions_init(&files);
    posix_spawn_file_actions_adddup2(&files, ends[1], control);
    posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0);
    QByteArray path = QFile::encodeName(program), what = "--decode";
    char *args[] = {path.data(), what.data(), nullptr};
    const int failed = posix_spawn(&process, path.constData(), &files, nullptr, args, environ);
    posix_spawn_file_actions_destroy(&files);
    ::close(ends[1]);
    if (failed) process = -1;
    return !failed;
}

bool Host::connect(Wire &mine)
{
    int ends[2];
#ifdef SOCK_CLOEXEC
    if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, ends)) return false;
#else
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, ends)) return false;
    fcntl(ends[0], F_SETFD, FD_CLOEXEC); fcntl(ends[1], F_SETFD, FD_CLOEXEC);
#endif
    const int room = 1 << 20;
    setsockopt(ends[1], SOL_SOCKET, SO_SNDBUF, &room, sizeof room);
    const bool ok = putWith(door, QByteArray(1, 'w'), ends[1]);
    ::close(ends[1]);
    if (!ok) { ::close(ends[0]); return false; }
    mine.in = mine.out = ends[0];
    return true;
}

void Host::end()
{
    broken = true;
    if (process > 0) ::kill(process, SIGKILL);
    for (const Wire &w : all) ::shutdown(w.in, SHUT_RDWR); // also when it hangs on a dead disk and cannot be killed
}
#endif

// ---- requests

// Held as long as a request runs.
struct Lease { std::shared_ptr<Host> host; Wire wire; QDeadlineTimer until; };

class Client
{
public:
    QString program;

    // Sends a request and reads the answer. With an image the pixels follow it.
    Decoder::Answer ask(bool alone, const QByteArray &body, QFile &file, const std::function<bool(const Wire &, const QByteArray &)> &take)
    {
        std::shared_ptr<Lease> l = lease(alone);
        if (!l) return Decoder::NotAsked;
        const bool ok = send(*l, body, file) && [&] {
            quint32 size = 0;
            if (!get(l->wire, &size, sizeof size) || size > mostText) return false;
            QByteArray answer(size, Qt::Uninitialized);
            return get(l->wire, answer.data(), size) && take(l->wire, answer);
        }();
        const QMutexLocker hold(&m_lock);
        std::erase(m_leases, l);
        --l->host->busy;
        m_quiet.start();
        if (ok && !l->host->broken) l->host->idle.push_back(l->wire);
        else l->host->end();
        m_free.wakeAll();
        return ok ? Decoder::Read : m_stopped ? Decoder::NotAsked : Decoder::Broke;
    }

    void stop()
    {
        const QMutexLocker hold(&m_lock);
        m_stopped = true;
        for (auto *h : {&m_many, &m_one}) if (*h) { (*h)->end(); h->reset(); }
        m_free.wakeAll();
        m_tick.wakeAll();
    }
    ~Client()
    {
        stop();
        if (m_watch.joinable()) m_watch.join();
    }

    QMutex alone; // files that are read one by one, after something broke the process

private:
    std::shared_ptr<Lease> lease(bool single)
    {
        const QMutexLocker hold(&m_lock);
        std::shared_ptr<Host> &host = single ? m_one : m_many;
        const size_t most = single ? 1 : size_t(std::clamp(QThread::idealThreadCount() * 2 + 2, 6, 64));
        while (!m_stopped) {
            if (host && host->broken) host.reset();
            if (!host) {
                host = std::make_shared<Host>();
                if (!host->start(program)) { qWarning("The process that reads pictures did not start"); host.reset(); return {}; }
                if (!m_watch.joinable()) m_watch = std::thread([this] { watch(); });
            }
            Wire w;
            if (!host->idle.empty()) { w = host->idle.back(); host->idle.pop_back(); }
            else if (host->all.size() < most) {
                if (!host->connect(w)) { host->end(); host.reset(); return {}; }
                host->all.push_back(w);
            } else { m_free.wait(&m_lock); continue; }
            ++host->busy;
            m_leases.push_back(std::make_shared<Lease>(Lease{host, w, QDeadlineTimer(patience())}));
            return m_leases.back();
        }
        return {};
    }

    bool send(const Lease &l, const QByteArray &body, QFile &file)
    {
#ifdef Q_OS_WIN
        HANDLE theirs = nullptr;
        if (!DuplicateHandle(GetCurrentProcess(), HANDLE(_get_osfhandle(file.handle())), l.host->process, &theirs, FILE_GENERIC_READ, FALSE, 0)) return false;
        const quint64 name = quint64(quintptr(theirs));
        return put(l.wire, &name, sizeof name) && put(l.wire, body.data(), body.size());
#else
        return putWith(l.wire, body, file.handle());
#endif
    }

    // Ends a process that hangs, or that has had nothing to do for a while.
    void watch()
    {
        const QMutexLocker hold(&m_lock);
        while (!m_stopped) {
            m_tick.wait(&m_lock, 500);
            for (const auto &l : m_leases) if (l->until.hasExpired()) l->host->end();
            for (auto *h : {&m_many, &m_one}) if (*h && !(*h)->busy && m_quiet.isValid() && m_quiet.hasExpired(idleTime)) h->reset();
        }
    }

    QMutex m_lock;
    QWaitCondition m_free, m_tick;
    std::shared_ptr<Host> m_many, m_one;
    std::vector<std::shared_ptr<Lease>> m_leases;
    QElapsedTimer m_quiet;
    std::thread m_watch;
    bool m_stopped = false;
};

std::unique_ptr<Client> client;

// A picture that breaks the process also ends the requests beside it. Alone in a second try it can only blame itself.
Decoder::Answer ask(const QByteArray &body, QFile &file, const std::function<bool(const Wire &, const QByteArray &)> &take)
{
    if (const auto a = client->ask(false, body, file, take); a != Decoder::Broke) return a;
    const QMutexLocker one(&client->alone);
    return client->ask(true, body, file, take);
}
}

void Decoder::use(const QString &program)
{
    client.reset();
    if (program.isEmpty()) return;
    client = std::make_unique<Client>();
    client->program = program;
}

void Decoder::stop() { if (client) client->stop(); }
bool Decoder::on() { return bool(client); }

Decoder::Answer Decoder::info(QFile &file, Picture &p)
{
    return ask(packed(quint8('i'), qint32(0), p.name(), p.modified), file, [&](const Wire &, const QByteArray &answer) {
        QDataStream in(answer);
        qint32 w = 0, h = 0;
        in >> w >> h >> p.camera >> p.taken >> p.takenFromFile >> p.shut;
        p.width = std::max(w, 0);
        p.height = std::max(h, 0);
        p.camera.truncate(200);
        return in.status() == QDataStream::Ok;
    });
}

QImage Decoder::image(QFile &file, const QString &name, int pixels, QString *error)
{
    QImage image;
    QString problem;
    const bool ok = Read == ask(packed(quint8('d'), qint32(pixels), name, qint64(0)), file, [&](const Wire &wire, const QByteArray &answer) {
        QDataStream in(answer);
        qint32 w = 0, h = 0;
        bool alpha = false;
        in >> w >> h >> alpha >> problem;
        if (in.status() != QDataStream::Ok) return false;
        if (!w && !h) return true; // not a picture; the problem says why
        if (w < 1 || h < 1 || w > pixels || h > pixels) return false;
        image = QImage(w, h, alpha ? QImage::Format_RGBA8888_Premultiplied : QImage::Format_RGBX8888);
        return !image.isNull() && get(wire, image.bits(), image.sizeInBytes());
    });
    if (!ok) image = {};
    if (error && image.isNull()) *error = ok ? problem.left(500) : QStringLiteral("The picture could not be read");
    return image;
}

// ---- the other side

namespace {
#ifdef Q_OS_LINUX
// Files, the network and other processes are out of reach from here on. What is already open stays open.
void lockDown()
{
    prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0);
    prctl(PR_SET_DUMPABLE, 0, 0, 0, 0);
    const rlimit nothing{0, 0};
    setrlimit(RLIMIT_CORE, &nothing);
    setrlimit(RLIMIT_FSIZE, &nothing);
    if (QFile f(QStringLiteral("/proc/self/oom_score_adj")); f.open(QIODevice::WriteOnly)) f.write("500"); // the first to go when memory runs out

    // Libraries and time zones may still be read, nothing of the user, and nothing may be written.
    const long version = syscall(SYS_landlock_create_ruleset, nullptr, 0, LANDLOCK_CREATE_RULESET_VERSION);
    if (version > 0) {
        landlock_ruleset_attr all{};
        all.handled_access_fs = LANDLOCK_ACCESS_FS_EXECUTE | LANDLOCK_ACCESS_FS_WRITE_FILE | LANDLOCK_ACCESS_FS_READ_FILE | LANDLOCK_ACCESS_FS_READ_DIR | LANDLOCK_ACCESS_FS_REMOVE_DIR
            | LANDLOCK_ACCESS_FS_REMOVE_FILE | LANDLOCK_ACCESS_FS_MAKE_CHAR | LANDLOCK_ACCESS_FS_MAKE_DIR | LANDLOCK_ACCESS_FS_MAKE_REG | LANDLOCK_ACCESS_FS_MAKE_SOCK
            | LANDLOCK_ACCESS_FS_MAKE_FIFO | LANDLOCK_ACCESS_FS_MAKE_BLOCK | LANDLOCK_ACCESS_FS_MAKE_SYM;
        if (version >= 2) all.handled_access_fs |= LANDLOCK_ACCESS_FS_REFER;
        if (version >= 3) all.handled_access_fs |= LANDLOCK_ACCESS_FS_TRUNCATE;
        const int rules = int(syscall(SYS_landlock_create_ruleset, &all, offsetof(landlock_ruleset_attr, handled_access_fs) + sizeof all.handled_access_fs, 0));
        const auto open = [&](const QByteArray &path, bool folder) {
            landlock_path_beneath_attr rule{};
            rule.parent_fd = ::open(path.constData(), O_PATH | O_CLOEXEC);
            if (rule.parent_fd < 0) return;
            rule.allowed_access = LANDLOCK_ACCESS_FS_READ_FILE | (folder ? LANDLOCK_ACCESS_FS_READ_DIR | LANDLOCK_ACCESS_FS_EXECUTE : 0);
            syscall(SYS_landlock_add_rule, rules, LANDLOCK_RULE_PATH_BENEATH, &rule, 0);
            ::close(rule.parent_fd);
        };
        for (const char *p : {"/usr", "/lib", "/lib64", "/sys/devices/system/cpu"}) open(p, true);
        for (const char *p : {"/etc/ld.so.cache", "/etc/localtime"}) open(p, false);
        open(QFile::encodeName(QLibraryInfo::path(QLibraryInfo::PluginsPath)), true);
        open(QFile::encodeName(QLibraryInfo::path(QLibraryInfo::LibrariesPath)), true);
        syscall(SYS_landlock_restrict_self, rules, 0);
        ::close(rules);
    }

    // Calls that decoding never needs. They answer "not permitted", so a library that only tries goes on.
    std::vector<sock_filter> f;
    const auto load = [&](size_t at) { f.push_back(BPF_STMT(BPF_LD | BPF_W | BPF_ABS, __u32(at))); };
    const auto give = [&](__u32 what) { f.push_back(BPF_STMT(BPF_RET | BPF_K, what)); };
    const auto unless = [&](__u32 value, __u32 what) { f.push_back(BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, value, 0, 1)); give(what); };
    constexpr __u32 no = SECCOMP_RET_ERRNO | EPERM;
#if defined(__x86_64__)
    constexpr __u32 machine = AUDIT_ARCH_X86_64;
#elif defined(__aarch64__)
    constexpr __u32 machine = AUDIT_ARCH_AARCH64;
#else
    constexpr __u32 machine = 0;
#endif
    if (!machine) return;
    load(offsetof(seccomp_data, arch));
    f.push_back(BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, machine, 1, 0));
    give(SECCOMP_RET_KILL_PROCESS);
    load(offsetof(seccomp_data, nr));
#ifdef __x86_64__
    f.push_back(BPF_JUMP(BPF_JMP | BPF_JGE | BPF_K, 0x40000000, 0, 1)); // the second set of numbers for the same calls
    give(SECCOMP_RET_KILL_PROCESS);
#endif
    for (const long call : {
#ifdef __x86_64__
             SYS_fork, SYS_vfork, SYS_chmod, SYS_chown, SYS_lchown, SYS_utime, SYS_utimes, SYS_futimesat,
#endif
             SYS_socket, SYS_socketpair, SYS_connect, SYS_bind, SYS_listen, SYS_accept, SYS_accept4, SYS_sendto, SYS_sendmsg, SYS_sendmmsg,
             SYS_execve, SYS_execveat, SYS_ptrace, SYS_process_vm_readv, SYS_process_vm_writev, SYS_kill, SYS_tkill, SYS_rt_sigqueueinfo, SYS_rt_tgsigqueueinfo,
             SYS_pidfd_open, SYS_pidfd_getfd, SYS_pidfd_send_signal, SYS_io_uring_setup, SYS_io_uring_enter, SYS_io_uring_register, SYS_bpf, SYS_userfaultfd, SYS_perf_event_open,
             SYS_keyctl, SYS_add_key, SYS_request_key, SYS_mount, SYS_umount2, SYS_unshare, SYS_setns, SYS_chroot, SYS_pivot_root, SYS_name_to_handle_at, SYS_open_by_handle_at,
             SYS_shmget, SYS_shmat, SYS_shmctl, SYS_msgget, SYS_semget, SYS_mq_open, SYS_setpriority, SYS_personality,
             SYS_fchmod, SYS_fchmodat, SYS_fchown, SYS_fchownat, SYS_utimensat, SYS_setxattr, SYS_lsetxattr, SYS_fsetxattr, SYS_removexattr, SYS_lremovexattr, SYS_fremovexattr})
        unless(__u32(call), no);
#ifdef SYS_fchmodat2
    unless(SYS_fchmodat2, no);
#endif
    unless(SYS_clone3, SECCOMP_RET_ERRNO | ENOSYS); // its flags cannot be seen from here; the C library then uses clone
    // A signal and limits only to itself, a new thread but no new process, and nothing typed into a terminal.
    const auto only = [&](long call, size_t at, __u32 mask, __u32 value, bool equal) {
        f.push_back(BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __u32(call), 0, 5));
        load(at);
        f.push_back(BPF_STMT(BPF_ALU | BPF_AND | BPF_K, mask));
        f.push_back(BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, value, __u8(!equal), __u8(equal)));
        give(SECCOMP_RET_ALLOW);
        give(no);
    };
    only(SYS_tgkill, offsetof(seccomp_data, args[0]), ~0u, __u32(getpid()), true);
    only(SYS_prlimit64, offsetof(seccomp_data, args[0]), ~0u, 0, true);
    only(SYS_clone, offsetof(seccomp_data, args[0]), CLONE_THREAD | CLONE_NEWUSER, CLONE_THREAD, true);
    only(SYS_ioctl, offsetof(seccomp_data, args[1]), ~0u, TIOCSTI, false);
    give(SECCOMP_RET_ALLOW);
    const sock_fprog program{static_cast<unsigned short>(f.size()), f.data()};
    if (syscall(SYS_seccomp, SECCOMP_SET_MODE_FILTER, SECCOMP_FILTER_FLAG_TSYNC, &program)) qWarning("The process that reads pictures has no seccomp filter: %s", strerror(errno));
}
#elif defined(Q_OS_WIN)
// Low integrity: it cannot write to the files, the registry or the windows of the user. Reading and the network are still possible.
void lockDown()
{
    HANDLE token = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_DEFAULT | TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &token)) return;
    DWORD size = 0;
    GetTokenInformation(token, TokenPrivileges, nullptr, 0, &size);
    std::vector<char> room(size);
    if (auto *p = reinterpret_cast<TOKEN_PRIVILEGES *>(room.data()); size && GetTokenInformation(token, TokenPrivileges, p, size, &size)) {
        for (DWORD i = 0; i < p->PrivilegeCount; ++i) p->Privileges[i].Attributes = SE_PRIVILEGE_REMOVED;
        AdjustTokenPrivileges(token, FALSE, p, 0, nullptr, nullptr);
    }
    PSID low = nullptr;
    if (ConvertStringSidToSidW(L"S-1-16-4096", &low)) {
        TOKEN_MANDATORY_LABEL label{{low, SE_GROUP_INTEGRITY}};
        if (!SetTokenInformation(token, TokenIntegrityLevel, &label, sizeof label + GetLengthSid(low))) qWarning("The process that reads pictures kept its rights");
        LocalFree(low);
    }
    CloseHandle(token);
    PROCESS_MITIGATION_IMAGE_LOAD_POLICY load{};
    load.NoRemoteImages = 0; // the program itself can lie on a network share
    load.NoLowMandatoryLabelImages = 1;
    SetProcessMitigationPolicy(ProcessImageLoadPolicy, &load, sizeof load);
    PROCESS_MITIGATION_EXTENSION_POINT_DISABLE_POLICY hooks{};
    hooks.DisableExtensionPoints = 1;
    SetProcessMitigationPolicy(ProcessExtensionPointDisablePolicy, &hooks, sizeof hooks);
}
#else
void lockDown() {} // the Mac version has its own
#endif

// For the tests: files that crash, hang, or look for what should be out of reach. Only when the environment asks for it.
QString misbehave(const QByteArray &begin)
{
    if (begin.startsWith("BAMBOO CRASH")) { volatile int *nowhere = nullptr; *nowhere = 1; }
    if (begin.startsWith("BAMBOO HANG")) for (;;) QThread::sleep(1);
    if (!begin.startsWith("BAMBOO LOOK ")) return {};
    const QString path = QString::fromUtf8(begin.mid(12)).trimmed();
    QStringList can;
    if (QFile f(path); f.open(QIODevice::ReadOnly)) can << QStringLiteral("read");
    if (QFile f(path + QStringLiteral(".new")); f.open(QIODevice::WriteOnly)) can << QStringLiteral("write");
#ifdef Q_OS_WIN
    STARTUPINFOW s{}; s.cb = sizeof s;
    PROCESS_INFORMATION made{};
    wchar_t line[] = L"cmd.exe /c exit";
    if (CreateProcessW(nullptr, line, nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &s, &made)) can << QStringLiteral("start");
#else
    if (const int s = ::socket(AF_INET, SOCK_STREAM, 0); s >= 0) can << QStringLiteral("connect");
    pid_t made = 0;
    char name[] = "/usr/bin/true";
    char *args[] = {name, nullptr};
    if (!posix_spawn(&made, name, nullptr, nullptr, args, environ)) can << QStringLiteral("start");
#endif
    return QStringLiteral("can: ") + can.join(u' ');
}

void work(Wire w)
{
    static const bool test = qEnvironmentVariableIsSet("BAMBOO_TEST_DECODER");
    for (;;) {
        quint32 size = 0;
        Handle handed = none;
#ifdef Q_OS_WIN
        quint64 name64 = 0;
        if (!get(w, &name64, sizeof name64) || !get(w, &size, sizeof size)) break;
        handed = HANDLE(quintptr(name64));
#else
        if (!getWith(w, &size, sizeof size, handed)) break;
#endif
        QByteArray body(std::min(size, mostText), Qt::Uninitialized);
        if (!get(w, body.data(), body.size())) break;
        QDataStream in(body);
        quint8 kind = 0;
        qint32 pixels = 0;
        QString name;
        Picture p;
        in >> kind >> pixels >> name >> p.modified;
        QFile file;
#ifdef Q_OS_WIN
        const int number = _open_osfhandle(intptr_t(handed), _O_RDONLY | _O_BINARY);
        if (number >= 0) _lseeki64(number, 0, SEEK_SET);
#else
        const int number = handed;
        if (number >= 0) lseek(number, 0, SEEK_SET); // a second try starts where the first one ended
#endif
        const bool open = number >= 0 && file.open(number, QIODevice::ReadOnly, QFileDevice::AutoCloseHandle);
        const QString odd = test && open ? misbehave(file.peek(300)) : QString();
        if (kind == 'i') {
            p.path = name;
            if (open) Metadata::readFrom(file, p);
            const QByteArray answer = packed(qint32(p.width), qint32(p.height), odd.isEmpty() ? p.camera : odd, p.taken, p.takenFromFile, p.shut);
            if (!put(w, answer.constData(), answer.size())) break;
        } else {
            QString problem;
            const QImage image = open ? Thumbnails::decodeFrom(file, name, pixels, &problem) : QImage();
            const QByteArray head = packed(qint32(image.width()), qint32(image.height()), image.hasAlphaChannel(), problem.left(500));
            if (!put(w, head.constData(), head.size()) || (!image.isNull() && !put(w, image.constBits(), image.sizeInBytes()))) break;
        }
    }
    shut(w.in);
#ifdef Q_OS_WIN
    shut(w.out);
#endif
}
}

int Decoder::serve(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    QImageReader::setAllocationLimit(1024);
    Metadata::init();
    QImageReader::supportedImageFormats();
#ifdef Q_OS_WIN
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX); // no window about a crash
    Wire door;
    door.in = HANDLE(quintptr(QByteArray(argc > 2 ? argv[2] : "0").toULongLong()));
    lockDown();
    for (quint64 names[2]; get(door, names, sizeof names);) std::thread(work, Wire{HANDLE(quintptr(names[0])), HANDLE(quintptr(names[1]))}).detach();
    TerminateProcess(GetCurrentProcess(), 0); // without waiting for a picture that is just being read
#else
    signal(SIGPIPE, SIG_IGN);
#ifdef Q_OS_LINUX
    syscall(SYS_close_range, control + 1, ~0u, 0); // whatever else was open in the program
    lockDown();
#endif
    const Wire door{control, control};
    for (;;) {
        char mark;
        Handle wire = none;
        if (!getWith(door, &mark, 1, wire)) break;
        if (wire != none) std::thread(work, Wire{wire, wire}).detach();
    }
    _exit(0);
#endif
    return 0;
}
