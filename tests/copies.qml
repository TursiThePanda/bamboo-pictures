import QtQuick
import QtTest
import QtQuick.Controls.Basic

// Duplicates in the window. Run by scripts/test-window-native.sh with SCRIPT=copies.qml COPIES=1: five pictures are in the
// sample once more in the folder Phone, and three of them also in Desert.
TestCase {
    id: t
    required property var app
    property int failures: 0
    name: "copies"
    when: false
    Timer { interval: 300; running: true; onTriggered: { try { t.run() } catch (e) { t.check(false, "exception " + e + " " + e.stack) } console.info(t.failures ? "FAILED " + t.failures : "ALL PASSED"); Qt.exit(t.failures ? 1 : 0) } }
    function check(ok, what) { console.info((ok ? "ok    " : "FAIL  ") + what); if (!ok) ++failures }
    function shot(name) { shots.save("shot-" + name + ".png") }
    function named(item, n) { if (item.objectName === n) return item; for (const c of item.children ?? []) { const f = named(c, n); if (f) return f } return null }
    function press(text, where) {
        grabImage(app.contentItem)
        const f = i => { for (const c of i.children ?? []) { if (c.visible && c.text === text && c.clicked) return c; const r = f(c); if (r) return r } return null }
        const b = f(where ?? app.Overlay.overlay); if (!b) { check(false, "no " + text); return }
        mouseClick(b, b.width / 2, b.height / 2); wait(200)
    }
    function until(what, f) { for (let n = 0; n < 100 && !f(); ++n) wait(50); check(f(), what) }
    function run() {
        const lib = app.library, bar = named(app.contentItem, "copyBar"), line = named(app.gallery, "folderCopies")
        until("the library is read", () => !lib.scanning && lib.total > 60); wait(300)
        const total = lib.total, phone = lib.roots[0] + "/Phone"
        lib.scope = "folder:" + phone; wait(200); check(!line.visible, "nothing is told before a search")
        app.sidebar.placeMenu("folder:" + phone); wait(250); shot("copies-folder-menu"); press("Find Duplicates")
        until("copies are found", () => !lib.copySearch && lib.count === 13); wait(400)
        check(lib.shownSpare === 8 && lib.headingCount === 5 && bar.visible, "eight can go: " + lib.shownSpare); shot("copies")
        const rows = [], look = i => { for (const c of i.children ?? []) { if (c.objectName === "tile" && c.index >= 0 && c.visible) rows.push(c); else look(c) } }
        look(app.gallery); check(rows.length > 1 && rows.every(x => x.line && x.width === rows[0].width), "a row for each copy")
        check(rows.every(x => named(x, "keep").visible && named(x, "keep").on === (lib.info(x.index).copy === "stays") && named(x, "keep").x + named(x, "keep").width < named(x, "wholePath").parent.x), "Stays is on the picture that stays")
        const whole = () => rows.filter(x => x.index >= 0).every(x => { const p = named(x, "wholePath"); return p.text === lib.info(x.index).wholePath && p.text.endsWith(lib.info(x.index).name) && !p.truncated && !named(x, "facts").truncated && p.parent.height <= x.height })
        check(whole(), "the whole path is there: " + lib.info(1).wholePath); check(lib.info(1).facts.length > 20, lib.info(1).facts)
        app.width = 700; wait(300); check(whole(), "also in a small window"); shot("copies-small"); app.width = 1280; wait(300)
        lib.scope = "all"; lib.mode = "film"; wait(200); lib.scope = "duplicates:" + phone; wait(400); check(lib.mode === "list" && !app.gallery.film, "also after the film strip"); lib.scope = "all"; check(lib.mode === "film", "which returns"); lib.mode = "tiles"; lib.scope = "duplicates:" + phone; until("found again", () => !lib.copySearch && lib.count === 13); wait(300)
        lib.theme = "light"; wait(400); shot("copies-light"); lib.theme = "dark"; wait(200)
        const first = lib.info(1), r = lib.rect(1); check(first.copy === "goes", "the second one goes")
        mouseClick(app.contentItem, app.gallery.x + r.x + 40, r.y + 60, Qt.RightButton); wait(250); shot("copies-menu"); press("Keep This One"); wait(150)
        check(lib.info(lib.indexOf(first.id)).copy === "stays" && lib.shownSpare === 8, "another one can stay")
        const box = i => { const b = lib.rect(i); mouseClick(app.contentItem, app.gallery.x + b.x + 30, b.y + 20); wait(150) }, now = () => [0, 1, 2].map(i => lib.info(i).copy).join()
        check(now() === "goes,stays,goes", "before the ticks: " + now()); box(2); check(now() === "goes,stays,stays" && !app.viewer.active && lib.shownSpare === 7, "a click on Stays ticks it: " + now()); shot("copies-ticks")
        box(1); check(now() === "goes,goes,stays", "and again takes it away: " + now()); box(2); check(now() === "goes,goes,stays" && app.note.visible, "the last one stays: " + now()); shot("copies-last"); box(1); box(2)
        const q = lib.rect(0); mouseClick(app.contentItem, app.gallery.x + q.x + 40, q.y + 60, Qt.RightButton); wait(250); press("Keep All Copies"); wait(150)
        const left = lib.shownSpare; check(left < 8 && lib.count === 13, "or all of them: " + left)
        lib.scope = "folder:" + phone; wait(300); check(line.visible && lib.folderCopies === left, "the folder tells of them"); shot("copies-line")
        const top = lib.rect(0).y, mode = lib.group
        lib.group = "folder"; wait(300); check(line.visible && line.y + line.height / 2 === lib.heading(0).pos + 10 && line.y + 31 <= lib.rect(0).y + 1, "it is on the line of the title: " + line.y + " " + lib.heading(0).pos + " " + lib.rect(0).y); shot("copies-title")
        app.width = 760; wait(300); check(line.x > 160 && line.x + line.width <= app.gallery.width, "also in a small window: " + line.x); shot("copies-title-small"); app.width = 1280
        lib.group = mode; wait(200); check(lib.rect(0).y === top, "and alone again")
        press("Show", app.contentItem); wait(300); check(lib.copiesFolder === phone && lib.count === 13, "Show goes there")
        press("Move Copies to Trash…", app.contentItem); wait(300); shot("copies-ask"); check(lib.total === total, "it asks first"); press("Move to Trash")
        until("they go", () => lib.total === total - left); wait(300); shot("copies-gone"); check(lib.canUndo && lib.count === 13 - left - (5 - 1), "only what stays whole is left: " + lib.count)
        lib.undo(); until("and come back", () => lib.total === total)
        until("the search is over", () => !lib.copySearch)
        lib.scope = "folder:" + phone; wait(200); press("Hide for This Folder", app.contentItem); check(!line.visible && lib.folderCopies === 0, "the line can be hidden")
        lib.scope = "folder:" + lib.roots[0]; wait(200); check(line.visible && lib.folderCopies > 0 && lib.folderCopiesDeep, "other folders still tell"); shot("copies-deep")
        lib.findCopies(""); wait(300); const go = lib.shownSpare; lib.selectAll(); wait(100); check(!bar.visible, "a selection has its own bar"); lib.trash(-1)
        until("of a whole selection one of each stays", () => lib.total === total - 8); lib.undo(); until("and back", () => lib.total === total)
    }
}
