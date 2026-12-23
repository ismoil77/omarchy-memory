import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "kit" as Kit
import "Model.js" as Model
import "kit/I18n.js" as I18n

// Memory widget. The bar shows free/used/percent and turns yellow or red when
// memory gets tight; the popup shows the last 10 minutes, what RAM is made of,
// pressure and swap against systemd-oomd's own kill lines, zram, the cache
// (and a button to give it back), and the apps holding the most memory: open
// one to see what is inside it, stop it in two clicks.
//
// Cost while closed: a few kernel files re-read every `interval` seconds, no
// process stays (a warning runs apps.py once, for the names; "watch" is one
// short look at the apps every 5 minutes, off with `watch: false`). While open: apps.py every 3 s, breakdown.sh for an
// opened row every 9 s.
//
//   left click   - open/close the popup
//   right click  - cycle the bar label (free -> used -> percent -> icon)
//   middle click - open btop
//   popup keys   - r refresh, m bar label, b btop, + / - more or fewer apps, Esc
Panel {
  id: root
  moduleName: "ismoil.memory"
  ipcTarget: "ismoil.memory"
  // manageIpc: false so this panel declares its own IpcHandler and can add
  // refresh/cycleDisplay to the standard set.
  manageIpc: false

  readonly property var cfg: Model.config({ language: setting("language", "auto"), locale: Qt.locale().name })
  readonly property string display: String(setting("display", "free"))
  readonly property int pollSeconds: Math.max(2, Number(setting("interval", 3)) || 3)
  readonly property bool notifyOn: setting("notify", true) !== false
  readonly property var countOptions: [5, 10, 15]
  readonly property int topCount: Math.max(1, Math.min(20, Number(setting("topProcesses", 10)) || 10))
  // The list always asks for the most rows a preset can show and cuts it here,
  // so 5 / 10 / 15 switch at once, without waiting for the next look.
  readonly property int appsFetched: Math.max(topCount, countOptions[countOptions.length - 1])
  // 10 minutes of history at the poll interval.
  readonly property int historySize: Math.max(30, Math.round(600 / pollSeconds))

  readonly property bool vertical: bar ? bar.vertical : false
  readonly property bool showText: display !== "icon" && !vertical
  readonly property string icon: "󰍛"

  function tr(key, params) { return Model.tr(cfg, key, params) }

  // The version for the signature, from the manifest so it never drifts.
  FileView { id: manifestFile; path: root.localPath(Qt.resolvedUrl("manifest.json")); blockLoading: true }
  readonly property string version: { try { return JSON.parse(manifestFile.text()).version || "" } catch (e) { return "" } }
  function kb(n) { return Model.formatKb(cfg, n) }
  // file:///a%20b/x.sh -> /a b/x.sh
  function localPath(url) { return decodeURIComponent(String(url).replace(/^file:\/\//, "")) }

  readonly property string appsScript: localPath(Qt.resolvedUrl("apps.py"))
  readonly property string killScript: localPath(Qt.resolvedUrl("kill_group.py"))
  readonly property string breakdownScript: localPath(Qt.resolvedUrl("breakdown.sh"))

  // The user's app.slice: its pressure is the number systemd-oomd watches.
  readonly property string uid: (String(Quickshell.env("XDG_RUNTIME_DIR") || "").match(/\/run\/user\/(\d+)/) || [])[1] || ""
  readonly property string appSlice: uid ? "/sys/fs/cgroup/user.slice/user-" + uid + ".slice/user@" + uid + ".service/app.slice" : ""

  // ---------- state ----------
  property var mem: Model.summarize({})
  property var pressure: null
  property var oom: null
  property var zram: null
  property var swaps: []
  property var vmstat: null
  property real vmstatAt: 0
  property var rate: ({ inKb: 0, outKb: 0 })
  // Set after each reading from the last one (see Model.verdict: no blinking on a line).
  property var mood: Model.verdict(mem, pressure, oom)
  readonly property string kitLevel: Model.kitLevel(mood.level)
  property var memHistory: []
  property var pressureHistory: []

  property var apps: []
  // Swap is the problem now: the list is asked for by swap. `appsBySwap` is
  // what the rows on screen are sorted by.
  readonly property bool wantSwap: mood.why === "whySwap"
  property bool appsBySwap: false
  property bool appsHovered: false
  // Rows do not change places under the pointer, while one is open or a stop waits for a click.
  readonly property bool appsFrozen: appsHovered || expanded !== "" || Object.keys(killStates).length > 0
  // Installed apps as plain objects, for names and icons: built with the
  // popup (not at shell start), rebuilt when they change.
  readonly property var desktopApps: panel.loadedContent ? readDesktopApps() : []
  function readDesktopApps() {
    return Array.prototype.map.call(DesktopEntries.applications.values, function(e) {
      return { id: e.id, name: e.name, icon: e.icon, wmClass: e.startupClass, exec: e.command && e.command.length ? e.command[0] : "", cmd: e.command ? e.command.join(" ") : "" }
    })
  }
  // name -> entry, so a row is matched once, not at every reading.
  readonly property var entryCache: { desktopApps; return ({}) }
  function entryFor(name) {
    var c = entryCache
    if (!(name in c)) c[name] = Model.matchApp(name, desktopApps)
    return c[name]
  }
  // { at: ms, rss: { name: kB } }, oldest first, for "growing".
  property var snapshots: []
  // Kill progress per row name: { phase, at, signal?, signalled?, denied?, owners? }
  // phases: armed -> sending -> sent -> (gone | stuck -> sending KILL), or denied/partial;
  // "failed" when the script gave no answer, "gone" when nothing by that name was running.
  property var killStates: ({})
  property string killing: ""
  readonly property var phaseTtl: ({ armed: 8000, sending: 5000, gone: 3000, failed: 6000, denied: 6000, partial: 6000, stuck: 10000 })
  // Row opened to show what is inside it; "" = none.
  property string expanded: ""
  property var breakdown: []
  property string subArmed: ""
  // The processes of the inner line as it was when × was pressed: a refresh
  // between the two clicks must not change what Stop acts on.
  property var subArmedIds: []

  // "Free it now": "" | "freeing" | "done"; freedKb is what it gave back.
  property string freeState: ""
  property real freeBefore: 0
  property real freedKb: 0

  property int dangerStreak: 0

  readonly property real pressureLimit: (oom ? oom.pressureLimit : 0.6) * 100

  // ---------- look ----------
  Kit.ThemePalette { id: themePalette }
  Kit.Look {
    id: skin
    textSize: String(root.setting("textSize", "Normal"))
    animations: root.setting("animations", true) !== false
    fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
    themeColors: themePalette.colors
  }
  // The bar tints with the theme's own yellow/red, not the popup-adjusted ones.
  readonly property color levelBase: mood.level === "danger" ? skin.themed("red", Commons.Color.urgent)
                                   : mood.level === "tight" ? skin.themed("yellow", "#d0a215") : Commons.Color.accent

  TextMetrics { id: sizeMetrics; font.family: skin.fontFamily; font.pixelSize: skin.small; text: "00,0 " + root.tr("unitGB") }

  // ---------- the kernel's files: re-read in place, no process ----------
  FileView { id: meminfoFile; path: "/proc/meminfo"; blockLoading: true }
  FileView {
    id: pressureFile
    path: root.appSlice ? root.appSlice + "/memory.pressure" : "/proc/pressure/memory"
    blockLoading: true
    // No cgroup v2 user slice: the whole system's pressure.
    onLoadFailed: if (path !== "/proc/pressure/memory") path = "/proc/pressure/memory"
  }
  FileView { id: swapsFile; path: "/proc/swaps"; blockLoading: true }
  FileView { id: vmstatFile; path: "/proc/vmstat"; blockLoading: true }
  FileView {
    id: zramFile
    readonly property var dev: root.swaps.filter(function(s) { return s.kind === "zram" })[0]
    path: dev ? "/sys/block/" + dev.name.replace(/.*\//, "") + "/mm_stat" : ""
    blockLoading: true
  }

  // `tick`: the regular reading. Extra ones (opening, a key, IPC) refresh the
  // numbers but add no point to the 10-minute chart and no step to the warning.
  function poll(tick) {
    meminfoFile.reload()
    pressureFile.reload()
    if (opened) {
      swapsFile.reload()
      swaps = Model.parseSwaps(swapsFile.text())
      if (zramFile.path !== "") {
        zramFile.reload()
        zram = Model.parseZram(zramFile.text())
      } else {
        zram = null
      }
      // A rate over less than a second (two polls in a row) would divide by
      // almost nothing: keep the last rate and the older baseline instead.
      var now = Date.now()
      if (now - vmstatAt >= 1000) {
        vmstatFile.reload()
        var v = Model.parseVmstat(vmstatFile.text())
        rate = vmstat && now - vmstatAt < 30000 ? Model.swapRate(vmstat, v, (now - vmstatAt) / 1000) : { inKb: 0, outKb: 0 }
        vmstat = v
        vmstatAt = now
      }
    }
    var next = Model.summarize(Model.parseMeminfo(meminfoFile.text()), opened ? zram : null)
    // Keep the last good reading if a poll returns nothing.
    if (next.ready) mem = next
    pressure = Model.parsePressure(pressureFile.text())
    mood = Model.verdict(mem, pressure, oom, mood)
    if (tick) {
      memHistory = Model.pushHistory(memHistory, mem.usedFraction, historySize)
      pressureHistory = Model.pushHistory(pressureHistory, pressure ? Math.min(1, pressure.full / pressureLimit) : 0, historySize)
      checkNotify()
    }
    if (freeState === "freeing" && !reclaimProc.running) finishFree()
  }

  // A warning after two danger readings in a row, at most every 10 minutes
  // for the whole desktop: every bar (one per monitor) sees the same danger,
  // and a lock folder lets only one of them speak.
  function checkNotify() {
    dangerStreak = mood.level === "danger" ? dangerStreak + 1 : 0
    if (!notifyOn || dangerStreak !== 2 || notifyProc.running || heaviestProc.running) return
    // Who holds the most, for the text. Short of memory python may take long
    // to start: after 3 seconds the warning goes out without names.
    heaviestProc.why = mood.why
    heaviestProc.command = ["timeout", "3", "python3", "-I", appsScript, "6"].concat(wantSwap ? ["swap"] : [])
    heaviestProc.running = true
  }

  function warn(why, raw) {
    var bySwap = Model.sortedBySwap(raw)
    var entries = readDesktopApps()
    var names = Model.heaviest(cfg, Model.parseApps(raw), bySwap, function(name) {
      var e = Model.matchApp(name, entries)
      return e && e.name ? e.name : name
    })
    var body = tr("notifyBody", { why: tr(why) }) + (names === "" ? "" : "\n" + tr(bySwap ? "notifyTopSwap" : "notifyTop", { apps: names }))
    notifyProc.command = ["sh", "-c",
      'd="${XDG_RUNTIME_DIR:-/tmp}/ismoil-memory-warned"; find "$d" -maxdepth 0 -mmin +10 -exec rmdir {} \\; 2>/dev/null; ' +
      'mkdir "$d" 2>/dev/null || exit 0; exec notify-send -u critical -a "$1" -i dialog-warning -- "$2" "$3"',
      "sh", tr("title"), tr("notifyTitle"), body.replace(/&/g, "&amp;").replace(/</g, "&lt;")]
    notifyProc.running = true
  }

  Process { id: notifyProc }

  Process {
    id: heaviestProc
    property string why: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.warn(heaviestProc.why, text) }
  }

  // systemd-oomd's kill lines, once: they change only when its config does.
  Process {
    id: oomProc
    command: ["oomctl"]
    running: true
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.oom = Model.parseOomctl(text) }
  }

  // ---------- apps (popup only) ----------
  function refreshApps() {
    if (!appsProc.running) {
      appsProc.command = ["python3", "-I", appsScript, String(appsFetched)].concat(wantSwap ? ["swap"] : [])
      appsProc.running = true
    }
  }

  function applyApps(raw) {
    var next = Model.parseApps(raw)
    if (next === null || (next.length === 0 && apps.length > 0)) return
    // The opened app has exited (or left the list): nothing to look into any more.
    if (expanded !== "" && !next.some(function(a) { return a.name === expanded })) {
      expanded = ""
      breakdown = []
      subArmed = ""
    }
    appsBySwap = Model.sortedBySwap(raw)
    apps = appsFrozen ? Model.keepOrder(apps, next) : next
    var now = Date.now()
    var map = {}
    for (var i = 0; i < next.length; i++) map[next[i].name] = next[i].rssKb
    snapshots = snapshots.filter(function(s) { return now - s.at < 180000 }).concat([{ at: now, rss: map }])
    pruneKillStates()
  }

  Process {
    id: appsProc
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.applyApps(text) }
  }

  // Sudden growths of the last 12 hours: one short look every 5 minutes,
  // shared by all bars. While the popup is open the list stays as it opened.
  readonly property bool watchOn: setting("watch", true) !== false
  property var watched: null
  Process {
    id: watchProc
    command: ["python3", "-I", root.appsScript, "watch"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.watched = Model.parseWatch(text) || root.watched }
  }
  Timer {
    interval: 300000
    running: root.watchOn && !root.opened
    repeat: true
    triggeredOnStart: true
    onTriggered: watchProc.running = true
  }

  // ---------- advice: what sits quiet and can be closed ----------
  readonly property var ignored: Model.names(setting("ignored", ""))
  readonly property var advice: watchOn ? Model.advice(watched, ignored, entryFor) : []
  // The one advice in hand: { key, phase: "armed" | "closing" | "stuck", ids }. The ids are
  // those shown when the button was pressed, whatever a later look finds.
  property var advised: null

  function armAdvice(a) { advised = { key: a.key, phase: "armed", ids: a.ids } }

  function closeAdvised(a) {
    if (adviceProc.running || !advised || advised.key !== a.key || advised.phase !== "armed") return
    advised = { key: a.key, phase: "closing", ids: advised.ids }
    adviceProc.command = ["python3", killScript, a.run, "TERM"].concat(advised.ids)
    adviceProc.running = true
  }

  function neverAdvise(name) {
    advised = null
    if (ignored.indexOf(name) < 0) saveSettings({ ignored: ignored.concat([name]).join(", ") })
  }

  Process { id: adviceProc; onExited: adviceCheck.restart() }

  // Time to leave politely, then one more look: gone means it is no longer in the list.
  Timer {
    id: adviceCheck
    interval: 3000
    onTriggered: {
      if (root.advised && root.advised.phase === "closing") root.advised = Object.assign({}, root.advised, { phase: "stuck" })
      watchProc.running = true
      root.refreshApps()
    }
  }

  function refreshBreakdown() {
    if (expanded === "" || breakdownProc.running) return
    breakdownProc.command = ["sh", breakdownScript, expanded]
    breakdownProc.running = true
  }

  function toggleExpanded(name) {
    expanded = expanded === name ? "" : name
    breakdown = []
    subArmed = ""
    refreshBreakdown()
  }

  function applyBreakdown(raw) {
    var next = Model.parseBreakdown(raw)
    // Drop an answer for a row that was closed or swapped while it ran.
    if (next.length > 0 && breakdownProc.command[2] === expanded) breakdown = next
  }

  Process {
    id: breakdownProc
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.applyBreakdown(text) }
  }

  // ---------- stopping ----------
  function setKillState(name, s) {
    var next = Object.assign({}, killStates)
    if (s) next[name] = Object.assign({ at: Date.now() }, s)
    else delete next[name]
    killStates = next
  }

  // × arms the row, Stop sends SIGTERM, Force (after SIGTERM was ignored)
  // sends SIGKILL. Which processes may be signalled is left to the kernel.
  // The state carries `ids`, the processes (PID:START) the action is about:
  // those listed in the row when × was pressed, then those Stop signalled.
  // The list refreshes under the popup; nothing here goes by the row's name.
  function armKill(name, ids) { setKillState(name, { phase: "armed", ids: ids }) }
  function cancelKill(name) { setKillState(name, null) }

  // Esc first drops a pending confirm, then closes the popup.
  function escapePressed() {
    if (advised && advised.phase === "armed") { advised = null; return }
    if (subArmed !== "") { subArmed = ""; return }
    var next = {}
    var dropped = false
    for (var name in killStates) {
      if (killStates[name].phase === "armed") dropped = true
      else next[name] = killStates[name]
    }
    if (dropped) killStates = next
    else close()
  }

  function sendSignal(name, sig) {
    var ids = killStates[name] ? killStates[name].ids : null
    if (killProc.running || !ids || ids.length === 0) return
    setKillState(name, { phase: "sending", signal: sig, ids: ids })
    killing = name
    killProc.command = ["python3", killScript, name, sig].concat(ids)
    killProc.running = true
  }

  function applyKill(raw) {
    var r = Model.parseKillResult(raw)
    if (!r) {
      if (killing !== "") setKillState(killing, { phase: "failed" })
      return
    }
    var sig = killStates[r.name] ? killStates[r.name].signal : "TERM"
    if (r.denied > 0 && r.signalled === 0) setKillState(r.name, { phase: "denied", owners: r.owners })
    else if (r.denied > 0) setKillState(r.name, { phase: "partial", signalled: r.signalled, denied: r.denied, owners: r.owners })
    else if (r.signalled > 0) setKillState(r.name, { phase: "sent", signal: sig, ids: r.ids })
    else setKillState(r.name, { phase: "gone" })
    refreshApps()
  }

  function pruneKillStates() {
    var now = Date.now()
    var listed = {}
    for (var i = 0; i < apps.length; i++) listed[apps[i].name] = true
    var next = {}
    var changed = false
    for (var name in killStates) {
      var s = killStates[name]
      var age = now - s.at
      var keep = s
      // "sending" that outlives its TTL means the script never answered.
      if (s.phase === "sending" && age > phaseTtl.sending) keep = { phase: "failed", at: now }
      else if (s.phase !== "sent" && phaseTtl[s.phase] !== undefined && age > phaseTtl[s.phase]) keep = null
      else if (s.phase === "sent" && !listed[name]) keep = null
      else if (s.phase === "sent" && age > 3000)
        keep = s.signal === "TERM" ? Object.assign({}, s, { phase: "stuck" }) : null
      if (keep !== s) changed = true
      if (keep) next[name] = keep
    }
    if (changed) killStates = next
  }

  // Stops the processes captured when the inner line was armed (subArmedIds).
  function stopArmedLine() {
    var ids = subArmedIds
    subArmed = ""
    subArmedIds = []
    if (subKillProc.running || expanded === "" || ids.length === 0) return
    subKillProc.command = ["python3", killScript, expanded, "TERM"].concat(ids)
    subKillProc.running = true
  }

  Process {
    id: subKillProc
    onExited: { root.refreshApps(); root.refreshBreakdown() }
  }

  Process {
    id: killProc
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.applyKill(text) }
  }

  // ---------- giving the cache back ----------
  // memory.reclaim with swappiness=0 drops file cache only: nothing is pushed
  // to swap, nothing is killed, and the file is the user's own (no root).
  function freeCache() {
    if (reclaimProc.running || !appSlice) return
    freeState = "freeing"
    freeBefore = mem.freeKb
    var mb = Math.max(64, Math.round(mem.cacheKb / 1024))
    reclaimProc.command = ["sh", "-c", "printf '%sM swappiness=0' \"$1\" > \"$2\"", "sh", String(mb), appSlice + "/memory.reclaim"]
    reclaimProc.running = true
  }

  function finishFree() {
    freedKb = Math.max(0, mem.freeKb - freeBefore)
    freeState = "done"
    freeReset.restart()
  }

  // The kernel answers "try again" when it gave back less than asked: that is fine.
  Process {
    id: reclaimProc
    onExited: root.poll()
  }

  Timer { id: freeReset; interval: 8000; onTriggered: root.freeState = "" }

  // ---------- timers ----------
  Timer {
    interval: root.pollSeconds * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.poll(true)
  }

  Timer {
    interval: 3000
    running: root.opened
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refreshApps()
  }

  Timer {
    interval: 9000
    running: root.opened && root.expanded !== ""
    repeat: true
    onTriggered: root.refreshBreakdown()
  }

  onOpenedChanged: {
    if (opened) {
      poll()
      // What was quiet five minutes ago may be in use by now.
      if (watchOn) watchProc.running = true
    } else {
      expanded = ""
      breakdown = []
      subArmed = ""
      advised = null
    }
  }

  // ---------- settings from the popup ----------
  function saveSettings(change) {
    settings = Object.assign({}, settings, change)
    if (bar && bar.shell && typeof bar.shell.updateEntryInline === "function")
      bar.shell.updateEntryInline(moduleName, settings)
  }

  function cycleDisplay() { saveSettings({ display: Model.nextMode(display) }) }

  function setTopCount(n) {
    saveSettings({ topProcesses: Math.max(1, Math.min(20, Number(n) || 10)) })
  }

  // +/- keys walk the 5/10/15 presets.
  function stepTopCount(delta) {
    var next = Model.stepPreset(countOptions, topCount, delta)
    if (next !== topCount) setTopCount(next)
  }

  function openMonitor() {
    close()
    if (bar) bar.run("omarchy-launch-or-focus-tui btop")
  }

  IpcHandler {
    target: "ismoil.memory"

    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): void { root.poll(); root.refreshApps() }
    function cycleDisplay(): void { root.cycleDisplay() }
  }

  // ---------- bar ----------
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight


  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // Omarchy 4.5: `text` is a single icon glyph; the number goes in `labelText`.
    text: root.icon
    // Exactly the text: Omarchy 4.6+ sizes the slot by the label itself.
    labelText: root.showText ? Model.barLabel(root.display, root.mem) : ""
    active: root.mood.level !== "calm"
    activeColor: root.levelBase
    // Omarchy 4.6+ adds the label's width itself.
    slotSize: Style.bar.iconSlot
    tooltipText: root.opened ? "" : Model.tooltip(root.cfg, root.mem, root.mood)
    onPressed: function(b) {
      if (b === Qt.RightButton) root.cycleDisplay()
      else if (b === Qt.MiddleButton) root.openMonitor()
      else root.toggle()
    }
  }

  // ---------- popup ----------
  // The popup hangs from the button's place at the moment it opened (see
  // kit/PopupAnchor.qml): the shell re-centres it whenever its anchor moves.
  Kit.PopupAnchor { id: popupAnchor; target: button; open: root.opened }


  KeyboardPanel {
    id: panel
    // Frozen while open: the shell centres the popup on its anchor's live place and
    // width, which change with this label and with the neighbours on the bar.
    // Always the frozen anchor: while the popup fades out on close it must not
    // follow the button either. It is set again each time the popup opens.
    anchorItem: popupAnchor
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(skin.popupWidthWide)
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight + skin.bottomPad)

    // Built the first time the popup opens, not at shell start on every monitor.
    content: Component {
      PanelKeyCatcher {
        id: keyCatcher
        anchors.fill: parent
        implicitHeight: column.implicitHeight
        onActivateRequested: root.openMonitor()
        onCloseRequested: root.escapePressed()
        onTabRequested: function(direction) { root.switchPanel(direction) }
        onTextKey: function(t) {
          t = I18n.latinKey(t)
          if (t === "r") { root.poll(); root.refreshApps() }
          else if (t === "m") root.cycleDisplay()
          else if (t === "b") root.openMonitor()
          else if (t === "+" || t === "=") root.stepTopCount(1)
          else if (t === "-") root.stepTopCount(-1)
        }

        // Many apps or large text can outgrow the screen: it scrolls.
        Flickable {
          id: scroller
          // Reopen at the top, not where it was scrolled to last time.
          Connections {
            target: root
            function onOpenedChanged() { if (!root.opened) scroller.contentY = 0 }
          }
          anchors.fill: parent
          contentWidth: width
          contentHeight: column.implicitHeight + skin.bottomPad
          interactive: contentHeight > height
          boundsBehavior: Flickable.StopAtBounds
          clip: true

          Column {
            id: column
            width: scroller.width
            spacing: Style.space(12)

            Kit.Header {
              width: parent.width
              look: skin
              glyph: root.icon
              name: root.tr("title")
              // The big figure is what the switch beside the name picks.
              value: Model.headerValue(root.cfg, root.display, root.mem)
              say: Model.headerSay(root.cfg, root.display, root.mem, root.mood.why)
              sayColor: root.mood.level === "calm" ? skin.dim : skin.levelText(root.kitLevel)
              chip: root.mem.ready ? root.tr(root.mood.level) : ""
              tone: skin.levelFill(root.kitLevel)
              toneText: skin.levelText(root.kitLevel)

              // What the bar shows, right after the NAME: no row of its own.
              // The icon stays on right click and the `m` key.
              nameSide: Kit.Segmented {
                id: barSwitch
                look: skin
                current: root.display
                options: Model.SWITCH_MODES.map(function(m) { return { key: m, text: Model.barLabel(m, root.mem), sample: m === "percent" ? "00%" : "00.0G" } })
                onPicked: function(key) { if (key !== root.display) root.saveSettings({ display: key }) }
              }
            }

            // ---------- Advice: what sits quiet, one button each ----------
            Kit.Section {
              id: adviceCard
              visible: root.watchOn && root.watched !== null
              width: parent.width
              look: skin
              caption: root.tr("sectionAdvice")
              hint: root.advice.length > 1 ? root.tr("adviceTotal", { n: root.kb(Model.adviceKb(root.advice)) }) : ""
              spacing: Style.space(6)

              Text {
                visible: root.advice.length === 0
                width: parent.width
                textFormat: Text.PlainText
                text: root.watched && Date.now() / 1000 - root.watched.since < 3900 ? root.tr("adviceNoneYet") : root.tr("adviceNone")
                color: skin.dim
                font.family: skin.fontFamily
                font.pixelSize: skin.small
                elide: Text.ElideRight
              }

              Repeater {
                model: root.advice

                delegate: Item {
                  id: tip
                  required property var modelData
                  readonly property string phase: root.advised && root.advised.key === modelData.key ? root.advised.phase : ""
                  readonly property bool server: modelData.kind === "server"
                  readonly property var entry: server ? null : root.entryFor(modelData.name)
                  width: adviceCard.width - adviceCard.padding * 2
                  // Two lines of text and the buttons: the same height in every phase.
                  implicitHeight: Math.max(tipIcon.height, tipText.implicitHeight, closeButton.implicitHeight) + Style.space(6)

                  Kit.AppIcon {
                    id: tipIcon
                    look: skin
                    size: Math.round(skin.small * 2.6)
                    name: tip.modelData.title
                    source: tip.server ? "" : Quickshell.iconPath(tip.entry && tip.entry.icon ? tip.entry.icon : tip.modelData.name, true)
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  Column {
                    id: tipText
                    anchors.left: tipIcon.right
                    anchors.leftMargin: Style.space(10)
                    anchors.right: tipButtons.left
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter

                    Text {
                      width: parent.width
                      textFormat: Text.PlainText
                      text: Model.adviceTitle(root.cfg, tip.modelData)
                      color: skin.ink
                      font.family: skin.fontFamily
                      font.pixelSize: skin.body
                      font.bold: true
                      elide: tip.server ? Text.ElideMiddle : Text.ElideRight  // copies of a project differ at the end
                    }
                    Text {
                      width: parent.width
                      textFormat: Text.PlainText
                      text: tip.phase === "armed" ? root.tr(tip.modelData.kind === "tabs" ? "adviceSureTabs" : tip.server ? "adviceSureServer" : "adviceSureApp")
                          : tip.phase === "closing" ? root.tr("adviceClosing")
                          : tip.phase === "stuck" ? root.tr("adviceStuck")
                          : Model.adviceText(root.cfg, tip.modelData, Date.now() / 1000)
                      color: tip.phase === "armed" || tip.phase === "stuck" ? skin.warnText : skin.dim
                      font.family: skin.fontFamily
                      font.pixelSize: skin.small
                      font.features: { "tnum": 1 }
                      elide: Text.ElideRight
                    }
                  }

                  Row {
                    id: tipButtons
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(6)

                    Kit.ActionButton {
                      visible: tip.phase === "" || tip.phase === "stuck"
                      look: skin
                      compact: true
                      text: root.tr("adviceNever")
                      onClicked: root.neverAdvise(tip.modelData.name)
                    }
                    Kit.ActionButton {
                      visible: tip.phase === "armed"
                      look: skin
                      compact: true
                      text: root.tr("cancel")
                      onClicked: root.advised = null
                    }
                    Kit.ActionButton {
                      id: closeButton
                      visible: tip.phase !== "closing"
                      look: skin
                      compact: true
                      primary: tip.phase !== "armed"
                      danger: tip.phase === "armed"
                      sizeSamples: [root.tr("adviceClose"), root.tr("adviceUnload")]
                      text: root.tr(tip.modelData.kind === "tabs" ? "adviceUnload" : "adviceClose")
                      onClicked: tip.phase === "armed" ? root.closeAdvised(tip.modelData) : root.armAdvice(tip.modelData)
                    }
                  }
                }
              }
            }

            // ---------- Last 10 minutes, and what RAM is made of now ----------
            Kit.Section {
              width: parent.width
              look: skin
              caption: root.tr("chartCaption")
              spacing: Style.space(10)

            Kit.AreaChart {
              width: parent.width
              look: skin
              live: root.opened
              capacity: root.historySize
              leftLabel: root.tr("chartAgo")
              rightLabel: root.tr("chartNow")
              series: [
                { values: root.memHistory, color: skin.accentFill, fill: true, label: root.tr("chartMemory") },
                { values: root.pressureHistory, color: skin.bad, dashed: true, label: root.tr("chartPressure") }
              ]
            }

            // ---------- What RAM is made of ----------
            Kit.SegmentBar {
              width: parent.width
              look: skin
              segments: [
                { value: root.mem.programsKb, color: skin.accentFill, label: root.tr("partPrograms"), text: Model.shortKb(root.mem.programsKb) },
                { value: root.mem.cacheKb, color: skin.hue("cyan"), label: root.tr("partCache"), text: Model.shortKb(root.mem.cacheKb) },
                { value: root.mem.zramKb, color: skin.hue("magenta"), label: root.tr("partZram"), text: Model.shortKb(root.mem.zramKb) },
                { value: root.mem.freeKb, color: skin.track, label: root.tr("partFree"), text: Model.shortKb(root.mem.freeKb) }
              ].filter(function(s) { return s.value > 0 })
            }

            Kit.InfoPair {
              visible: root.zram !== null && root.zram.origKb > 0
              look: skin
              label: root.tr("tileZram") + (root.zram ? " · " + root.tr("tileZramDetail", { orig: root.kb(root.zram.origKb), used: root.kb(root.zram.usedKb) }) : "")
              value: Model.ratioText(root.cfg, root.zram)
            }
            }

            // ---------- Pressure · swap (the cache and zram are in the card above) ----------
            Kit.TileRow {
              width: parent.width

              Kit.Tile {
                look: skin
                caption: root.tr("tilePressure")
                value: root.pressure ? Model.pressureText(root.pressure.full) : "—"
                fraction: root.pressure ? Math.min(1, root.pressure.full / (root.pressureLimit * 1.25)) : 0
                mark: 0.8
                fill: skin.levelFill(root.mood.why === "whyPressure" ? root.kitLevel : "good")
                detail: root.oom ? root.tr("tilePressureKill", { limit: Math.round(root.pressureLimit) + "%", sec: root.oom.durationSec })
                                 : root.tr("tilePressureNoOomd")
              }

              Kit.Tile {
                look: skin
                readonly property var swapText: Model.ofKb(root.cfg, root.mem.swapUsedKb, root.mem.swapTotalKb)
                caption: root.tr("tileSwap")
                // Swap traffic beside the caption: fixed-width figures, so it does not jump.
                aside: root.mem.swapTotalKb > 0 && root.rate.inKb + root.rate.outKb >= 64
                       ? root.tr("tileSwapRate", { in: Model.fixedKb(root.rate.inKb), out: Model.fixedKb(root.rate.outKb) }) : ""
                value: root.mem.swapTotalKb > 0 ? Model.percent(root.mem.swapFraction) : root.tr("noSwap")
                fraction: root.mem.swapTotalKb > 0 ? root.mem.swapFraction : -1
                mark: root.oom ? root.oom.swapLimit : -1
                fill: skin.levelFill(root.mood.why === "whySwap" ? root.kitLevel : "good")
                detail: root.mem.swapTotalKb <= 0 ? ""
                      : (root.oom ? root.tr("tileSwapKill", { used: swapText.used, total: swapText.total, limit: Model.percent(root.oom.swapLimit) })
                                  : root.tr("tileSwapPlain", swapText))

              }

            }

            // ---------- Who grew suddenly ----------
            Kit.Section {
              id: jumpsCard
              visible: root.watchOn && root.watched !== null && root.watched.jumps.length > 0
              width: parent.width
              look: skin
              caption: root.tr("sectionJumps")
              hint: Model.watchHint(root.cfg, root.watched, Date.now() / 1000)
              TextMetrics { id: jumpMetrics; font.family: skin.fontFamily; font.pixelSize: skin.small; text: "000,0 " + root.tr("unitMB") + " → 000,0 " + root.tr("unitGB") }

              Repeater {
                model: root.watched ? root.watched.jumps : []
                delegate: Kit.StatRow {
                  required property var modelData
                  readonly property var entry: root.entryFor(modelData.name)
                  width: jumpsCard.width - jumpsCard.padding * 2
                  look: skin
                  name: entry && entry.name ? entry.name : modelData.name
                  note: Model.clock(modelData.at)
                  cells: [Model.jumpText(root.cfg, modelData)]
                  cellWidths: [jumpMetrics.width]
                }
              }
            }

            // ---------- Apps ----------
            Kit.Section {
              id: appsCard
              width: parent.width
              look: skin
              caption: root.tr(root.appsBySwap ? "sectionAppsSwap" : "sectionApps")
              spacing: Style.space(2)
              trailing: [
                Repeater {
                  model: root.countOptions
                  delegate: Kit.ActionButton {
                    required property var modelData
                    look: skin
                    compact: true
                    text: String(modelData)
                    selected: root.topCount === modelData
                    onClicked: root.setTopCount(modelData)
                  }
                }
              ]

              HoverHandler { onHoveredChanged: root.appsHovered = hovered }

              // The size and the stop button take turns in one slot, as wide and tall as
              // the bigger of the two: hovering a line swaps them and nothing beside moves.
              // stopProbe measures the button; it is never shown.
              readonly property real stopSlotWidth: Math.ceil(Math.max(sizeMetrics.width, stopProbe.implicitWidth))
              readonly property real stopSlotHeight: Math.ceil(Math.max(sizeMetrics.height + Style.space(4), stopProbe.implicitHeight))
              Kit.ActionButton { id: stopProbe; visible: false; look: skin; compact: true; danger: true; iconText: "󰅖"; text: root.tr("stop") }

              Text {
                visible: root.apps.length === 0
                textFormat: Text.PlainText
                text: root.tr("collecting")
                color: skin.dim
                font.family: skin.fontFamily
                font.pixelSize: skin.small
              }

              Repeater {
                model: root.apps.slice(0, root.topCount)

                // Normal:   [icon] Name ×3 ↑            1.9 GB   (hover: ×)
                //                  +1.6 GB in swap
                // Confirm:  [icon] Name ········ [Cancel] [Stop]
                // Result:   [icon] Name ····· status text [Force]
                delegate: Column {
                  id: appRow
                  required property var modelData
                  readonly property bool open: root.expanded === modelData.name
                  // The desktop entry gives a real name and icon.
                  readonly property var entry: root.entryFor(modelData.name)
                  readonly property string title: entry && entry.name ? entry.name : modelData.name
                  width: appsCard.width - appsCard.padding * 2

                  Item {
                    id: appItem
                    readonly property var killState: root.killStates[appRow.modelData.name]
                    readonly property string killPhase: killState ? killState.phase : ""
                    readonly property string killText: Model.killStatus(root.cfg, killState)
                    readonly property bool confirming: killPhase === "armed"
                    readonly property bool refused: killPhase === "denied" || killPhase === "partial" || killPhase === "failed"
                    readonly property bool growing: Model.isGrowing(appRow.modelData.name, appRow.modelData.rssKb, root.snapshots, Date.now())
                    width: parent.width
                    implicitHeight: Math.max(appIcon.height, nameCol.implicitHeight) + Style.space(10)

                    HoverHandler { id: appHover }

                    Rectangle {
                      anchors.fill: parent
                      radius: Math.min(6, skin.radius)
                      color: appItem.confirming || appItem.refused ? Util.alpha(skin.bad, 0.14)
                           : appRow.open ? Util.alpha(skin.ink, 0.07)
                           : Util.alpha(skin.ink, appHover.hovered ? 0.05 : 0)
                      Behavior on color { ColorAnimation { duration: 120 } }
                    }

                    Kit.AppIcon {
                      id: appIcon
                      look: skin
                      size: Math.round(skin.small * 2.6)
                      name: appRow.title
                      source: Quickshell.iconPath(appRow.entry && appRow.entry.icon ? appRow.entry.icon : appRow.modelData.name, true)
                      anchors.left: parent.left
                      anchors.leftMargin: Style.space(4)
                      anchors.verticalCenter: parent.verticalCenter
                    }

                    // One line for every row: the title, then (dimmer) the inner name,
                    // "growing" and swap. Rows keep one height, nothing shifts.
                    Item {
                      id: nameCol
                      anchors.left: appIcon.right
                      anchors.leftMargin: Style.space(10)
                      anchors.right: tail.left
                      anchors.rightMargin: Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter
                      implicitHeight: titleText.implicitHeight

                      Text {
                        id: titleText
                        width: Math.min(implicitWidth, parent.width)
                        textFormat: Text.PlainText
                        text: (appRow.open ? "▾ " : "") + appRow.title
                              + (appRow.modelData.count > 1 ? "  ×" + appRow.modelData.count : "")
                        color: skin.ink
                        font.family: skin.fontFamily
                        font.pixelSize: skin.small
                        font.bold: appRow.open
                        elide: Text.ElideRight
                      }

                      Text {
                        visible: text !== "" && width > Style.space(24)
                        x: titleText.width + Style.space(10)
                        width: parent.width - x
                        anchors.baseline: titleText.baseline
                        textFormat: Text.PlainText
                        text: [appRow.title.toLowerCase() !== appRow.modelData.name.toLowerCase() ? appRow.modelData.name : "",
                               appItem.growing ? root.tr("growing") : "",
                               root.appsBySwap ? root.tr("inRam", { n: root.kb(appRow.modelData.rssKb) })
                               : appRow.modelData.swapKb >= 50 * 1024 ? root.tr("inSwap", { n: root.kb(appRow.modelData.swapKb) }) : ""]
                              .filter(function(t) { return t !== "" }).join(" · ")
                        color: appItem.growing ? skin.warnText : skin.dim
                        font.family: skin.fontFamily
                        font.pixelSize: skin.small
                        elide: Text.ElideRight
                      }
                    }

                    MouseArea {
                      anchors.left: parent.left
                      anchors.right: tail.left
                      anchors.top: parent.top
                      anchors.bottom: parent.bottom
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.toggleExpanded(appRow.modelData.name)
                    }

                    Row {
                      id: tail
                      anchors.right: parent.right
                      anchors.rightMargin: Style.space(4)
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: Style.space(6)

                      // Normal: the size, or the stop button under the pointer.
                      Item {
                        visible: appItem.killPhase === ""
                        width: appsCard.stopSlotWidth
                        height: appsCard.stopSlotHeight

                        Text {
                          anchors.fill: parent
                          visible: !appHover.hovered
                          horizontalAlignment: Text.AlignRight
                          verticalAlignment: Text.AlignVCenter
                          textFormat: Text.PlainText
                          text: root.kb(root.appsBySwap ? appRow.modelData.swapKb : appRow.modelData.rssKb)
                          color: skin.ink
                          font.family: skin.fontFamily
                          font.pixelSize: skin.small
                          font.bold: true
                          font.features: { "tnum": 1 }
                        }

                        Kit.ActionButton {
                          look: skin
                          compact: true
                          danger: true
                          anchors.right: parent.right
                          anchors.verticalCenter: parent.verticalCenter
                          visible: appHover.hovered
                          iconText: "󰅖"
                          text: root.tr("stop")
                          onClicked: root.armKill(appRow.modelData.name, appRow.modelData.ids)
                        }
                      }

                      Kit.ActionButton {
                        look: skin
                        compact: true
                        visible: appItem.confirming
                        text: root.tr("cancel")
                        onClicked: root.cancelKill(appRow.modelData.name)
                      }

                      Kit.ActionButton {
                        look: skin
                        compact: true
                        danger: true
                        visible: appItem.confirming
                        readonly property int n: appItem.killState && appItem.killState.ids ? appItem.killState.ids.length : 0
                        text: n > 1 ? root.tr("stopN", { n: n }) : root.tr("stop")
                        onClicked: root.sendSignal(appRow.modelData.name, "TERM")
                      }

                      Text {
                        visible: appItem.killText !== ""
                        textFormat: Text.PlainText
                        text: appItem.killText
                        color: appItem.refused ? skin.badText : skin.dim
                        font.family: skin.fontFamily
                        font.pixelSize: skin.small
                        anchors.verticalCenter: parent.verticalCenter
                      }

                      Kit.ActionButton {
                        look: skin
                        compact: true
                        danger: true
                        visible: appItem.killPhase === "stuck"
                        text: root.tr("force")
                        onClicked: root.sendSignal(appRow.modelData.name, "KILL")
                      }
                    }
                  }

                  // What is inside the row: Chrome tabs/extensions/GPU, or one line per
                  // script and project folder (node, php, claude ...).
                  Text {
                    visible: appRow.open && root.breakdown.length === 0
                    leftPadding: appIcon.width + Style.space(14)
                    topPadding: Style.space(2)
                    bottomPadding: Style.space(4)
                    textFormat: Text.PlainText
                    text: root.tr("lookingInside")
                    color: skin.dim
                    font.family: skin.fontFamily
                    font.pixelSize: skin.small
                  }

                  Repeater {
                    model: appRow.open ? root.breakdown : []

                    delegate: Item {
                      id: subItem
                      required property var modelData
                      readonly property bool armed: root.subArmed === modelData.name
                      width: appRow.width
                      implicitHeight: appsCard.stopSlotHeight + Style.space(4)

                      HoverHandler { id: subHover }

                      Rectangle {
                        anchors.fill: parent
                        anchors.leftMargin: appIcon.width + Style.space(8)
                        radius: Math.min(4, skin.radius)
                        color: subItem.armed ? Util.alpha(skin.bad, 0.14) : Util.alpha(skin.ink, subHover.hovered ? 0.05 : 0)
                      }

                      // A thin guide line ties the inner lines to their app.
                      Rectangle {
                        x: Style.space(4) + appIcon.width / 2
                        width: 1
                        height: parent.height
                        color: skin.track
                      }

                      Text {
                        anchors.left: parent.left
                        anchors.leftMargin: appIcon.width + Style.space(14)
                        anchors.right: subTail.left
                        anchors.rightMargin: Style.space(8)
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: subItem.modelData.name + (subItem.modelData.count > 1 ? "  ×" + subItem.modelData.count : "")
                        color: skin.ink
                        font.family: skin.fontFamily
                        font.pixelSize: skin.small
                        elide: Text.ElideMiddle
                      }

                      Row {
                        id: subTail
                        anchors.right: parent.right
                        anchors.rightMargin: Style.space(4)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: Style.space(6)

                        Item {
                          visible: !subItem.armed
                          width: appsCard.stopSlotWidth
                          height: appsCard.stopSlotHeight

                          Text {
                            anchors.fill: parent
                            visible: !subHover.hovered
                            horizontalAlignment: Text.AlignRight
                            verticalAlignment: Text.AlignVCenter
                            textFormat: Text.PlainText
                            text: root.kb(subItem.modelData.rssKb)
                            color: skin.dim
                            font.family: skin.fontFamily
                            font.pixelSize: skin.small
                            font.features: { "tnum": 1 }
                          }

                          Kit.ActionButton {
                            look: skin
                            compact: true
                            danger: true
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            visible: subHover.hovered
                            iconText: "󰅖"
                            text: root.tr("stop")
                            onClicked: { root.subArmedIds = subItem.modelData.pids; root.subArmed = subItem.modelData.name }
                          }
                        }

                        Kit.ActionButton {
                          look: skin
                          compact: true
                          visible: subItem.armed
                          text: root.tr("cancel")
                          onClicked: root.subArmed = ""
                        }

                        Kit.ActionButton {
                          look: skin
                          compact: true
                          danger: true
                          visible: subItem.armed
                          text: root.subArmedIds.length > 1 ? root.tr("stopN", { n: root.subArmedIds.length }) : root.tr("stop")
                          onClicked: root.stopArmedLine()
                        }
                      }
                    }
                  }
                }
              }
            }

            // ---------- Actions ----------
            Kit.ActionRow {
              width: parent.width

              Kit.ActionButton {
                visible: root.appSlice !== ""
                enabled: root.freeState === ""
                look: skin
                iconText: "󰃢"
                // What came of it is said on the button itself; its width never changes.
                sizeSamples: [root.tr("freeCache"), root.tr("freeing"), root.tr("freedNone"), root.tr("freed", { n: root.kb(1048576000) })]
                text: root.freeState === "freeing" ? root.tr("freeing")
                    : root.freeState === "done" ? (root.freedKb >= 1024 ? root.tr("freed", { n: root.kb(root.freedKb) }) : root.tr("freedNone"))
                    : root.tr("freeCache")
                primary: true
                onClicked: root.freeCache()
              }
              Kit.ActionButton {
                look: skin
                iconText: "󰆍"
                text: "btop"
                onClicked: root.openMonitor()
              }
            }

            Kit.Signature {
              width: parent.width
              look: skin
              widget: "memory"
              extra: root.oom ? "systemd-oomd" : ""
              version: root.version
            }
          }
        }

        // Content fades out at the edges instead of being cut by them.
        Kit.ScrollFade {
          anchors.fill: scroller
          flick: scroller
        }
      }
    }
  }
}
