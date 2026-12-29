import QtQuick
import QtTest
import QtQuick.Controls.Basic

// Drives the real window: bamboo-pictures --data <empty folder> --script tests/window.qml <folder with pictures>
// Pictures of each step go to the data folder given in BAMBOO_SHOTS (current folder by default).
TestCase {
    id: t
    required property var app
    property int failed: 0
    name: "window"
    when: false
    function check(ok, what) { console.info((ok ? "ok    " : "FAIL  ") + what); if (!ok) ++failed }
    function shot(name) { shots.save("shot-" + name + ".png") }
    function near(a, b) { return Math.abs(a - b) < 1.5 }
    function tileAt(i) { const r = app.library.rect(i); return Qt.point(app.gallery.x + r.x + r.width / 2, app.gallery.y + r.y + r.height / 2) }
    function click(i, mod) { const p = tileAt(i); mouseClick(app.contentItem, p.x, p.y, Qt.LeftButton, mod ?? Qt.NoModifier); wait(60) }
    function tileOf(item, i) { for (const c of item.children ?? []) { if (c.objectName === "tile" && c.index === i) return c; const t = tileOf(c, i); if (t) return t } return null }
    function unreadable(item) { // what the visible "Cannot be read" texts stand on
        let out = []
        for (const c of item.children ?? []) {
            if (c.objectName === "unreadable" && c.visible) { const t = c.parent; out.push([t.index, t.pic.name, t.pic.readable, String(t.children[2].source), t.children[2].failed, t.children[2].ready]) }
            out = out.concat(unreadable(c))
        }
        return out
    }
    function named(item, n) { if (item.objectName === n) return item; for (const c of item.children ?? []) { const f = named(c, n); if (f) return f } return null }
    function key(k, mod) { keyClick(k, mod ?? Qt.NoModifier); wait(40) }

    Timer { interval: 300; running: true; onTriggered: { try { t.run() } catch (e) { t.check(false, "exception " + e + " " + e.stack) } console.info(t.failed ? "FAILED " + t.failed : "ALL PASSED"); Qt.exit(t.failed ? 1 : 0) } }

    function run() {
        const lib = app.library, view = app.viewer
        for (let i = 0; i < 100 && (lib.scanning || !lib.count); ++i) wait(100)
        app.requestActivate(); wait(900)
        check(lib.count > 20, "pictures were read: " + lib.count)
        shot("tiles")
        const p = tileAt(1); mouseMove(app.contentItem, p.x, p.y); wait(100); shot("hover")

        mouseClick(app.contentItem, p.x, p.y); wait(30)
        check(view.active && view.grow > 0 && view.grow < 1, "opening is animated: " + view.grow.toFixed(2)); shot("opening")
        wait(400); check(view.grow === 1, "open"); wait(600); shot("open")
        mouseClick(app.contentItem, app.width / 2, app.height / 2); wait(300); check(view.bare, "a click hides the controls"); shot("bare")
        mouseClick(app.contentItem, app.width / 2, app.height / 2); wait(250); check(!view.bare, "the next click shows them")
        const ratio = app.Screen.devicePixelRatio, px = view.pic.width; key(Qt.Key_1); wait(200)
        check(lib.pictureSize === "actual" && near(view.fit.width * view.zoom * ratio, px), "1 shows the actual size: " + (view.fit.width * view.zoom * ratio) + " of " + px); shot("actual")
        key(Qt.Key_Right); key(Qt.Key_Left); check(near(view.fit.width * view.zoom * ratio, px), "also after going on and back")
        key(Qt.Key_1); wait(100); const most = () => Math.min(px, view.room * ratio, view.tall * ratio * view.aspect), wide = () => view.fit.width * view.zoom * ratio
        check(lib.pictureSize === "fit" && near(wide(), most()), "1 again fits it without enlarging: " + wide() + " of " + px); shot("fit")
        const w0 = app.width, h0 = app.height; app.width = 2200; app.height = 1500; wait(300); check(near(wide(), most()) && wide() <= px + 1, "also in another window: " + wide() + " in " + view.room + " x " + view.tall); app.width = w0; app.height = h0; wait(300)
        lib.pictureSize = "fill"; check(view.zoom === 1, "fill enlarges small ones")
        const wheel = (d, mod) => { mouseWheel(app.contentItem, 800, 300, 0, d, Qt.NoButton, mod ?? Qt.NoModifier); wait(60) }
        wheel(-120); check(view.index === 2 && view.zoom === 1, "the wheel goes to the next picture: " + view.index)
        wheel(-120); wheel(120); wheel(120); check(view.index === 1, "and back, one for each notch: " + view.index)
        lib.wheel = "zoom"; wheel(240); check(view.index === 1 && view.zoom > 1.2, "or zooms, as Settings say"); key(Qt.Key_0); lib.wheel = "step"
        wheel(480, Qt.ControlModifier); check(view.zoom > 1.2 && view.index === 1, "Ctrl and wheel zooms: " + view.zoom.toFixed(2)); shot("zoom")
        mouseDrag(app.contentItem, app.width / 2, app.height / 2, 80, 60); wait(50); check(!view.bare && (view.shift.x !== 0 || view.shift.y !== 0), "dragging moves the picture and keeps the controls")
        key(Qt.Key_Right); check(view.index === 2 && view.zoom === 1, "right arrow")
        flicker(lib, view)
        key(Qt.Key_I); wait(120); shot("details-moving"); wait(500); shot("details")
        const side = named(app.contentItem, "details"); check(near(side.x + side.width, app.width) && view.room === app.width - side.width, "the details are at the right and the picture moved over")
        mouseClick(app.contentItem, 300, 400); wait(500); check(view.bare && view.room === app.width, "a click hides the details too"); mouseClick(app.contentItem, 300, 400); wait(500); check(view.room < app.width, "and brings them back")
        mouseClick(app.contentItem, 300, 400, Qt.RightButton); wait(250); shot("viewer-menu"); const starred = lib.starredCount; press("Add or Remove Star"); wait(200)
        check(lib.starredCount !== starred && view.active && !view.bare, "the menu of the open picture gives or takes the star"); key(Qt.Key_S)
        { // the size from the menu
            const old = lib.pictureSize, from = (text) => { mouseClick(app.contentItem, 300, 400, Qt.RightButton); wait(250); if (text === "Fill the Window") shot("viewer-sizes"); press(text); wait(300) }
            for (const [text, size] of [["Fill the Window", "fill"], ["Actual Size", "actual"], ["Fit in the Window", "fit"]]) { from(text); check(lib.pictureSize === size && near(view.zoom, view.home) && view.active, text + ": " + lib.pictureSize) }
            view.zoomAt(3, 600, 400); wait(200); const by = view.zoom; from("Fit in the Window"); check(by > view.home && Math.abs(view.zoom - view.home) < 0.01, "the same again takes back a zoom by hand: " + by + ", " + view.zoom); lib.pictureSize = old; view.goHome(); wait(200)
        }
        const size0 = lib.pictureSize; lib.pictureSize = "fill"; view.zoomAt(4, 600, 400); wait(500)
        const under = () => { const g = grabImage(app.contentItem), out = []; for (let x = -150; x <= 150; x += 10) for (const y of [27, 64]) { const c = g.pixel(Math.round(view.room / 2) + x, app.height - y); out.push(c.r + c.g + c.b) } return out }
        const withBar = under(); view.bare = true; wait(400); const noBar = under(); view.bare = false; wait(400)
        check(noBar.some(v => v > 0.5) && withBar.filter((v, i) => Math.abs(v - noBar[i]) > 0.1).length > 20, "the controls lie over a large picture: " + withBar.filter((v, i) => Math.abs(v - noBar[i]) > 0.1).length + " of " + noBar.length)
        lib.pictureSize = size0; view.goHome(); wait(300)
        key(Qt.Key_F); wait(900); shot("viewer-film")
        const row = named(app.contentItem, "viewerStrip"), at = view.index; check(lib.viewerFilm && view.tall === app.height - 96 && row.count === lib.count, "F shows the film strip under the picture")
        { const from = row.contentX; mouseWheel(app.contentItem, 700, app.height - 48, 0, -120); wait(350); check(row.contentX - from > row.width / 4 && view.index === at, "the wheel moves the strip and not the picture: " + (row.contentX - from)); mouseWheel(app.contentItem, 700, app.height - 48, 0, 120); wait(350) }
        const other = row.itemAtIndex(at + 1); mouseClick(other, other.width / 2, 30); wait(400); check(view.index === at + 1 && row.currentIndex === at + 1, "a click in it opens that picture"); key(Qt.Key_Left)
        key(Qt.Key_F); wait(400); check(view.tall === app.height, "and F hides it")
        key(Qt.Key_Escape); check(view.active, "Escape closes the details first")
        key(Qt.Key_S); check(lib.starredCount === 1, "star from the viewer")
        key(Qt.Key_Escape); wait(90); check(view.active && view.grow > 0 && view.grow < 1 && app.gallery.visible && app.gallery.opacity > 0, "the tiles are there while it closes: " + view.grow.toFixed(2) + " " + app.gallery.opacity.toFixed(2)); shot("closing")
        wait(450); check(!view.active, "closed"); check(app.gallery.activeFocus, "focus is back")

        click(0, Qt.ControlModifier); click(3, Qt.ShiftModifier); check(lib.selected === 4, "Shift range: " + lib.selected); shot("selected")
        key(Qt.Key_Escape); check(lib.selected === 0, "Escape clears")
        key(Qt.Key_A, Qt.ControlModifier); check(lib.selected === lib.count, "Ctrl+A"); key(Qt.Key_Escape)

        const a = lib.createAlbum("Mountains", 0), b = lib.createAlbum("Tatras", a)
        click(1, Qt.ControlModifier); click(3, Qt.ControlModifier); lib.addToAlbum(b, -1); lib.clearSelection()
        lib.scope = "album:" + a; wait(80); shot("album0"); check(lib.count === 2, "an album shows the albums inside it"); wait(400); check(unreadable(app.gallery).length === 0, "no good picture is called unreadable: " + JSON.stringify(unreadable(app.gallery))); shot("album")
        app.sidebar.newAlbum(a); wait(80); check(app.sidebar.typing, "name field has the focus")
        for (const k of [Qt.Key_R, Qt.Key_Y, Qt.Key_S, Qt.Key_Y]) keyClick(k)
        shot("naming"); key(Qt.Key_Return); check(lib.albumTree.length === 3, "album made by typing"); check(lib.starredCount === 1, "typing S in a name does not star")
        app.sidebar.newAlbum(0); wait(60); key(Qt.Key_Escape); check(lib.albumTree.length === 3 && !app.sidebar.typing, "Escape cancels a name")
        lib.scope = "all"; wait(50)

        for (const g of ["hour", "day", "week", "month", "year"]) { lib.group = g; wait(120); check(lib.headingCount > 0, g + ": " + lib.headingCount + " groups") }
        lib.group = "month"; wait(300); shot("months")
        for (const m of ["squares", "list", "film"]) { lib.mode = m; wait(500); shot(m); click1(m) }
        lib.group = "none"; lib.mode = "tiles"; wait(100)
        lib.gap = 0; wait(300); shot("gap0"); lib.gap = 6
        const s = app.settings
        s.open(); wait(500); check(s.visible && s.title === "View", "Settings is a window: " + s.title); shots.saveWindow(s, "shot-settings-view.png")
        const tall = s.height, second = named(s.contentItem, "tab1")
        mouseClick(second, 30, 30); wait(400)
        check(s.title === "Folders" && s.height === tall && s.height === s.tall && s.spare > 5 * 45, "the second tab, as tall as the first and with room for six folders: " + s.height + ", " + s.spare + " left")
        const look = named(s.contentItem, "autoLook"); check(look.on && look.visible, "new pictures are looked for by itself"); look.clicked(); wait(100); check(!lib.autoLook, "which can be turned off"); shots.saveWindow(s, "shot-settings-by-hand.png"); look.clicked(); wait(200)
        check(lib.roots.length === 1, "it lists the folders"); shots.saveWindow(s, "shot-settings-folders.png")
        mouseClick(named(s.contentItem, "tab2"), 30, 30); wait(300)
        const auto1 = named(s.contentItem, "autoUpdate"); check(s.title === "Updates" && s.height === tall && auto1.visible && auto1.on, "the third tab has the updates"); shots.saveWindow(s, "shot-settings-updates.png")
        auto1.clicked(); wait(50); check(!auto1.on && !app.updater.automatic, "which can be turned off"); auto1.clicked(); wait(50)
        check(!named(app.sidebar, "updateRow").visible, "no new version, no line about it")
        s.requestActivate(); wait(300); const inside = Qt.createQmlObject("import QtTest; TestCase { when: false }", s.contentItem) // keys go to the window a TestCase is in
        inside.keyClick(Qt.Key_Escape); wait(200); check(!s.visible, "Escape closes it"); s.close(); inside.destroy()
        app.requestActivate(); wait(300); key(Qt.Key_A, Qt.ControlModifier); check(lib.selected === lib.count, "Ctrl+A works after Settings were closed"); key(Qt.Key_Escape); check(lib.selected === 0, "and Escape too")

        app.gallery.resizeTiles(0.5, 400, 300); wait(300); shot("small")
        const y = 300, lib2 = lib, i0 = lib.firstVisible(y, y)
        app.gallery.resizeTiles(1.4, 400, y); check(lib.tileSize > 0.6, "pinch changes the size: " + lib.tileSize.toFixed(2)); lib.tileSize = 1
        lib.mode = "list"; wait(200); const low = lib.rect(1).height
        app.gallery.resizeTiles(2.5, 400, 200); wait(400); shot("list-large"); check(lib.rect(1).height > low * 2 && lib.tileSize === 1, "pinch makes the rows of the list larger: " + low + " " + lib.rect(1).height)
        lib.rowSize = 1; wait(200); const pane = named(app.gallery, "pane"); pane.contentY = 0
        for (let n = 0; n < 3; ++n) { mouseWheel(app.contentItem, 700, 400, 0, -120); wait(230) }
        check(near(pane.contentY, pane.height), "three slow notches go one window: " + pane.contentY + " of " + pane.height); pane.contentY = 0
        for (let n = 0; n < 6; ++n) { mouseWheel(app.contentItem, 700, 400, 0, -120); wait(20) }
        wait(250); const one = Math.min(pane.contentY, pane.contentHeight - pane.height); check(one > 3 * pane.height || pane.atYEnd, "six fast ones much further: " + one / pane.height); pane.contentY = 0
        // On a long list: strokes of six notches with a pause between them, as a finger turns the wheel
        pane.contentHeight = 500 * pane.height; const far = []
        wait(750); for (let s = 0; s < 4; ++s) { const from = pane.contentY; for (let n = 0; n < 6; ++n) { mouseWheel(app.contentItem, 700, 400, 0, -120); wait(20) } wait(250); far.push((pane.contentY - from) / pane.height) }
        check(far[1] > 1.5 * far[0] && far[3] > far[1] && far[0] + far[1] + far[2] + far[3] > 40, "strokes go on faster: " + far.map(f => f.toFixed(1)))
        const slow0 = pane.contentY; for (let n = 0; n < 3; ++n) { wait(230); mouseWheel(app.contentItem, 700, 400, 0, -120) } wait(250); check(near(pane.contentY - slow0, pane.height), "slow notches are exact at once: " + (pane.contentY - slow0) / pane.height)
        wait(750); const fine0 = pane.contentY; for (let n = 0; n < 24; ++n) { mouseWheel(app.contentItem, 700, 400, 0, -15); wait(25) } wait(250); check(Math.abs((pane.contentY - fine0) / pane.height - 1) < 0.35, "a wheel with fine steps goes as far: " + (pane.contentY - fine0) / pane.height)
        wait(750); mouseWheel(app.contentItem, 700, 400, 0, 120); wait(250); check(app.gallery.wheel.boost === 1, "turning back starts slowly"); pane.contentHeight = Qt.binding(() => Math.max(pane.height, lib.length)); pane.contentY = 0; wait(100)
        lib.mode = "tiles"; wait(200)
        // Ctrl and the wheel in the middle of the list: only the size changes, and the picture under the pointer stays there.
        lib.tileSize = 2; wait(300); pane.contentY = Math.round((pane.contentHeight - pane.height) / 2); wait(100)
        {
            const px = 700 - app.panel, under = () => { const y = pane.contentY + 400; let i = lib.firstVisible(y, y); for (let k = i; k <= lib.lastVisible(y, y); ++k) if (px >= lib.rect(k).x) i = k; return i }
            const size = lib.tileSize, at = pane.contentY, i = under(), r = lib.rect(i), part = (at + 400 - r.y) / r.height
            mouseWheel(app.contentItem, 700, 400, 0, -120, Qt.NoButton, Qt.ControlModifier); wait(300)
            const n = lib.rect(i), want = Math.max(0, Math.min(Math.max(0, lib.length - pane.height), n.y + n.height * Math.max(0, Math.min(1, part)) - 400))
            check(at > 100 && lib.tileSize < size && near(pane.contentY, want), "Ctrl and the wheel change the size and do not scroll: " + lib.tileSize.toFixed(2) + ", " + pane.contentY + " of " + want)
        }
        lib.tileSize = 1; pane.contentY = 0; wait(200)
        { // a picture before them goes away under an open menu and under the keys: both stay with their picture
            const menu = app.pictureMenu, g = app.gallery, was = lib.scope
            const starred = []
            for (let i = 0; i < 5; ++i) if (!lib.info(i).starred) { starred.push(lib.info(i).path); lib.star(i) }
            lib.scope = "starred"; wait(200)
            const before = lib.count
            g.keys = true; g.current = 2; menu.show(3); wait(100)
            const under = lib.info(2).path, asked = lib.info(3).path, first = lib.info(0).path
            lib.star(0); wait(200)
            check(lib.count === before - 1 && g.current === 1 && menu.target === 2 && lib.info(1).path === under && lib.info(2).path === asked, "keys and menu keep their picture: " + g.current + ", " + menu.target + " of " + lib.count)
            menu.close(); g.keys = false; lib.scope = was; wait(200)
            for (let i = 0; i < lib.count; ++i) if (lib.info(i).starred && starred.includes(lib.info(i).path)) lib.star(i)
            g.current = 0; wait(200)
        }
        { // a folder gets another name in the panel and its old one back
            const shut = lib.folderRows.length === 1; if (shut) lib.flip(lib.folderRows[0].key)
            const found = lib.folderRows.find(r => r.depth > 0 && !r.kids), row = { path: found.path, name: found.name }, was = lib.scope, total = lib.total, up = row.path.slice(0, -row.name.length)
            const field = () => named(app.sidebar, "nameField")
            const type = (path, name, text, key) => { app.sidebar.renameFolder(path, name); wait(300); const f = field(); check(!!f && f.text === name && f.activeFocus, "the name is in a field: " + f); if (!f) return; f.text = text; if (key === "esc") app.sidebar.endNaming(false, ""); else f.accepted(); wait(1200) }
            type(row.path, row.name, "Not This", "esc"); check(lib.folderRows.some(r => r.path === row.path), "Escape leaves it")
            type(row.path, row.name, "Other Name"); check(lib.folderRows.some(r => r.path === up + "Other Name") && !lib.folderRows.some(r => r.path === row.path) && lib.total === total, "the folder has its new name: " + lib.folderRows.map(r => r.path) + ", " + up + ", " + row.path + ", " + lib.total + " of " + total + ", " + app.note.text)
            check(app.note.text.includes("Other Name"), "and it is said: " + app.note.text)
            type(up + "Other Name", "Other Name", row.name); check(lib.folderRows.some(r => r.path === row.path) && lib.total === total, "and the old one again")
            if (shut) lib.flip(lib.folderRows[0].key)
            lib.scope = was; wait(200)
        }
        lib.mode = "film"; app.gallery.current = 0; wait(400)
        {
            const film = named(app.gallery, "strip"), low = app.height - 60, from = film.contentX
            mouseWheel(app.contentItem, 700, low, 0, -120); wait(350)
            check(near(film.contentX - from, film.width / 3), "the wheel moves the film strip: " + (film.contentX - from) + " of " + film.width)
            mouseWheel(app.contentItem, 700, 300, 0, -120); wait(300); check(app.gallery.current === 1, "over the large picture it goes to the next one: " + app.gallery.current)
            mouseWheel(app.contentItem, 700, 300, 0, 120); wait(300); check(app.gallery.current === 0, "and back")
        }
        lib.mode = "tiles"; wait(300)
        lib.scope = "folder:" + lib.roots[0]; wait(200); const deep = lib.count, order = named(app.sidebar, "order"), rowCount = lib.folderRows[0].count
        mouseClick(order, 16, 16); wait(300); shot("order"); pick("Include subfolders")
        check(!lib.subfolders && lib.count < deep && lib.folderRows[0].count === lib.count, "a folder without its subfolders: " + deep + " " + lib.count); shot("no-subfolders")
        pick("Include subfolders"); check(lib.subfolders && lib.count === deep && lib.folderRows[0].count === rowCount, "and with them again, the menu stayed open")
        lib.scope = "all"; wait(100)
        pick("Name"); check(lib.sort === "name" && lib.ascending && lib.info(0).name < lib.info(lib.count - 1).name, "sorted by name: " + lib.info(0).name + " to " + lib.info(lib.count - 1).name)
        pick("Descending"); check(!lib.ascending && lib.info(0).name > lib.info(lib.count - 1).name, "and the other way")
        pick("Size"); wait(100); shot("order-size"); pick("Date taken"); check(lib.sort === "taken" && !lib.ascending, "back to the date taken")
        pick("Group by"); wait(300); shot("order-groups"); pick("Month"); check(lib.group === "month" && lib.headingCount > 0, "grouped from the menu inside: " + lib.group)
        pick("Folder"); wait(100); check(lib.group === "folder" && lib.headingCount > 1 && lib.info(0).path.split("/").slice(-2)[0] === lib.heading(0).title.split(" / ").pop(), "and by folder: " + lib.heading(0).title)
        const grouped = () => { shot("folders"); lib.group = "none" }
        mouseClick(app.contentItem, app.width - 20, app.height - 20); wait(200); lib.clearSelection(); check(!app.viewer.active, "a click beside the menu only closes it"); grouped()
        { // The title of a group stays at the top until the next one comes
            const g = app.gallery, pane = named(g, "pane"), bar = named(g, "sticky"), mode = lib.mode, size = lib.tileSize
            lib.mode = "tiles"; lib.group = "folder"; lib.tileSize = 2.4; wait(200); pane.contentY = 0; wait(50)
            const a = lib.heading(0), b = lib.heading(1); check(!bar.visible && lib.grouped, "at the start each title is in its place")
            pane.contentY = a.pos + 60; wait(50); check(bar.visible && bar.y === 0 && bar.title === a.title, "the title stays: " + bar.title); shot("sticky")
            const seen = pane.contentY; mouseClick(app.contentItem, g.x + 200, 16); wait(200); check(!app.viewer.active, "a click on it does not open the picture under it")
            mouseWheel(app.contentItem, g.x + 200, 16, 0, -120); wait(500); check(pane.contentY > seen, "the wheel scrolls over it"); 
            pane.contentY = b.pos - 8 - 16; wait(50); check(bar.y === -16 && bar.title === a.title, "the next one pushes it: " + bar.y); shot("sticky-push")
            pane.contentY = b.pos; wait(50); check(bar.y === 0 && bar.title === b.title, "and takes its place: " + bar.title)
            g.current = 0; g.keys = true; g.reveal(0, false); wait(50); check(lib.rect(0).y >= pane.contentY + (bar.visible ? bar.height + bar.y : 0), "the arrow keys do not hide a picture under it"); g.keys = false
            lib.group = "none"; pane.contentY = 200; wait(50); check(!bar.visible, "without groups there is none"); pane.contentY = 0; lib.tileSize = size; lib.mode = mode; wait(100)
        }
        // Hiding a part of the panel
        const part = n => named(app.sidebar, n), hit = i => { mouseClick(i, i.width / 2, i.height / 2); wait(150) }
        const eye = part("albumsHeader"); check(!part("hiddenHeader").visible, "nothing is hidden"); hit(named(eye, "hide")); check(!eye.visible && part("hiddenHeader").visible && part("hidden-albums") !== null && lib.hiddenSections.join() === "albums", "the eye hides the albums")
        hit(named(part("foldersHeader"), "hide")); check(lib.hiddenSections.join() === "albums,folders" && !part("foldersHeader").visible, "and the folders"); shot("panel-hidden")
        hit(part("hidden-folders")); check(part("foldersHeader").visible && lib.hiddenSections.join() === "albums", "a click brings them back")
        const k1 = lib.folderRows[0].key; app.sidebar.placeMenu(k1); wait(250); press("Hide"); wait(150)
        check(!lib.folderRows.some(r => r.key === k1) && part("hidden-" + k1) !== null && lib.count > 0, "one folder can be hidden, its pictures stay"); shot("folder-hidden"); hit(part("hidden-" + k1)); check(lib.folderRows[0].key === k1, "and comes back")
        app.sidebar.newAlbum(0); wait(100); check(eye.visible && !part("hiddenHeader").visible, "a new album brings the albums back"); app.sidebar.endNaming(false, ""); wait(100)
        const helpIcon = part("helpButton"), gearRow = part("settingsRow"), a1 = helpIcon.mapToItem(app.contentItem, 0, 0), b1 = gearRow.mapToItem(app.contentItem, 0, 0)
        check(a1.y === b1.y && helpIcon.height === gearRow.height && a1.x >= b1.x + gearRow.width && a1.x + helpIcon.width <= app.panel, "help is an icon beside Settings")
        hit(helpIcon); check(app.help.visible, "and opens the help"); app.help.close(); wait(200)
        // The edge of the panel
        const pull = (from, by) => { mousePress(app.contentItem, from, 500); for (let n = 1; n <= 5; ++n) mouseMove(app.contentItem, from + by * n / 5, 500, 10, Qt.LeftButton); mouseRelease(app.contentItem, from + by, 500); wait(150) }
        pull(app.panel, 100); check(app.panel === 332 && app.sidebar.width === 332 && app.gallery.x === 332 && lib.selected === 0, "the edge makes the panel wider: " + app.panel); shot("panel-wide")
        pull(app.panel, 900); check(app.panel === 480, "but not too wide: " + app.panel); const whole = app.width; app.width = 800; wait(200); check(app.panel === 320, "and a small window keeps room for the pictures: " + app.panel); app.width = whole; wait(200); check(app.panel === 480, "the width comes back")
        pull(app.panel, -470); check(app.panel === 180, "nor too narrow: " + app.panel); shot("panel-narrow"); wait(600)
        mouseDoubleClickSequence(app.contentItem, app.panel, 500); wait(150); check(app.panel === 232, "a double click brings the usual width back: " + app.panel)
        wait(200)
        const narrow = named(app.sidebar, "filters"); mouseClick(narrow, 12, 12); wait(300); shot("filters-empty")
        const lastX = n => { const f = named(app.Overlay.overlay, "filter-" + n); return f.mapToItem(app.contentItem, f.width, 0).x }; check(["maxSize", "maxMp", "to", "camera", "shape"].every(n => lastX(n) === lastX("kind")), "the fields end at one edge")
        for (const k of [Qt.Key_2, Qt.Key_0, Qt.Key_2]) keyClick(k)
        wait(100); check(lib.filters === 0 && lib.wrongFilters.length === 1 && lib.count === lib.total, "half a date is marked and hides nothing"); shot("filters-wrong")
        lib.filter = { shape: "portrait" }; wait(100); const upright = lib.count; check(upright > 0 && upright < lib.total && lib.filters === 1, "only portraits: " + upright)
        const only = named(app.Overlay.overlay, "filter-starred"); const fits = i => { let far = 0; for (const c of i.children ?? []) if (c.visible) far = Math.max(far, c.x + c.width, c.x + fits(c)); return far }; const edge = n => { const i = named(app.Overlay.overlay, "filter-" + n); return i.mapToItem(only.parent, i.width, 0).x }; check(["maxSize", "maxMp", "kind", "camera", "shape"].every(n => edge(n) === edge("to")), "fields and choices end at one line: " + ["to", "maxSize", "maxMp", "kind", "camera", "shape"].map(edge)); check(fits(only.parent) <= only.parent.width + 0.5, "nothing sticks out of the filters: " + fits(only.parent) + " of " + only.parent.width); mouseClick(only, only.width - 15, 12); wait(100); check(lib.filters === 2 && lib.count <= upright, "and only starred ones: " + lib.count); shot("filters")
        mouseClick(app.contentItem, app.width - 20, app.height - 20); wait(300); shot("filters-on"); check(!app.viewer.active && lib.filters === 2, "a click beside closes the filters and they stay on")
        mouseClick(named(app.sidebar, "noFilters"), 12, 12); wait(150); check(lib.filters === 0 && lib.count === lib.total, "the cross turns them off"); lib.clearSelection()
        app.sidebar.find(); wait(50); for (const k of [Qt.Key_P, Qt.Key_1]) keyClick(k)
        for (let n = 0; n < 40 && lib.search === ""; ++n) wait(50)
        check(lib.count > 0 && lib.count < lib.total, "search: " + lib.count + " for " + lib.search + ", keys go to " + app.activeFocusItem + ", active " + app.active); key(Qt.Key_Escape); check(lib.count === lib.total && app.gallery.activeFocus, "Escape clears the search and the keys go to the pictures")
        lib.theme = "light"; wait(300); shot("light"); lib.theme = "dark"
        const q = tileAt(2); mouseClick(app.contentItem, q.x, q.y, Qt.RightButton); wait(250); shot("menu"); press("Add or Remove Star")
        check(lib.starredCount === 0, "right-click menu takes the star away: " + lib.starredCount); lib.star(2)
        lib.clearSelection(); click(2, Qt.ControlModifier); press("Add to Album…", app.contentItem); shot("albums"); press("Mountains")
        check(lib.albumTree[0].count === 3, "Add to Album from the bar: " + lib.albumTree.map(x => x.name + " " + x.count)); check(lib.selected === 0, "the selection is cleared after it")
        mouseClick(app.contentItem, 80, albumRowY(), Qt.RightButton); wait(250); press("Delete Album…"); wait(250); shot("delete"); press("Delete Album"); wait(200); check(lib.albumTree.length === 0, "album deleted with those inside: " + lib.albumTree.length); check(lib.total === lib.count, "no picture was lost")
        lib.scope = "starred"; wait(200); check(lib.count === 1, "starred")
        lib.scope = "all"; wait(100)

        albums(lib)
        languages(lib)

        // The Trash, and back
        const bin = text => { for (let n = 0; n < 60 && !text(); ++n) wait(50); return text() }, every = lib.total, note = named(app.contentItem, "note")
        key(Qt.Key_Delete); wait(300); check(lib.total === every, "Delete does nothing when no picture is pointed at")
        click(1, Qt.ControlModifier); click(2, Qt.ControlModifier); const lost = [lib.info(1).path, lib.info(2).path]; app.width = app.minimumWidth; wait(200); shot("selected-narrow")
        const bar = i => { for (const c of i.children) if (c.askAlbum && c.guests !== undefined) return c }; const strip = bar(app.contentItem); check(strip.x >= 232 && strip.x + strip.width <= app.width, "the bar of the selection fits the smallest window: " + strip.x + " " + strip.width); app.width = 1280; wait(200)
        key(Qt.Key_Delete); check(bin(() => lib.total === every - 2), "Delete moves the selection to the Trash: " + lib.total); check(lib.selected === 0 && lib.canUndo, "nothing is selected after it"); wait(200); shot("trashed")
        press("Undo", note); check(bin(() => lib.total === every) && lost.every(p => { for (let i = 0; i < lib.count; ++i) if (lib.info(i).path === p) return true }), "Undo brings them back")
        app.gallery.openPicture(2); wait(500); const first = view.pic.path, next = lib.info(3).path
        key(Qt.Key_Delete); check(bin(() => lib.total === every - 1), "Delete in the viewer"); wait(300); check(view.active && view.pic.path === next, "the next picture takes its place"); shot("viewer-trashed")
        key(Qt.Key_Z, Qt.ControlModifier); check(bin(() => lib.total === every), "Ctrl+Z brings it back"); wait(100); check(view.active && view.pic.path === first, "and shows it")
        mouseClick(app.contentItem, 300, 400, Qt.RightButton); wait(250); shot("viewer-menu-long"); press("Copy"); check(note.opacity > 0, "Copy says so")
        const uris = lib.dragData(2)["text/uri-list"]; check(uris.startsWith("file://") && uris.indexOf("\n") < 0, "one picture is dragged out: " + uris)
        key(Qt.Key_Escape); wait(450); lib.selectAll(); check(lib.dragData()["text/uri-list"].split("\r\n").length === lib.count, "or all that are selected"); lib.clearSelection()
        // The drag of the system waits for a real mouse on X11 and Windows, so here it only has to be asked for.
        const mover = named(app.contentItem, "dragger"), kind = mover.Drag.dragType; mover.Drag.dragType = Drag.None
        let drags = 0; const count = () => ++drags; app.gallery.dragged.connect(count); const from = tileAt(1), y0 = named(app.gallery, "pane").contentY
        mousePress(app.contentItem, from.x, from.y); for (let n = 1; n < 6; ++n) { mouseMove(app.contentItem, from.x + 6 * n, from.y + 2 * n, 10, Qt.LeftButton); if (drags) break }
        mouseRelease(app.contentItem, from.x + 30, from.y + 10); wait(300); check(drags === 1 && !view.active && named(app.gallery, "pane").contentY === y0, "a mouse drags a picture out: " + drags); app.gallery.dragged.disconnect(count)
        check(bin(() => mover.Drag.active) && mover.Drag.mimeData["text/uri-list"].startsWith("file://"), "with its file"); check(String(mover.Drag.imageSource).startsWith("image://dragged/"), "and a small picture"); mover.Drag.active = false; mover.Drag.dragType = kind
        lib.cannotTrash(1, "picture.jpg"); wait(300); shot("delete-forever"); press("Cancel"); check(lib.total === every, "nothing is deleted without a yes")

        // A picture from outside the library
        lib.search = "p1"; app.sidebar.find(); lib.openFile(shots.folder() + "/shot-open.png"); wait(100)
        check(view.active && view.grow === 1 && view.pic.name === "shot-open.png" && lib.search === "", "a picture from another folder opens at once: " + view.pic.name)
        check(bin(() => lib.count > 20) && view.pic.name === "shot-open.png" && lib.total === every && lib.roots.length === 1, "the others of its folder come, the library stays as it was: " + lib.count); wait(300); shot("opened")
        key(Qt.Key_S); check(lib.starredCount === 1, "it takes no star"); key(Qt.Key_Right); check(view.pic.guest && view.pic.name !== "shot-open.png", "the next one of the folder"); key(Qt.Key_Escape); wait(450); shot("opened-tiles")
        check(!view.active && lib.scope === "opened" && named(app.sidebar, "guest").visible, "its folder has a row of its own")
        lib.openFile(first); wait(100); check(view.active && view.pic.path === first && lib.scope.startsWith("folder:") && !view.pic.guest, "a picture of the library opens in its folder: " + lib.scope); key(Qt.Key_Escape); wait(450)
        lib.openFile(shots.folder() + "/log.txt"); wait(200); check(!view.active && note.opacity > 0, "what is no picture is refused"); shot("refused")
        lib.scope = "all"
    }
    // The overview, an album with albums, Starred, dropping, own order, smart albums and the start.
    function albums(lib) {
        const g = app.gallery, pane = named(g, "pane"), header = named(app.sidebar, "albumsHeader")
        const id = i => lib.info(i).id, mid = n => { const i = lib.cards.findIndex(c => c.name === n), r = lib.cardRect(i); return Qt.point(g.x + r.x + r.width / 2, g.y + r.y + r.height / 2 - pane.contentY) }
        const a = lib.createAlbum("Mountains", 0), inside = lib.createAlbum("Tatras", a), made = []
        lib.addIds(a, [id(0), id(3)]); lib.addIds(inside, [id(5)])
        for (const [n, name] of [[0, "Holidays"], [1, "House"], [2, "Autumn"]]) { const x = lib.createAlbum(name, 0); made.push(x); lib.addIds(x, [0, 1, 2, 3, 4].map(k => id(n * 4 + k))) }
        mouseClick(app.contentItem, 60, header.mapToItem(app.contentItem, 0, 13).y); wait(700)
        check(lib.scope === "albums" && header.open && lib.cards.length === 4 && lib.count === 0, "the heading Albums opens the overview: " + lib.cards.map(c => c.name)); shot("albums")
        mouseClick(header, header.width - 59, 13); wait(100); check(!header.open && lib.scope === "albums", "its arrow folds the list"); mouseClick(header, header.width - 59, 13); wait(100)
        g.forceActiveFocus(); key(Qt.Key_Right); check(g.card === 0, "arrows go to the albums"); key(Qt.Key_Right); wait(150); shot("albums-cursor"); const at = lib.cards[g.card].key; key(Qt.Key_Return); check(lib.scope === at, "Return opens the album")
        lib.scope = "albums"; lib.mode = "film"; wait(100); check(!g.film && pane.visible && lib.cards.length === 4, "also in the film strip"); lib.mode = "tiles"; wait(100)
        const p = mid("Mountains"); mouseClick(app.contentItem, p.x, p.y, Qt.RightButton); wait(250); shot("album-menu"); press("Add Star"); check(lib.place("album:" + a).starred, "a star for an album")
        app.sidebar.placeMenu(lib.folderRows[0].key); wait(250); shot("folder-menu")
        const bare = m => { const out = []; const f = i => { if (i.glyph !== undefined && i.inset !== undefined && i.visible && !i.glyph) out.push(i.text); for (const c of i.children ?? []) f(c) }; f(m); return out }
        check(bare(app.Overlay.overlay).length === 0, "every row of the menu has an icon: " + bare(app.Overlay.overlay)); press("Scan Folder"); for (let n = 0; n < 100 && (lib.scanning || !app.note.visible); ++n) wait(50)
        check(app.note.text.startsWith("No new pictures in"), "one folder is scanned: " + app.note.text); wait(200)
        // What the system calls while pictures are dragged
        app.held = lib.dragIds(-1); lib.scope = "album:" + made[1]; app.held = [id(1), id(2)]; lib.scope = "albums"; wait(100)
        const here = n => { const q = mid(n); return [q.x - g.x, q.y - g.y + pane.contentY] }, had = lib.cards.find(c => c.name === "Mountains").count
        g.hold(...here("Mountains")); wait(100); shot("albums-drop"); check(g.overCard >= 0, "an album takes pictures"); check(g.drop(...here("Mountains")) && lib.cards.find(c => c.name === "Mountains").count > had, "and has them: " + had + " " + lib.cards.find(c => c.name === "Mountains").count)
        const q = mid("Mountains"); mouseClick(app.contentItem, q.x, q.y); wait(700); check(lib.scope === "album:" + a && lib.cards.length === 1 && lib.cards[0].name === "Tatras" && lib.rect(0).y > lib.cardRect(0).y + lib.cardRect(0).height, "a click opens it, the album inside is above the pictures"); shot("album-inside")
        g.forceActiveFocus(); key(Qt.Key_Right); key(Qt.Key_Down); check(g.card === -1 && g.current === 0, "below the albums the pictures begin"); key(Qt.Key_Up); check(g.card === 0, "and back up")
        const last = id(lib.count - 1), r = lib.rect(0); app.held = [last]; g.hold(r.x + 5, r.y + 50); wait(100); shot("own-order"); check(g.spot && g.spot.index === 0 && !g.spot.after, "a place between pictures"); g.drop(r.x + 5, r.y + 50); check(id(0) === last && lib.ownOrder, "a picture is moved to the front"); app.held = []
        mouseClick(named(app.sidebar, "order"), 16, 16); wait(300); shot("order-own"); pick("Date taken"); check(!lib.ownOrder, "a sorting turns the own order off"); pick("Own order of this album"); check(lib.ownOrder && id(0) === last, "and it comes back"); mouseClick(app.contentItem, app.width - 20, app.height - 20); wait(200)
        const c = tileAt(1); mouseClick(app.contentItem, c.x, c.y - pane.contentY, Qt.RightButton); wait(250); const cover = id(1); press("Use as Album Cover"); check(lib.place("album:" + a).cover === cover, "a picture becomes the cover")
        // A search becomes an album
        lib.scope = "all"; lib.filter = { shape: "portrait" }; const upright = lib.count; mouseClick(named(app.sidebar, "filters"), 12, 12); wait(300); shot("filters-save"); press("Save as Smart Album…"); wait(300); check(app.sidebar.naming?.rule?.filter.shape === "portrait", "a search asks for a name")
        for (const k of [Qt.Key_U, Qt.Key_P]) keyClick(k)
        shot("naming-smart"); key(Qt.Key_Return); wait(300); check(lib.scopeSmart && lib.filters === 0 && lib.count === upright && g.activeFocus !== undefined, "and becomes an album: " + lib.count + " of " + upright); shot("smart")
        const smart = lib.scopeAlbum; app.sidebar.editRule(smart); wait(300); check(lib.filters === 1 && lib.scope === "all", "its search can be changed"); lib.filter = { shape: "landscape" }; wait(50); press("Save in “up”"); wait(300); check(lib.scopeAlbum === smart && lib.filters === 0 && lib.count > 0 && lib.info(0).width > lib.info(0).height, "and is saved: " + lib.count)
        lib.starPlace("folder:" + lib.roots[0]); lib.scope = "starred"; wait(700); shot("starred"); check(lib.cards.map(c => c.kind).join() === "album,folder" && lib.count === lib.starredCount, "stars of albums and folders are above the pictures: " + lib.cards.map(c => c.kind))
        const s = app.settings; s.open(); s.tab = 0; wait(400); const start = named(s.contentItem, "start"); check(start.model.slice(0, 4).join() === "all,last,albums,starred" && start.model.includes("folder:" + lib.roots[0]), "the places after the start: " + start.model); start.popup.open(); wait(300); shots.saveWindow(s, "shot-settings-start.png"); start.popup.close(); start.picked("albums"); wait(50); check(lib.start === "albums" && start.displayText === "Albums", "Settings choose what is shown after the start: " + start.displayText); lib.start = "all"; s.close(); wait(100); app.requestActivate(); wait(300)
        lib.theme = "light"; lib.scope = "albums"; wait(500); shot("albums-light"); lib.theme = "dark"
        lib.starPlace("folder:" + lib.roots[0]); for (const x of [a, smart].concat(made)) lib.deleteAlbum(x)
        lib.scope = "all"; g.forceActiveFocus(); g.keys = false; wait(200); check(lib.cards.length === 0 && lib.count === lib.total, "all is as before")
    }
    // Going through pictures: at no moment is the window empty or a picture drawn into the frame of another one.
    function flicker(lib, view) {
        const seen = () => { const out = []; const f = i => { for (const c of i.children ?? []) { if (c.visible && c.held !== undefined && c.wanted !== undefined && c.ready) out.push(c) } }; f(named(view, "reel")); return out }
        const good = i => lib.info(i).readable !== false
        const empty = [], wrong = [], look = what => { const s = seen(); if (!s.length) empty.push(what); for (const p of s) if (p.sharp && p.held !== p.source) wrong.push(what) }
        const both = what => { const s = seen(); if (s.length !== 2 || Math.abs(Math.abs(s[0].x + s[0].width / 2 - s[1].x - s[1].width / 2) - view.pitch) > 2) wrong.push("not side by side " + what + " " + s.length) }
        let first = 3; while (![0, 1, 2, 3, 4, 5].every(k => good(first + k))) ++first
        view.show(first); wait(900); let moved = false
        for (let n = 0; n < 4; ++n) { view.step(1); look("step " + n); if (!view.art.sharp) wrong.push("not ready before it moves " + n)
            for (let k = 0; k < 14; ++k) { wait(20); look("step " + n + "/" + k); if (Math.abs(view.pull) > 0.02) { both(n + "/" + k); if (!moved) shot("sliding"); moved = true } } wait(300) }
        check(moved, "the next picture comes from the side"); check(view.pull === 0 && seen().length === 1, "and stops")
        check(empty.length === 0, "never an empty window: " + empty); check(wrong.length === 0, "never a wrong picture: " + wrong)
        // Fingers
        const x = app.width / 2, y = 300, at = view.index, send = (dx, dy, p) => shots.fingers(app, x, y, dx, dy, p)
        send(0, 0, 1); for (let k = 0; k < 10; ++k) { send(-20, 0, 2); wait(10) }
        check(Math.abs(view.pull * view.pitch + 200) < 1 && view.index === at, "the picture follows the fingers: " + view.pull * view.pitch); both("pulled"); shot("pulled"); wait(300); check(view.held && view.pull < 0, "and waits while they rest")
        send(0, 0, 3); check(view.index === at, "a short pull that rests goes back"); wait(400); check(view.pull === 0, "to its place")
        send(0, 0, 1); for (let k = 0; k < 5; ++k) { send(-40, 0, 2); wait(10) } send(0, 0, 3); check(view.index === at + 1 && view.pull > 0.5, "a flick goes on from where the fingers left it: " + view.pull)
        wait(60); const mid = view.pull; send(0, 0, 1); check(Math.abs(view.pull - mid) < 0.2 && view.pull > 0, "the next touch catches it on the way"); for (let k = 0; k < 5; ++k) { send(-40, 0, 2); wait(10) } send(0, 0, 3); check(view.index === at + 2, "and a second flick goes one further"); wait(400); check(view.pull === 0 && seen().length === 1, "all stops")
        send(0, 0, 1); for (let k = 0; k < 5; ++k) { send(0, 40, 2); wait(10) } send(0, 0, 3); check(view.index === at + 1, "up and down work too"); wait(400)
        view.show(0); wait(400); send(0, 0, 1); for (let k = 0; k < 10; ++k) { send(60, 0, 2); wait(5) } check(view.pull > 0 && view.pull < 0.4, "nothing before the first: it only gives way " + view.pull); send(0, 0, 3); wait(400); check(view.index === 0 && view.pull === 0, "and comes back")
        view.show(first); wait(400)
        view.lastStep = 0; view.step(1); view.step(1); check(view.pull === 0, "two at once do not queue up")
        empty.length = 0; for (let n = 0; n < 12; ++n) { view.step(1); wait(30); if (good(view.index) && good(view.index - 1)) look("fast " + n) } check(empty.length === 0, "nor is it empty when going fast: " + empty)
        wait(300); view.step(8); check(view.pull === 1 && view.art.index === view.index, "a jump slides too"); wait(400)
        lib.slides = false; view.step(-1); check(view.pull === 0 && view.art.index === view.index, "Settings turn it off"); lib.slides = true
        view.show(2); wait(500)
    }
    // Every language fits: no text is cut and none runs into the control beside it.
    function languages(lib) {
        const s = app.settings, h = app.help
        const cut = (item, out) => { for (const c of item.children ?? []) { if (!c.visible || c.objectName === "tile") continue
            if (c.truncated && !/[\/\\]/.test(c.text)) out.push(c.text)
            if (c.paintedWidth > 0 && c.wrapMode === Text.NoWrap && c.x >= 0) for (const o of item.children) if (o !== c && o.visible && o.width > 0 && o.x > c.x + c.leftPadding && o.width < item.width - 40 && o.y < c.y + c.height && o.y + o.height > c.y && c.x + c.leftPadding + c.paintedWidth > o.x + 1 && o.objectName !== "frame") out.push(c.text + " | " + Math.round(c.x + c.leftPadding + c.paintedWidth - o.x))
            cut(c, out) } return out }
        check(lib.languages.length === 7, "languages: " + lib.languages)
        lib.scope = "all"; lib.group = "month"; const titles = []
        for (const l of lib.languages) {
            lib.language = l; wait(150); s.open()
            for (const t of [0, 1]) { s.tab = t; wait(200); grabImage(s.contentItem); const bad = cut(s.contentItem, []); check(bad.length === 0, l + " settings " + t + " fit: " + bad); shots.saveWindow(s, "shot-" + l + "-settings" + t + ".png") }
            s.close()
            grabImage(app.contentItem); const side = cut(app.sidebar, []).filter(x => !/sample/.test(x)); check(side.length === 0, l + " panel fits: " + side)
            click(1, Qt.ControlModifier); click(2, Qt.ControlModifier); wait(300); grabImage(app.contentItem); const bar = cut(app.contentItem, []); check(bar.length === 0, l + " selection fits: " + bar); shot(l + "-selected"); lib.clearSelection()
            for (const b of ["order", "filters"]) { const w = named(app.sidebar, b); mouseClick(w, w.width / 2, w.height / 2); wait(300); grabImage(app.contentItem); const bad = cut(app.Overlay.overlay, []); check(bad.length === 0, l + " " + b + " fits: " + bad); shot(l + "-" + b); mouseClick(app.contentItem, app.width - 20, app.height - 20); wait(250) }
            h.open(); wait(250); check(h.pages.length === 8 && h.pages.every(p => p.title && p.blocks.length > 3), l + " help has its pages"); titles.push(h.pages[1].title); const bad = cut(h.contentItem, []); check(bad.length === 0, l + " help fits: " + bad); h.go("albums"); wait(150); shots.saveWindow(h, "shot-" + l + "-help.png"); h.close()
        }
        check(new Set(titles).size === 7, "the help is in every language: " + titles)
        lib.language = "cs"; wait(100); check(app.sidebar !== null && h.title === "Nápověda pro Bamboo Pictures", "the language changes at once: " + h.title)
        lib.language = "en"; lib.group = "none"; wait(100); check(h.title === "Bamboo Pictures Help", "and back")
        app.requestActivate(); app.gallery.forceActiveFocus(); wait(300); key(Qt.Key_F1); wait(300); check(h.visible, "F1 opens the help"); const f = named(h.contentItem, "helpSearch"); f.text = "smart"; wait(100); check(h.pages.length > 0 && h.pages.length < 5, "its search: " + h.pages.map(p => p.id)); h.close(); app.requestActivate(); app.gallery.forceActiveFocus(); wait(300)
    }
    function pick(text) { // a choice in the menu Sort and group, which stays open
        grabImage(app.contentItem)
        const f = i => { for (const c of i.children ?? []) { if (c.visible && c.text === text && c.inset) return c; const r = f(c); if (r) return r } return null }
        const b = f(app.Overlay.overlay); if (!b) { check(false, "no choice " + text); return }
        mouseClick(b, 60, b.height / 2); wait(150)
    }
    function press(text, where) { // clicks a button or a menu row that lies over the window
        grabImage(app.contentItem) // draws one frame: rows of a menu get their places only then, late with software drawing
        const f = i => { for (const c of i.children ?? []) { if (c.visible && c.text === text && c.clicked) return c; const r = f(c); if (r) return r } return null }
        const b = f(where ?? app.Overlay.overlay); if (!b) { check(false, "no " + text); return }
        mouseClick(b, b.width / 2, b.height / 2); wait(200)
    }
    function albumRowY() { const f = i => { for (const c of i.children ?? []) { if (c.text === "Mountains" && c.canAdd) return c; const r = f(c); if (r) return r } return null }; return f(app.sidebar).mapToItem(app.contentItem, 0, 14).y }
    function click1(m) { // opening and closing works in every view
        const view = app.viewer
        app.gallery.openPicture(m === "film" ? app.gallery.current : 5); wait(100)
        const from = view.from; check(from.width > 10 && from.x >= 232 && from.y >= -1, m + ": opens from its tile"); wait(400); check(view.grow === 1, m + ": open")
        view.step(1); view.close(); wait(450); check(!view.active, m + ": closed")
    }
}
