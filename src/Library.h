#pragma once
#include "Cards.h"
#include "Filter.h"
#include "Grouping.h"
#include "Picture.h"
#include "Store.h"
#include "TileLayout.h"
#include <QSet>
#include <QCollator>
#include <QFileSystemWatcher>
#ifdef Q_OS_WIN
#include "TreeWatch.h"
#include <map>
#endif
#include <QFuture>
#include <QObject>
#include <QtQml/qqmlregistration.h>
#include <QRectF>
#include <QSettings>
#include <QElapsedTimer>
#include <QTimer>
#include <QUrl>
#include <QVariant>
#include <atomic>
#include <functional>
#include <memory>
#include <optional>

// Everything the window shows: which pictures, in what order, where each tile is, and what is selected.
class Library : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    QML_UNCREATABLE("made in main.cpp")
    Q_PROPERTY(QString scope READ scope WRITE setScope NOTIFY scopeChanged)
    Q_PROPERTY(QString search READ search WRITE setSearch NOTIFY scopeChanged)
    Q_PROPERTY(QVariantMap filter READ filter WRITE setFilter NOTIFY filterChanged) // fields as in Filter.h
    Q_PROPERTY(int filters READ filters NOTIFY filterChanged) // how many narrow something
    Q_PROPERTY(QStringList wrongFilters READ wrongFilters NOTIFY filterChanged)
    Q_PROPERTY(QString mode READ mode WRITE setMode NOTIFY viewChanged)
    Q_PROPERTY(QString group READ group WRITE setGroup NOTIFY viewChanged)
    Q_PROPERTY(QString sort READ sort WRITE setSort NOTIFY viewChanged) // taken, created, modified, added, name, size, kind or dimensions
    Q_PROPERTY(bool ascending READ ascending WRITE setAscending NOTIFY viewChanged)
    Q_PROPERTY(double gap READ gap WRITE setGap NOTIFY viewChanged)
    Q_PROPERTY(double rowSize READ rowSize WRITE setRowSize NOTIFY viewChanged) // of the list
    Q_PROPERTY(double tileSize READ tileSize WRITE setTileSize NOTIFY viewChanged)
    Q_PROPERTY(double paneWidth READ paneWidth WRITE setPaneWidth NOTIFY viewChanged)
    Q_PROPERTY(double margin READ margin NOTIFY viewChanged)
    Q_PROPERTY(double radius READ radius NOTIFY viewChanged)
    Q_PROPERTY(QString wheel READ wheel WRITE setWheel NOTIFY wheelChanged) // step or zoom, in the viewer
    Q_PROPERTY(bool subfolders READ subfolders WRITE setSubfolders NOTIFY subfoldersChanged) // a folder shows also what is in its subfolders
    Q_PROPERTY(QString pictureSize READ pictureSize WRITE setPictureSize NOTIFY pictureSizeChanged) // of an open one: fit, fill or actual
    Q_PROPERTY(bool autoLook READ autoLook WRITE setAutoLook NOTIFY autoLookChanged)         // for new pictures
    Q_PROPERTY(double panelWidth READ panelWidth WRITE setPanelWidth NOTIFY panelWidthChanged) // of the left panel
    Q_PROPERTY(QStringList hiddenSections READ hiddenSections NOTIFY hiddenSectionsChanged) // of the left panel: albums, folders, and single ones as album:3 or folder:/path
    Q_PROPERTY(QVariantList hiddenRows READ hiddenRows NOTIFY treesChanged)
    Q_PROPERTY(bool slides READ slides WRITE setSlides NOTIFY slidesChanged)                // all animations; the name is from the time when only the next picture moved
    Q_PROPERTY(bool viewerFilm READ viewerFilm WRITE setViewerFilm NOTIFY viewerFilmChanged) // small pictures under the open one
    Q_PROPERTY(QString theme READ theme WRITE setTheme NOTIFY themeChanged)

    // Albums and folders as tiles above the pictures: key, kind (album, smart, folder), name, count, inside, cover, aspect, starred, away
    Q_PROPERTY(QVariantList cards READ cards NOTIFY cardsChanged)
    Q_PROPERTY(int cardColumns READ cardColumns NOTIFY layoutChanged)
    Q_PROPERTY(int scopeAlbum READ scopeAlbum NOTIFY scopeChanged)      // 0 = no album is shown
    Q_PROPERTY(bool scopeSmart READ scopeSmart NOTIFY scopeChanged)
    Q_PROPERTY(bool ownOrder READ ownOrder WRITE setOwnOrder NOTIFY layoutChanged) // of the shown album
    Q_PROPERTY(bool grouped READ grouped NOTIFY layoutChanged)          // an own order has no groups
    Q_PROPERTY(bool canSaveRule READ canSaveRule NOTIFY scopeChanged)
    Q_PROPERTY(QString language READ language WRITE setLanguage NOTIFY languageChanged) // system or a code
    Q_PROPERTY(QStringList languages READ languages CONSTANT)
    Q_PROPERTY(QString start READ start WRITE setStart NOTIFY startChanged) // shown after the start: all, last, albums, starred, album:3 or folder:/path

    Q_PROPERTY(int count READ count NOTIFY layoutChanged)
    Q_PROPERTY(double length READ length NOTIFY layoutChanged)
    Q_PROPERTY(int headingCount READ headingCount NOTIFY layoutChanged)
    Q_PROPERTY(int revision READ revision NOTIFY layoutChanged)

    Q_PROPERTY(int total READ total NOTIFY treesChanged)
    Q_PROPERTY(int starredCount READ starredCount NOTIFY treesChanged)
    Q_PROPERTY(QVariantList albumRows READ albumRows NOTIFY albumsChanged)
    Q_PROPERTY(QVariantList albumTree READ albumTree NOTIFY albumsChanged) // all albums, also folded ones
    Q_PROPERTY(QVariantList folderRows READ folderRows NOTIFY foldersChanged)
    Q_PROPERTY(QStringList roots READ roots NOTIFY treesChanged)
    Q_PROPERTY(bool hasFolders READ hasFolders NOTIFY treesChanged)

    // Files with the same content, shown as the place "duplicates", or "duplicates:/path" for those that a folder has a part in
    Q_PROPERTY(bool copiesShown READ copiesShown NOTIFY scopeChanged)
    Q_PROPERTY(bool folderCopiesDeep READ folderCopiesDeep NOTIFY layoutChanged) // counted in its subfolders too; false when it has none
    Q_PROPERTY(QString copiesFolder READ copiesFolder NOTIFY scopeChanged)
    Q_PROPERTY(int folderCopies READ folderCopies NOTIFY layoutChanged) // to tell about above the pictures of the shown folder
    Q_PROPERTY(int spare READ spare NOTIFY treesChanged)             // copies that are proposed to go, in the whole library
    Q_PROPERTY(int shownSpare READ shownSpare NOTIFY layoutChanged)  // of what is shown, and their size
    Q_PROPERTY(QString spareSize READ spareSize NOTIFY layoutChanged)
    Q_PROPERTY(bool copySearch READ copySearch NOTIFY copySearchChanged)
    Q_PROPERTY(int copiesRead READ copiesRead NOTIFY copySearchChanged)
    Q_PROPERTY(int copiesToRead READ copiesToRead NOTIFY copySearchChanged)
    Q_PROPERTY(bool comparing READ comparing NOTIFY copySearchChanged) // before they go to the Trash

    Q_PROPERTY(int selected READ selected NOTIFY selectionChanged)
    Q_PROPERTY(int marks READ marks NOTIFY selectionChanged)
    Q_PROPERTY(bool scanning READ scanning NOTIFY scanChanged)
    Q_PROPERTY(int scanned READ scanned NOTIFY scanChanged)
    Q_PROPERTY(QString problem READ problem CONSTANT)
    // A folder opened from the system: its pictures can be seen, but they are not in the library.
    Q_PROPERTY(QString guest READ guest NOTIFY treesChanged)
    Q_PROPERTY(int guestCount READ guestCount NOTIFY treesChanged)
    Q_PROPERTY(bool canUndo READ canUndo NOTIFY undoChanged)

public:
    explicit Library(const QString &dataFolder, QObject *parent = nullptr);
    ~Library() override;

    QString scope() const { return m_scope; }
    void setScope(const QString &s);
    QString search() const { return m_search; }
    void setSearch(const QString &s);
    QVariantMap filter() const { return m_fields; }
    void setFilter(const QVariantMap &f);
    int filters() const { return m_filter.active(); }
    QStringList wrongFilters() const { return m_filter.wrong(); }
    Q_INVOKABLE QStringList present(const QString &what) const; // each kind or camera of the library once
    QString mode() const { return copiesShown() ? QStringLiteral("list") : m_mode; } // copies always have a row each, with all that tells them apart
    void setMode(const QString &m);
    QString group() const { return m_group; }
    void setGroup(const QString &g);
    QString sort() const { return m_sort; }
    void setSort(const QString &s); // also turns it the way that is usual for it
    bool ascending() const { return m_ascending; }
    void setAscending(bool on);
    double gap() const { return m_in.gap; }
    void setGap(double g);
    double rowSize() const { return m_in.row; }
    void setRowSize(double s);
    double tileSize() const { return m_in.size; }
    void setTileSize(double s);
    double paneWidth() const { return m_in.width; }
    void setPaneWidth(double w);
    double margin() const { return TileLayout::margin(m_in.mode, m_in.gap); }
    double radius() const { return TileLayout::radius(m_in.gap); }
    QString wheel() const { return m_wheel; }
    void setWheel(const QString &w);
    bool subfolders() const { return m_subfolders; }
    void setSubfolders(bool on);
    QString pictureSize() const { return m_pictureSize; }
    void setPictureSize(const QString &s);
    bool autoLook() const { return m_autoLook; }
    void setAutoLook(bool on);
    QStringList hiddenSections() const { return m_hiddenSections; }
    QVariantList hiddenRows() const;
    Q_INVOKABLE void hideSection(const QString &name, bool hide);
    double panelWidth() const { return m_panelWidth; }
    void setPanelWidth(double w);
    bool slides() const { return m_slides; }
    void setSlides(bool on);
    static inline int lookEvery = 5 * 60 * 1000; // ms; network folders do not report what other computers change
    bool viewerFilm() const { return m_viewerFilm; }
    void setViewerFilm(bool on);
    QString theme() const { return m_theme; }
    void setTheme(const QString &t);

    int count() const { return int(m_shown.size()); }
    double length() const { return film() ? m_layout.length() : std::max(m_layout.length(), m_cards.bottom > 0 ? m_cards.bottom + CardLayout::pad : 0); }
    int headingCount() const { return int(m_layout.headings().size()); }
    int revision() const { return m_revision; }
    int total() const { return m_total; }
    int starredCount() const { return m_starred; }
    QVariantList albumRows() const { return m_albumRows; }
    QVariantList albumTree() const { return m_albumTree; }
    QVariantList folderRows() const { return m_folderRows; }
    QStringList roots() const { return m_roots; }
    bool hasFolders() const { return !m_roots.isEmpty(); }
    int selected() const { return int(m_selection.size()); }
    int marks() const { return m_marks; }
    bool scanning() const { return m_scanning; }
    int scanned() const { return m_scanned; }
    QString problem() const { return m_problem; }
    QString guest() const { return m_guest; }
    int guestCount() const { return m_guestCount; }
    int listed() const { return m_listed; } // folders that the last scan read, for the tests
    bool canUndo() const { return !m_undo.empty(); }

    bool copiesShown() const { return m_scope.startsWith(u"duplicates"); }
    QString copiesFolder() const { return copiesShown() ? m_scope.mid(11) : QString(); }
    int folderCopies() const { return m_folderCopies; }
    bool folderCopiesDeep() const { return m_folderCopiesDeep; }
    Q_INVOKABLE void findCopies(const QString &folder = {});
    Q_INVOKABLE void hideCopies(); // does not tell about them in the shown folder any more
    int spare() const { return m_spare; }
    int shownSpare() const { return int(spares().size()); }
    QString spareSize() const;
    bool copySearch() const { return bool(m_copyStop); }
    int copiesRead() const { return m_copiesRead; }
    int copiesToRead() const { return m_copiesToRead; }
    bool comparing() const { return m_comparing; }
    Q_INVOKABLE void keepCopy(int index);      // this one of the same files stays
    Q_INVOKABLE void tickCopy(int index);      // whether this one stays too; the last one cannot be taken away
    Q_INVOKABLE void keepAllCopies(int index); // none of them is proposed any more
    Q_INVOKABLE void trashCopies();            // all that are proposed and shown

    QVariantList cards() const { return m_cardRows; }
    int cardColumns() const { return m_cards.columns; }
    int scopeAlbum() const { return m_scope.startsWith(u"album:") ? m_scope.mid(6).toInt() : 0; }
    bool scopeSmart() const { const Album *a = album(scopeAlbum()); return a && a->rule; }
    bool ownOrder() const { const Album *a = album(scopeAlbum()); return a && a->ownOrder; }
    void setOwnOrder(bool on);
    bool grouped() const { return m_in.grouped; }
    bool canSaveRule() const { return m_filter.wrong().isEmpty() && m_scope != u"opened" && !copiesShown() && (m_filter.active() || !m_search.trimmed().isEmpty()); }
    QString language() const { return m_language; }
    void setLanguage(const QString &l);
    QStringList languages() const;
    Q_INVOKABLE QString languageName(const QString &code) const;
    QString start() const { return m_start; }
    void setStart(const QString &s);
    void goToStart(); // once, before a picture from the system is opened

    Q_INVOKABLE QRectF cardRect(int i, int = 0) const { return i >= 0 && i < int(m_cards.rects.size()) ? m_cards.rects[i] : QRectF(); }
    Q_INVOKABLE int cardAt(double x, double y) const { return m_cards.at({x, y}); }
    Q_INVOKABLE QString cover(int id, double pixels) const;
    Q_INVOKABLE QVariantMap place(const QString &key) const; // of an album or a folder, for its menu
    Q_INVOKABLE void starPlace(const QString &key);
    Q_INVOKABLE void setCover(int album, int index);         // -1 = the program picks one
    Q_INVOKABLE void unfold(int album);                      // so that its row is seen
    Q_INVOKABLE QVariantMap currentRule() const;             // what is searched for now
    Q_INVOKABLE int createSmartAlbum(const QString &name, const QVariantMap &rule);
    Q_INVOKABLE void setRule(int album, QVariantMap rule);
    Q_INVOKABLE void addIds(int album, const QVariantList &ids);
    Q_INVOKABLE QVariantList dragIds(int index = -1) const;  // of what is dragged; only what is in the library
    Q_INVOKABLE int nearest(double x, double y) const;       // the picture under a point or beside it in the row, -1 = none
    Q_INVOKABLE void moveTo(const QVariantList &ids, int index, bool after); // in the shown album; turns its own order on

    // QML passes the revision so that its bindings follow changes. A bare read of it in a binding is
    // removed by the QML compiler as unused.
    Q_INVOKABLE QRectF rect(int i, int revision = 0) const;
    Q_INVOKABLE int firstVisible(double from, double to, int revision = 0) const { return m_layout.visible(from, to).first; }
    Q_INVOKABLE int lastVisible(double from, double to, int revision = 0) const { return m_layout.visible(from, to).second; }
    Q_INVOKABLE int mostVisible(double window, int revision = 0) const { return m_layout.mostVisible(window); }
    Q_INVOKABLE int headingAt(double pos, int revision = 0) const { return m_layout.headingAt(pos); }
    Q_INVOKABLE QVariantMap heading(int i, int revision = 0) const;
    Q_INVOKABLE int neighbour(int i, int dx, int dy) const { return m_layout.neighbour(i, dx, dy); }
    Q_INVOKABLE QVariantMap info(int i, int revision = 0) const;
    Q_INVOKABLE int indexOf(int id, int revision = 0) const;
    Q_INVOKABLE QString thumb(int i, double pixels, int revision = 0) const;
    Q_INVOKABLE QString full(int i, int pixels, int revision = 0) const;

    Q_INVOKABLE void openFile(const QString &path); // answers with fileOpened
    Q_INVOKABLE void keepGuest();                   // adds the folder opened from the system to the library
    Q_INVOKABLE void trash(int index = -1);         // answers with trashed and cannotTrash
    Q_INVOKABLE void deleteForever();               // those that cannotTrash told of
    Q_INVOKABLE void undo();                        // brings the last ones back from the Trash

    Q_INVOKABLE void addFolder(const QUrl &url);
    Q_INVOKABLE void removeFolder(const QString &path);
    Q_INVOKABLE void rescan();
    Q_INVOKABLE void scanFolder(const QString &path); // only this one and what is inside; answers with folderScanned
    Q_INVOKABLE void flip(const QString &key); // open or close a row of a tree

    Q_INVOKABLE int createAlbum(const QString &name, int parent);
    Q_INVOKABLE void renameAlbum(int id, const QString &name);
    // The folder itself on the disk. Never over something that is there; stars, albums and small pictures stay.
    Q_INVOKABLE void renameFolder(const QString &path, const QString &name);
    // A folder of the library that is somewhere else now, as on a disk with another letter. Nothing on the disk is touched.
    Q_INVOKABLE void relocateFolder(const QString &path, const QUrl &url);
    Q_INVOKABLE void unfoldFolder(const QString &path);
    struct Moved { QString from, to; qint64 modified; };
    std::function<void(const std::vector<Moved> &)> onMoved; // for the small pictures, called outside of the main thread
    Q_INVOKABLE void deleteAlbum(int id);
    Q_INVOKABLE int albumsInside(int id) const;
    Q_INVOKABLE void addToAlbum(int album, int index = -1);      // -1 = the selected pictures
    Q_INVOKABLE void removeFromAlbum(int album, int index = -1);
    Q_INVOKABLE void star(int index = -1);

    Q_INVOKABLE bool isSelected(int i, int revision = 0) const;
    Q_INVOKABLE void toggle(int i, bool range);
    Q_INVOKABLE void selectAll();
    Q_INVOKABLE void clearSelection();

    Q_INVOKABLE void showInFolder(int i) const;
    Q_INVOKABLE void copyPath(int i) const;
    Q_INVOKABLE void copy(int index = -1) const;    // the files, and of a single one also the picture
    Q_INVOKABLE QVariantMap dragData(int index = -1) const;
    Q_INVOKABLE QString dragPicture(int index) const; // what hangs on the mouse then
    Q_INVOKABLE void showFolder(const QString &path) const;

signals:
    void scopeChanged();
    void filterChanged();
    void viewChanged();
    void themeChanged();
    void wheelChanged();
    void viewerFilmChanged();
    void pictureSizeChanged();
    void autoLookChanged();
    void slidesChanged();
    void panelWidthChanged();
    void hiddenSectionsChanged();
    void subfoldersChanged();
    void layoutChanged();
    void cardsChanged();
    void startChanged();
    void languageChanged();
    void treesChanged();
    void albumsChanged();  // only when a row really changed, so typing a name is not interrupted
    void foldersChanged();
    void selectionChanged();
    void scanChanged();
    void folderScanned(const QString &name, int fresh, bool readable);
    void undoChanged();
    void copySearchChanged();
    void fileOpened(int index);
    void trashed(int count, bool canUndo);
    void folderRenamed(const QString &name);
    void folderRelocated(const QString &path);
    void cannotTrash(int count, const QString &name);
    void deleted(int count);
    void restored(int index, int count); // index of the first one, -1 = not shown here
    void failed(const QString &text);

private:
    struct Scan;
    struct Gone { int id; QString path, bin; int heir = 0; QString keep; Given given = {}; }; // heir and keep: of the same file that stays
    void remove(std::vector<Gone> files, bool forGood);
    void setMissing(const std::vector<int> &ids, bool missing);
    struct Copy { // the best one first; at least one stays
        QByteArray sum;
        std::vector<int> ids;
        QSet<int> stay;
        bool all() const { return stay.size() == qsizetype(ids.size()); }
    };
    void setStay(const Copy &c, const QSet<int> &stay);
    void makeCopies();
    int copiesIn(const QString &folder) const;
    bool inside(const Picture &p, const QString &folder) const { return m_subfolders ? p.path.startsWith(folder.endsWith(u'/') ? folder : folder + u'/') : p.folder() == folder; } // by "Include Subfolders"
    void lookForCopies();
    void stopCopies();
    void removeCopies(const QSet<int> &ids);
    std::vector<int> spares() const;            // ids, of what is shown
    void give(std::vector<Gone> &gone, bool back);
    void takeGuests(std::vector<Picture> batch);
    void readGuests();
    QStringList paths(int index) const; // in the order they are shown
    bool visible(const Picture &p) const;
    void saveSettings();
    void refresh();     // which pictures are shown
    void relayout();    // where they are
    void order();       // sorts them
    qint64 moment(const Picture &p) const; // the date that goes with the sorting, for groups and the list
    void rebuildTrees();
    void exportAlbums();
    bool film() const { return m_in.mode == TileLayout::Film && m_scope != u"albums" && !copiesShown(); } // the overview of albums has nothing to show in it
    using Belongs = std::function<bool(const Picture &)>;
    bool matches(const Picture &p, const QStringList &words) const;
    Belongs belongs(const QString &scope, int depth = 0) const; // empty = every picture is in that place
    const Album *album(int id) const;
    void albumsEdited();
    void readAlbums();
    bool saved(bool ok);
    void makeCards();
    void lookForFolders();
    void place();                                           // positions of pictures from m_shown
    const std::vector<int> &ownOrderOf(int album);
    void saveOrder(int album, std::vector<int> ids);
    std::vector<int> wholeOrder();
    void reload(const std::function<QString(QString)> &moved);
    void load();                  // everything from the index, not the guests
    void beginMove(const QString &from, const QString &to, bool elsewhere);
    void startRename();
    void finishRename(const QString &from, const QString &to, const QString &problem);
    void followRename(const QString &from, const QString &to);
    bool m_elsewhere = false; // the folder of m_rename was moved by somebody else, only the library follows
    std::pair<QString, QString> m_rename; // from and to; the first is empty when nothing is renamed
    QFuture<void> m_renamer;
    QString m_told;               // the last error of a scan
    bool m_triedAgain = false;    // pictures that could not be read, once in a run
    QSet<QString> m_busy;         // files on their way to the Trash
    std::vector<std::pair<std::vector<Gone>, bool>> m_queue; // that wait for it
    void setInAlbum(int album, const std::vector<int> &ids);
    void take(std::vector<Picture> batch);
    void finish(const std::shared_ptr<Scan> &scan);
    std::vector<int> albumAndInside(int id) const;
    std::vector<int> chosen(int index) const;
    const Picture *at(int i) const;

    QString m_data, m_problem;
    std::unique_ptr<QSettings> m_settings;
    Store m_store;
    std::vector<Picture> m_all;
    QHash<QString, int> m_byPath;
    QHash<int, int> m_byId;
    QStringList m_roots;
    std::vector<Album> m_albums;
    QHash<int, QSet<int>> m_inAlbum;
    QHash<int, std::vector<int>> m_ownOrder; // of albums, read when it is needed
    QSet<QString> m_starredFolders, m_away;  // away: on a disk that is not connected
    QHash<QString, int> m_covers;            // a picture for each album and each folder with a star, by key
    QHash<QString, int> m_folderCounts;      // of those with a star
    QVariantList m_cardRows;
    CardLayout m_cards;
    QString m_start, m_last, m_language;
    QFuture<void> m_ask, m_startAsk;

    QString m_scope = QStringLiteral("all"), m_search, m_mode, m_group, m_sort, m_theme, m_wheel, m_pictureSize;
    double m_panelWidth = 232;
    QStringList m_hiddenSections;
    QSet<QString> m_twins; // names that more than one of the shown folders has
    bool m_viewerFilm = false, m_subfolders = true, m_autoLook = true, m_slides = true, m_ascending = false;
    QVariantMap m_fields;
    Filter m_filter;
    TileLayout::Input m_in;
    TileLayout m_layout;
    std::vector<int> m_shown; // positions in m_all
    QCollator m_collator;
    std::vector<std::optional<QCollatorSortKey>> m_names; // same order as m_all, made when needed
    QHash<int, int> m_place;  // id to position in m_shown
    int m_revision = 0, m_total = 0, m_starred = 0, m_marks = 0, m_anchor = 0;
    QVariantList m_albumRows, m_albumTree, m_folderRows;
    QSet<QString> m_flipped;
    QSet<int> m_selection;

#ifdef Q_OS_WIN
    std::map<QString, std::unique_ptr<TreeWatch>> m_trees; // by the folder of the library
#else
    QFileSystemWatcher m_watcher;
#endif
    void watch(const QStringList &folders, bool whole);
    void unwatch(const QString &folder = {}); // with all that is inside; all when none is given
    QTimer m_soon, m_rescan, m_save, m_regular;
    QElapsedTimer m_scanTime;
    void lookLater();
    void startScan(const QStringList &folders, bool whole, bool quiet = false, bool changes = false);
    void lookAtChanges();
    int followMoves(const std::function<bool(const QString &)> &gone);
    int m_listed = 0;
    QSet<QString> m_changed; // folders that the system told of
    struct Came { int scan; qint64 when; };
    QHash<int, Came> m_young; // pictures that came since the start
    int m_serial = 0;         // of the scan
    QStringList m_toScan; // folders that wait for the scan that runs
    int m_fresh = 0;      // pictures that this scan brought
    QFuture<void> m_work;
    std::shared_ptr<Scan> m_scan;
    bool m_scanning = false, m_again = false;
    int m_scanned = 0;

    QSet<QString> m_touched; // deleted or brought back while a scan runs, which does not know it
    std::vector<std::vector<Gone>> m_undo;
    std::vector<Gone> m_refused;
    bool m_moving = false;
    QFuture<void> m_mover;

    QHash<int, Sum> m_sums;             // by picture
    QHash<QByteArray, QList<int>> m_choices; // as in Store::choices
    QSet<QByteArray> m_settled;        // sums of those that all stayed when the duplicates were opened; a row does not jump away under the mouse
    std::vector<Copy> m_copies;
    QHash<int, int> m_copyOf;           // id to position in m_copies
    QStringList m_quiet; // folders with all that is in them; with "=" in front only the folder itself
    bool m_folderCopiesDeep = false;
    int m_folderCopies = 0, m_spare = 0, m_copiesRead = 0, m_copiesToRead = 0;
    bool m_comparing = false;
    std::shared_ptr<std::atomic<bool>> m_copyStop; // of the search that runs
    QFuture<void> m_copyWork;

    QString m_guest;
    int m_guestCount = 0, m_lastGuest = 0; // guests have negative ids and are in no index
    QHash<QString, int> m_guests;          // by path, positions in m_all
    std::shared_ptr<std::atomic<bool>> m_guestStop;
    QFuture<void> m_guestWork;
};
