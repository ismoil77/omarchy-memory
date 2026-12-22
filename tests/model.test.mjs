import test from "node:test"
import assert from "node:assert/strict"
import { Model as load } from "./loader.mjs"

const M = load()
const GB = 1024 * 1024
// The library runs in a vm context: compare plain copies, not cross-realm objects.
const plain = (x) => JSON.parse(JSON.stringify(x))
const en = M.config({ language: "en" })
const ru = M.config({ language: "ru" })

const MEMINFO = `MemTotal:       16000000 kB
MemFree:         2000000 kB
MemAvailable:    5000000 kB
Buffers:          100000 kB
Cached:          3000000 kB
SwapCached:       200000 kB
Shmem:            500000 kB
SReclaimable:     400000 kB
SwapTotal:      32000000 kB
SwapFree:       24000000 kB
`
const OOMCTL = `Dry Run: no
Swap Used Limit: 90.00%
Default Memory Pressure Limit: 60.00%
Default Memory Pressure Duration: 30s
System Context:
Swap Monitored CGroups:
	Path: /user.slice/user-1000.slice/user@1000.service/app.slice
		Swap Usage: 0B
Memory Pressure Monitored CGroups:
	Path: /user.slice/user-1000.slice/user@1000.service/app.slice
		Memory Pressure Limit: 50.00%
		Memory Pressure Duration: 20s
		Pressure: Avg10: 0.00, Avg60: 0.20, Avg300: 0.48, Total: 5min 1s
`

test("parseMeminfo reads /proc/meminfo as kB", () => {
  const m = M.parseMeminfo(MEMINFO + "Hugepagesize:       2048 kB\nHugePages_Total:       0\n")
  assert.equal(m.MemTotal, 16000000)
  assert.equal(m.Shmem, 500000)
  assert.equal(m.HugePages_Total, 0)
  assert.deepEqual(plain(M.parseMeminfo("")), {})
})

test("summarize: the split adds up to total, used follows MemAvailable", () => {
  const zram = { origKb: 7 * GB, comprKb: 2 * GB, usedKb: 2.2 * GB }
  const s = M.summarize(M.parseMeminfo(MEMINFO), zram)
  assert.equal(s.ready, true)
  assert.equal(s.usedKb, 11000000)
  assert.equal(s.cacheKb, 3000000)                 // Cached + Buffers + SReclaimable - Shmem
  assert.equal(s.programsKb + s.cacheKb + s.zramKb + s.freeKb, s.totalKb)
  assert.equal(s.swapFraction, 0.25)
  // Without zram, its share stays with programs.
  const n = M.summarize(M.parseMeminfo(MEMINFO), null)
  assert.equal(n.zramKb, 0)
  assert.equal(n.programsKb, 16000000 - 2000000 - 3000000)
  assert.equal(M.summarize({}).ready, false)
})

test("pressure, zram, swaps and vmstat files", () => {
  const p = M.parsePressure("some avg10=1.50 avg60=0.22 avg300=0.49 total=1\nfull avg10=0.75 avg60=0 avg300=0 total=2\n")
  assert.deepEqual(plain(p), { some: 1.5, full: 0.75 })
  assert.equal(M.parsePressure("garbage"), null)
  const z = M.parseZram("7015002112 2083287587 2162610176 0 2214592512 1 2 3 4\n")
  assert.equal(Math.round(z.usedKb), 2111924)
  assert.equal(M.parseZram(""), null)
  const swaps = M.parseSwaps("Filename\tType\tSize\tUsed\tPriority\n/swap/swapfile  file  15983020  140092  0\n/dev/zram0  partition  15977468  7198200  100\n")
  assert.deepEqual(plain(swaps.map(s => s.kind)), ["file", "zram"])
  assert.equal(swaps[1].usedKb, 7198200)
  assert.deepEqual(plain(M.parseVmstat("nr_free 1\npswpin 100\npswpout 250\n")), { pswpin: 100, pswpout: 250 })
})

test("oomctl: the app.slice limit wins over the default", () => {
  const o = M.parseOomctl(OOMCTL)
  assert.deepEqual(plain(o), { swapLimit: 0.9, pressureLimit: 0.5, durationSec: 20 })
  const d = M.parseOomctl("Swap Used Limit: 80.00%\nDefault Memory Pressure Limit: 60.00%\nDefault Memory Pressure Duration: 30s\n")
  assert.deepEqual(plain(d), { swapLimit: 0.8, pressureLimit: 0.6, durationSec: 30 })
  assert.equal(M.parseOomctl("oomctl: command not found"), null)
})

test("swap rate is kB/s from 4 kB pages and never negative", () => {
  const r = M.swapRate({ pswpin: 100, pswpout: 100 }, { pswpin: 600, pswpout: 50 }, 2)
  assert.deepEqual(plain(r), { inKb: 1000, outKb: 0 })
  assert.deepEqual(plain(M.swapRate(null, { pswpin: 1, pswpout: 1 }, 2)), { inKb: 0, outKb: 0 })
  assert.deepEqual(plain(M.swapRate({ pswpin: 1, pswpout: 1 }, { pswpin: 9, pswpout: 9 }, 0)), { inKb: 0, outKb: 0 })
})

test("verdict: pressure and swap against oomd's lines, not used percent", () => {
  const oom = { swapLimit: 0.9, pressureLimit: 0.5, durationSec: 20 }
  const mem = (avail, swapUsed) => M.summarize({ MemTotal: 100, MemAvailable: avail, MemFree: avail, SwapTotal: 100, SwapFree: 100 - swapUsed })
  // 90% used but nothing waits: calm.
  assert.equal(M.verdict(mem(15, 10), { full: 0 }, oom).level, "calm")
  assert.deepEqual(plain(M.verdict(mem(50, 10), { full: 12 }, oom)), { level: "tight", why: "whyPressure" })
  assert.deepEqual(plain(M.verdict(mem(50, 10), { full: 31 }, oom)), { level: "danger", why: "whyPressure" })
  assert.deepEqual(plain(M.verdict(mem(50, 70), { full: 0 }, oom)), { level: "tight", why: "whySwap" })
  assert.deepEqual(plain(M.verdict(mem(50, 86), { full: 0 }, oom)), { level: "danger", why: "whySwap" })
  assert.deepEqual(plain(M.verdict(mem(10, 0), null, null)), { level: "tight", why: "whyRam" })
  assert.deepEqual(plain(M.verdict(mem(3, 0), null, null)), { level: "danger", why: "whyRam" })
  assert.equal(M.verdict(M.summarize({}), null, null).level, "calm")
  assert.equal(M.kitLevel("danger"), "bad")
  assert.equal(M.kitLevel("tight"), "warn")
  assert.equal(M.kitLevel("calm"), "good")
})

test("verdict: a reading on a line does not blink, the level drops a margin below it", () => {
  const oom = { swapLimit: 0.9, pressureLimit: 0.5, durationSec: 20 }
  const mem = (avail, swapUsed) => M.summarize({ MemTotal: 100, MemAvailable: avail, MemFree: avail, SwapTotal: 100, SwapFree: 100 - swapUsed })
  const tight = M.verdict(mem(50, 10), { full: 10 }, oom)                // line: 10%
  assert.equal(tight.level, "tight")
  assert.equal(M.verdict(mem(50, 10), { full: 9 }, oom).level, "calm")    // without the last verdict
  assert.deepEqual(plain(M.verdict(mem(50, 10), { full: 9 }, oom, tight)), { level: "tight", why: "whyPressure" })
  assert.equal(M.verdict(mem(50, 10), { full: 6.9 }, oom, tight).level, "calm")
  // Danger steps down to tight first, then to calm.
  const danger = M.verdict(mem(50, 86), { full: 0 }, oom)                 // swap line: 85%
  assert.equal(M.verdict(mem(50, 84), { full: 0 }, oom, danger).level, "danger")
  const back = M.verdict(mem(50, 81), { full: 0 }, oom, danger)
  assert.deepEqual(plain(back), { level: "tight", why: "whySwap" })
  assert.equal(M.verdict(mem(50, 66), { full: 0 }, oom, back).level, "tight")   // tight line 67.5%
  assert.equal(M.verdict(mem(50, 64), { full: 0 }, oom, back).level, "calm")
  // Free memory: tight below 12%, left at 14%.
  const low = M.verdict(mem(11, 0), null, null)
  assert.equal(M.verdict(mem(13, 0), null, null, low).level, "tight")
  assert.equal(M.verdict(mem(14.5, 0), null, null, low).level, "calm")
  // Going up is never held back.
  assert.equal(M.verdict(mem(50, 10), { full: 31 }, oom, tight).level, "danger")
  assert.equal(M.verdict(mem(50, 10), { full: 0 }, oom, { level: "nonsense" }).level, "calm")
})

test("history keeps the last `cap` values", () => {
  let h = []
  for (let i = 0; i < 5; i++) h = M.pushHistory(h, i, 3)
  assert.deepEqual(plain(h), [2, 3, 4])
})

test("words and sizes in both languages", () => {
  assert.equal(M.formatKb(en, 3.25 * GB), "3.3 GB")
  assert.equal(M.formatKb(ru, 3.25 * GB), "3,3 ГБ")
  assert.equal(M.formatKb(ru, 512 * 1024), "512 МБ")
  assert.equal(M.shortKb(1536 * 1024), "1.5G")
  assert.equal(M.pressureText(0), "0%")
  assert.equal(M.pressureText(0.3), "<1%")
  assert.equal(M.pressureText(12.6), "13%")
  assert.equal(M.ratioText(ru, { origKb: 7, usedKb: 2 }), "3,5×")
  assert.equal(M.ratioText(en, null), "—")
  const mem = M.summarize(M.parseMeminfo(MEMINFO))
  assert.equal(M.barLabel("percent", mem), "69%")
  assert.equal(M.barLabel("icon", mem), "")
  // The header's big figure follows the switch.
  assert.equal(M.headerValue(ru, "percent", mem), "69%")
  assert.equal(M.headerValue(ru, "free", mem), M.formatKb(ru, mem.availKb))
  assert.equal(M.headerValue(ru, "used", mem), M.formatKb(ru, mem.usedKb))
  assert.equal(M.headerValue(ru, "icon", mem), "69%")
  assert.match(M.headerSay(ru, "free", mem, ""), /^доступно из .* · занято 69%$/)
  assert.match(M.headerSay(ru, "used", mem, ""), /^занято из .* · доступно /)
  assert.match(M.headerSay(ru, "percent", mem, "whySwap"), /^swap почти полон · доступно /)
  assert.equal(M.headerSay(ru, "free", { ready: false }, ""), "Читаю…")
  assert.equal(M.nextMode("icon"), "free")
  assert.equal(M.modeLabel(ru, "used"), "Занято")
  assert.match(M.tooltip(ru, mem, { level: "tight", why: "whySwap" }), /тесно: swap почти полон$/)
})

test("apps: parse, growth and a stable order under the pointer", () => {
  const apps = M.parseApps('{"apps":[{"name":"chrome","rss":2048,"swap":10,"count":3,"ids":["7:1","8:2","9","x:1"]},{"name":"bad","rss":0},{"rss":5}]}')
  assert.deepEqual(plain(apps), [{ name: "chrome", rssKb: 2048, swapKb: 10, count: 3, ids: ["7:1", "8:2"] }])
  assert.equal(M.parseApps("nope"), null)
  const now = 1_000_000
  const snaps = [{ at: now - 120000, rss: { a: 100 * 1024 } }, { at: now - 10000, rss: { a: 190 * 1024 } }]
  assert.equal(M.isGrowing("a", 200 * 1024, snaps, now), true)     // +100 MB in 2 min
  assert.equal(M.isGrowing("a", 120 * 1024, snaps, now), false)
  assert.equal(M.isGrowing("b", 900 * 1024, snaps, now), false)
  const prev = [{ name: "a" }, { name: "b" }, { name: "c" }]
  const next = [{ name: "c", rssKb: 3 }, { name: "d", rssKb: 2 }, { name: "a", rssKb: 1 }]
  assert.deepEqual(plain(M.keepOrder(prev, next).map(r => r.name)), ["a", "c", "d"])
})

test("matchApp: exact names first, web apps never, short names only exactly", () => {
  const entries = [
    { id: "chrome-maps.google.com__-Default", name: "Google Maps", wmClass: "chrome-maps.google.com__-Default", exec: "/opt/google/chrome/chrome", cmd: "/opt/google/chrome/chrome --app=https://maps.google.com" },
    { id: "google-chrome", name: "Google Chrome", wmClass: "", exec: "/usr/bin/google-chrome-stable", cmd: "/usr/bin/google-chrome-stable %U" },
    { id: "com.anthropic.Claude", name: "Claude", wmClass: "Claude", exec: "/usr/bin/claude-desktop", cmd: "/usr/bin/claude-desktop" },
    { id: "php-manual", name: "PHP manual", wmClass: "", exec: "/usr/bin/xdg-open", cmd: "" }
  ]
  assert.equal(M.matchApp("chrome", entries).name, "Google Chrome")
  assert.equal(M.matchApp("claude-desktop", entries).name, "Claude")
  assert.equal(M.matchApp("claude", entries).name, "Claude")
  assert.equal(M.matchApp("php", entries), null)
  assert.equal(M.matchApp("", entries), null)
})

test("stop states and breakdown lines", () => {
  assert.equal(M.parseKillResult("node\t2\t1\troot").owners, "root")
  assert.equal(M.parseKillResult(""), null)
  assert.deepEqual(plain(M.parseKillResult("node\t2\t0\t\t11:5 12:6 13").ids), ["11:5", "12:6"])
  assert.deepEqual(plain(M.parseKillResult("node\t0\t1\troot").ids), [])
  assert.equal(M.killStatus(en, { phase: "denied", owners: "root" }), "Not allowed · system (root)")
  assert.equal(M.killStatus(ru, { phase: "partial", signalled: 2, denied: 1, owners: "bob" }), "Остановлено 2 · 1 без прав, bob")
  assert.equal(M.killStatus(en, null), "")
  const b = M.parseBreakdown("719000\t3\tgeounit\t11:5 12:6 13:7\n5\t1\tjunk\tnope\n9\t1\tbare\t14\n")
  assert.deepEqual(plain(b), [{ rssKb: 719000, count: 3, name: "geounit", pids: ["11:5", "12:6", "13:7"] }])
})

test("+ / - walk the presets from any count", () => {
  assert.equal(M.stepPreset([5, 10, 15], 12, 1), 15)
  assert.equal(M.stepPreset([5, 10, 15], 12, -1), 10)
  assert.equal(M.stepPreset([5, 10, 15], 15, 1), 15)
  assert.equal(M.stepPreset([5, 10, 15], 5, -1), 5)
})

test("fixedKb keeps one width for a figure that changes every second", () => {
  const f = "\u2007"
  assert.equal(M.fixedKb(641), f + "641k")
  assert.equal(M.fixedKb(0), f + f + f + "0k")
  assert.equal(M.fixedKb(2048), f + f + f + "2M")
  assert.equal(M.fixedKb(5 * 1024 * 1024), f + "5.0G")
  assert.equal(M.fixedKb(1023 * 1024), "1023M")
})

test("fixedLabel gives every bar label one width", () => {
  const f = "\u2007"
  assert.equal(M.fixedLabel("8.9G"), f + "8.9G")
  assert.equal(M.fixedLabel("71%"), f + f + "71%")
  assert.equal(M.fixedLabel("…"), f + f + f + f + "…")
})

test("the warning names the heaviest apps, by swap when swap is the reason", () => {
  const GB = 1024 * 1024
  const apps = [{ name: "chrome", rssKb: 5 * GB, swapKb: 0 }, { name: "node", rssKb: GB, swapKb: 3 * GB }, { name: "bash", rssKb: 4096, swapKb: 0 }]
  const titleOf = n => n === "chrome" ? "Google Chrome" : n
  assert.equal(M.heaviest(en, apps, false, titleOf), "Google Chrome 5.0 GB, node 1.0 GB")
  assert.equal(M.heaviest(ru, [apps[1], apps[0]], true, titleOf), "node 3,0 ГБ")
  assert.equal(M.heaviest(en, null, false, titleOf), "", "no answer: the warning goes out without names")
  assert.equal(M.sortedBySwap('{"by":"swap","apps":[]}'), true)
  assert.equal(M.sortedBySwap('{"by":"rss","apps":[]}'), false)
  assert.equal(M.sortedBySwap(""), false)
})

test("jumps: from and to, a new app, and since when it watches", () => {
  const GB = 1024 * 1024
  assert.equal(M.jumpText(ru, { from: 0.9 * GB, to: 2.4 * GB }), "922 МБ → 2,4 ГБ")
  assert.equal(M.jumpText(en, { from: 0, to: 3.4 * GB }), "started, 3.4 GB")
  assert.equal(M.parseWatch("x"), null)
  assert.equal(M.parseWatch('{"since":5,"jumps":[{"name":"a","from":0,"to":9,"at":1},null]}').jumps.length, 1)
  const now = 1_700_000_000
  assert.match(M.watchHint(en, { since: now - 3600, jumps: [] }, now), /^watching since \d\d:\d\d$/)
  assert.equal(M.watchHint(en, { since: now - 12 * 3600, jumps: [] }, now), "")
})

test("advice: the heaviest first, only real apps, nothing the user turned off", () => {
  const w = M.parseWatch(JSON.stringify({ since: 1, jumps: [], idle: [
    { name: "phpstorm", kb: 3565158, quiet: 1000, ids: ["1:1"] }, { name: "mysqld", kb: 9000000, quiet: 1000, ids: ["2:1"] },
    { name: "quickshell", kb: 900000, quiet: 1000, ids: ["3:1"] }, { name: "telegram", kb: 700000, quiet: 1000, ids: ["4:1"] },
    { name: "claude", kb: 900000, quiet: 1000, ids: ["7:1"] }, { name: "claude-desktop", kb: 900000, quiet: 1000, ids: ["7:2"] }, { name: "broken", kb: 700000, quiet: 1000 }],
    tabs: [{ name: "chrome", kb: 4000000, count: 12, quiet: 1000, ids: ["5:1", "6:1"] }] }))
  const entry = (n) => (n === "mysqld" ? null : { name: n.toUpperCase() })
  const list = M.advice(w, ["telegram"], entry)
  assert.deepEqual([...list].map((a) => a.key), ["tabs:chrome", "app:phpstorm"])
  // A server: named by its project and port, whatever the desktop entries say; mostly in swap, and it says so.
  const s = M.parseWatch(JSON.stringify({ jumps: [], servers: [
    { name: "shop", run: "node/npm", port: 3013, kb: 1850000, swap: 1800000, quiet: 1000, ids: ["8:1", "9:1"] },
    { name: "Gradle", run: "java", port: 0, kb: 900000, swap: 0, quiet: 1000, ids: ["10:1"] }, { name: "old", kb: 900000, ids: ["11:1"] }] }))
  const servers = M.advice(s, [], () => null)
  assert.deepEqual([...servers].map((a) => [a.key, a.run, M.adviceTitle(ru, a), M.adviceText(ru, a, 1000 + 3600)]), [
    ["server:shop:8:1", "node/npm", "shop", "порт 3013 · молчит 1 ч · 1,8 ГБ"],
    ["server:Gradle:10:1", "java", "Gradle", "молчит 1 ч · держит 879 МБ"]])
  assert.equal(M.adviceText(ru, { kind: "app", quiet: 1000, kb: 1850000, swap: 1800000 }, 4600), "молчит 1 ч · 1,7 ГБ в swap")
  assert.equal(M.advice(s, ["shop"], () => null).length, 1)
  assert.equal(list[1].run, "phpstorm")
  assert.equal(M.adviceText(ru, list[0], 1000 + 3 * 3600 + 60), "молчит 3 ч · держит 3,8 ГБ")
  // One unit when both have the same; "МБ из ГБ" keeps both.
  assert.deepEqual({ ...M.ofKb(ru, 5.8 * 1048576, 15.3 * 1048576) }, { used: "5,8", total: "15,3 ГБ" })
  assert.deepEqual({ ...M.ofKb(ru, 300 * 1024, 15.3 * 1048576) }, { used: "300 МБ", total: "15,3 ГБ" })
  assert.equal(M.adviceText(en, list[1], 1000 + 7199), "quiet for 1 h · holds 3.4 GB")
  assert.equal(M.adviceKb(list), 7565158)
  assert.deepEqual([...M.advice(null, [], entry)], [])
  assert.deepEqual([...M.names(" a, b ,,")], ["a", "b"])
})
