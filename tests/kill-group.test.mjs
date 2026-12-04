import test from "node:test"
import assert from "node:assert/strict"
import { spawn, spawnSync } from "node:child_process"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { fileURLToPath } from "node:url"

const script = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../kill_group.py")
const exec = (...args) => spawnSync("python3", [script, ...args], { encoding: "utf8" })
const run = (...args) => exec(...args).stdout.replace(/\n$/, "").split("\t")
const wait = (ms) => new Promise(r => setTimeout(r, ms))
// PID:START, as apps.py and breakdown.sh name a process.
const started = (pid) => Number(fs.readFileSync(`/proc/${pid}/stat`, "utf8").split(") ").pop().split(" ")[19])
const id = (pid) => pid + ":" + started(pid)

// A program under a name nothing else uses: a link to python3 (a copy of
// `sleep` is no good, on some systems it is one multi-call binary that refuses
// to run under another name).
const nap = ["-c", "import time; time.sleep(60)"]
function fixture(name) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "memkill-"))
  const bin = path.join(dir, name)
  fs.symlinkSync(spawnSync("which", ["python3"], { encoding: "utf8" }).stdout.trim(), bin)
  return { dir, bin }
}

test("TERM stops the listed processes and reports which ones", async () => {
  const { dir, bin } = fixture("memtest-term")
  const kids = [spawn(bin, nap), spawn(bin, nap)]
  await wait(400)
  const ids = kids.map(k => id(k.pid))
  assert.deepEqual(run("memtest-term", "TERM", ...ids), ["memtest-term", "2", "0", "", ids.join(" ")])
  await wait(400)
  assert.ok(kids.every(k => k.signalCode === "SIGTERM"))
  fs.rmSync(dir, { recursive: true })
})

test("a process of the same name that is not in the list is left alone", async () => {
  // What a restart looks like to Force: the name is the same, the process was
  // never part of the selection and never got the first signal.
  const { dir, bin } = fixture("memtest-restart")
  const listed = spawn(bin, nap)
  await wait(400)
  const ids = [id(listed.pid)]
  const restarted = spawn(bin, nap)
  await wait(400)
  assert.equal(run("memtest-restart", "TERM", ...ids)[4], ids[0])
  assert.equal(run("memtest-restart", "KILL", ...ids)[1], "0") // it is gone, and nobody else is hit
  await wait(300)
  assert.equal(listed.signalCode, "SIGTERM")
  assert.equal(restarted.signalCode, null)
  restarted.kill("SIGKILL")
  fs.rmSync(dir, { recursive: true })
})

test("KILL ends a process that is stopped and cannot act on TERM", async () => {
  const { dir, bin } = fixture("memtest-kill")
  const stubborn = spawn(bin, nap)
  await wait(400)
  stubborn.kill("SIGSTOP")
  assert.equal(run("memtest-kill", "KILL", id(stubborn.pid))[1], "1")
  await wait(400)
  assert.equal(stubborn.signalCode, "SIGKILL")
  fs.rmSync(dir, { recursive: true })
})

test("a listed process that runs another program is left alone: prefix, substring, odd characters", async () => {
  const { dir, bin } = fixture("memtest-exact")
  const kid = spawn(bin, nap)
  await wait(400)
  for (const other of ["memtest", "exact", "memtest exact", "memtest-ex\\act", "memtest-.*", "^memtest-exact$", "memtest-exact\\n"])
    assert.deepEqual(run(other, "TERM", id(kid.pid)), [other, "0", "0", "", ""], other)
  assert.equal(kid.signalCode, null)
  kid.kill("SIGKILL")
  fs.rmSync(dir, { recursive: true })
})

test("a PID whose start time differs from the listed one is left alone, same name or not", async () => {
  // What a reused PID looks like: the number and the program name still match,
  // only the start time tells that this is not the process the row showed.
  const { dir, bin } = fixture("memtest-reuse")
  const kid = spawn(bin, nap)
  await wait(400)
  assert.deepEqual(run("memtest-reuse", "TERM", kid.pid + ":" + (started(kid.pid) - 1)), ["memtest-reuse", "0", "0", "", ""])
  await wait(200)
  assert.equal(kid.signalCode, null)
  kid.kill("SIGKILL")
  fs.rmSync(dir, { recursive: true })
})

test("a refused kill is counted as denied with the owner named", (t) => {
  if (process.getuid() === 0) return t.skip("root may signal anything")
  // PID 1 belongs to root; the kernel refuses a signal from a normal user.
  const name = fs.readFileSync("/proc/1/cmdline", "utf8").split("\0")[0].split(" ")[0].split("/").pop().replace(/:$/, "")
  assert.deepEqual(run(name, "TERM", id(1)), [name, "0", "1", "root", ""])
})

test("bad arguments signal nothing, print nothing and fail", async () => {
  const { dir, bin } = fixture("memtest-args")
  const kid = spawn(bin, nap)
  await wait(400)
  const cases = [
    ["", "TERM", id(kid.pid)],                 // no name
    ["memtest-args", "BOGUS", id(kid.pid)],    // not TERM or KILL
    ["memtest-args", "TERM"],                  // nobody listed: a name alone selects nothing
    ["memtest-args", "TERM", String(kid.pid)], // a bare PID names no process
    ["memtest-args", "TERM", id(kid.pid), "-1"],
  ]
  for (const args of cases) {
    const r = exec(...args)
    assert.equal(r.status, 2, args.join(" "))
    assert.equal(r.stdout, "")
  }
  assert.equal(kid.signalCode, null)
  kid.kill("SIGKILL")
  fs.rmSync(dir, { recursive: true })
})
