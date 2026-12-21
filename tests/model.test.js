const test = require("node:test")
const assert = require("node:assert/strict")
const Model = require("../Model.js")

// Shapes below are what proton-drive 0.9.0 printed, with the values replaced.
const ROOT = JSON.stringify([
  { path: "/my-files" }, { path: "/devices" }, { path: "/shared-by-me" }, { path: "/shared-with-me" },
  { path: "/trash" }, { path: "/albums" }, { path: "/photos" }, { path: "/photos-trash" },
])

function node(overrides) {
  return Object.assign({
    uid: "vol~node1",
    parentUid: "vol~root",
    type: "file",
    name: { ok: true, value: "report.pdf" },
    mediaType: "application/pdf",
    creationTime: "2026-11-02T10:00:00.000Z",
    modificationTime: "2026-11-03T10:00:00.000Z",
    totalStorageSize: 4096,
    activeRevision: { uid: "rev1", state: "active", claimedSize: 2048, storageSize: 4096,
      claimedModificationTime: "2026-10-01T08:30:00.000Z" },
  }, overrides)
}

test("formatBytes", () => {
  assert.equal(Model.formatBytes(0), "0 B")
  assert.equal(Model.formatBytes(19), "19 B")
  assert.equal(Model.formatBytes(1536), "1.5 KiB")
  assert.equal(Model.formatBytes(50 * 1024 * 1024), "50 MiB")
  assert.equal(Model.formatBytes("nope"), "0 B")
})

test("sections: only the browsable ones, in the plugin's order", () => {
  assert.deepEqual(Model.parseSections(ROOT).map((s) => s.path),
    ["my-files", "shared-with-me", "shared-by-me", "devices", "trash"])
  assert.equal(Model.parseSections("not json"), null)
  assert.equal(Model.parseSections('{"path":"/my-files"}'), null)
  assert.deepEqual(Model.parseSections('[{"path":"/../etc"},{"path":7},null]'), [])
})

test("listing: folders first, then by name; size and time from the revision", () => {
  const out = Model.parseListing(JSON.stringify([
    node({ uid: "a", name: { ok: true, value: "zeta.txt" } }),
    node({ uid: "b", type: "folder", name: { ok: true, value: "Work" }, activeRevision: undefined, totalStorageSize: 0 }),
    node({ uid: "c", name: { ok: true, value: "Alpha.txt" } }),
  ]))
  assert.deepEqual(out.items.map((i) => i.name), ["Work", "Alpha.txt", "zeta.txt"])
  assert.equal(out.truncated, false)
  assert.equal(out.items[0].isFolder, true)
  assert.equal(out.items[1].size, 2048)
  assert.equal(out.items[1].modified, Date.parse("2026-10-01T08:30:00.000Z"))
  assert.equal(Model.parseListing("[oops"), null)
  assert.equal(Model.parseListing('{"a":1}'), null)
})

test("listing: bad entries are dropped and the list is capped", () => {
  const many = []
  for (let i = 0; i < Model.MAX_ITEMS + 5; i++) many.push(node({ uid: "u" + i, name: { ok: true, value: "f" + i } }))
  const out = Model.parseListing(JSON.stringify(many))
  assert.equal(out.items.length, Model.MAX_ITEMS)
  assert.equal(out.truncated, true)

  const odd = Model.parseListing(JSON.stringify([null, 3, {}, node({ uid: "" }), node({ uid: "a/b" }),
    node({ uid: "a b" }), node({ uid: "ok1" })]))
  assert.deepEqual(odd.items.map((i) => i.uid), ["ok1"])
})

test("names are cleaned for display but kept exact for addressing", () => {
  const item = Model.normalizeItem(node({ name: { ok: true, value: "a\nb\t<img src=x>" + "y".repeat(400) } }))
  assert.equal(item.name.length, 255)
  assert.ok(!/[\n\t]/.test(item.name))
  assert.ok(item.rawName.length > 400)
})

test("segments: escaped name, or the UID when the name cannot address the item", () => {
  const out = Model.parseListing(JSON.stringify([
    node({ uid: "u1", name: { ok: true, value: "plain.txt" } }),
    node({ uid: "u2", name: { ok: true, value: "a/b.txt" } }),
    node({ uid: "u3", name: { ok: true, value: "back\\slash" } }),
    node({ uid: "u4", name: { ok: false, error: "decrypt" } }),
    node({ uid: "u5", name: { ok: true, value: "twin" } }),
    node({ uid: "u6", name: { ok: true, value: "twin" } }),
    node({ uid: "u7", name: { ok: true, value: ".." } }),
  ]))
  const by = Object.fromEntries(out.items.map((i) => [i.uid, i.segment]))
  assert.equal(by.u1, "plain.txt")
  assert.equal(by.u2, "a\\/b.txt")
  assert.equal(by.u3, "u3")
  assert.equal(by.u4, "u4")
  assert.equal(by.u5, "u5")
  assert.equal(by.u6, "u6")
  assert.equal(by.u7, "u7")
})

test("devices: computers are folders addressed by name, never by UID", () => {
  const raw = JSON.stringify([
    { uid: "dev1", type: "Windows", name: { ok: true, value: "DESK/TOP" }, rootFolderUid: "v~r", shareId: "s" },
    { uid: "dev2", type: "Linux", name: { ok: false } },
  ])
  const out = Model.parseListing(raw, true)
  assert.equal(out.items.length, 1)
  assert.equal(out.items[0].isFolder, true)
  assert.equal(out.items[0].type, "device")
  assert.equal(out.items[0].segment, "DESK\\/TOP")
  // Without the flag the same entry would be mistaken for a file.
  assert.equal(Model.parseListing(raw).items[0].isFolder, false)
})

test("paths and what each location allows", () => {
  const top = []
  const files = [{ label: "my-files", segment: "my-files" }]
  const deep = files.concat([{ label: "Work", segment: "Work" }, { label: "a/b", segment: "a\\/b" }])
  assert.equal(Model.remotePath(top), "/")
  assert.equal(Model.remotePath(files), "/my-files")
  assert.equal(Model.remotePath(deep), "/my-files/Work/a\\/b")
  assert.equal(Model.childPath(files, { segment: "x.txt" }), "/my-files/x.txt")
  assert.equal(Model.displayPath(deep), "/my-files/Work/a/b")

  assert.equal(Model.isWritable(top), false)
  assert.equal(Model.isWritable(files), true)
  assert.equal(Model.isWritable([{ segment: "shared-with-me" }]), false)
  assert.equal(Model.isWritable([{ segment: "shared-with-me" }, { segment: "uid" }]), true)
  assert.equal(Model.isWritable([{ segment: "trash" }]), false)
  assert.equal(Model.isWritable([{ segment: "shared-by-me" }, { segment: "x" }]), false)
  assert.equal(Model.canTrash(deep), true)
  assert.equal(Model.canTrash([{ segment: "trash" }]), false)
  assert.equal(Model.canTrash(top), false)
})

test("commands are argv arrays: a hostile name stays one argument", () => {
  const files = [{ label: "my-files", segment: "my-files" }]
  const evil = Model.parseListing(JSON.stringify([node({ name: { ok: true, value: "x; rm -rf ~ $(id) `id`" } })])).items[0]
  assert.deepEqual(Model.listCommand([]), ["proton-drive", "filesystem", "list", "--json", "/"])
  assert.deepEqual(Model.downloadCommand(files, evil, "/home/u/Downloads"),
    ["proton-drive", "filesystem", "download", "--json", "-f", "rename", "-d", "rename",
      "/my-files/x; rm -rf ~ $(id) `id`", "/home/u/Downloads"])
  assert.deepEqual(Model.uploadCommand(["/a/one", "/b/two words"], files),
    ["proton-drive", "filesystem", "upload", "--json", "-f", "rename", "-d", "rename",
      "/a/one", "/b/two words", "/my-files"])
  assert.deepEqual(Model.trashCommand(files, evil),
    ["proton-drive", "filesystem", "trash", "--json", "/my-files/x; rm -rf ~ $(id) `id`"])
  assert.deepEqual(Model.loginCommand(), ["proton-drive", "auth", "login", "--json"])
})

test("transfer and batch summaries", () => {
  assert.deepEqual(Model.transferSummary(
    '{"transferredItems":1,"transferredBytes":19,"skippedItems":0,"failedItems":0,"failures":[]}'),
    { transferred: 1, bytes: 19, skipped: 0, failed: 0, firstFailure: "" })
  const failed = Model.transferSummary(JSON.stringify({ transferredItems: 12, transferredBytes: 1048576,
    skippedItems: 3, failedItems: 1, failures: [{ name: "locked.db", error: "Error: busy\nmore" }] }))
  assert.equal(failed.failed, 1)
  assert.equal(failed.firstFailure, "locked.db: Error: busy more")
  assert.equal(Model.transferSummary("undefined"), null)
  assert.equal(Model.transferSummary("[]"), null)

  assert.deepEqual(Model.batchSummary('[\n{"uid":"a~b","ok":true}\n]'), { ok: 1, failed: 0 })
  assert.deepEqual(Model.batchSummary('[{"uid":"a","ok":true},{"uid":"b","ok":false},null]'), { ok: 1, failed: 2 })
  assert.equal(Model.batchSummary(""), null)
})

test("sign-in URL: https on a Proton host only", () => {
  const ok = "https://account.proton.me/desktop/login?token=abc"
  assert.equal(Model.signInUrl(JSON.stringify({ signInUrl: ok })), ok)
  assert.equal(Model.signInUrl("noise\n" + JSON.stringify({ signInUrl: ok }) + "\n"), ok)
  assert.equal(Model.signInUrl(JSON.stringify({ signInUrl: "https://proton.me/x" })), "https://proton.me/x")
  for (const bad of [
    "http://account.proton.me/x",
    "https://account.proton.me.evil.example/x",
    "https://evilproton.me/x",
    "https://user@account.proton.me/x",
    "https://account.proton.me:8443/x",
    "file:///etc/passwd",
    "javascript:alert(1)",
    "https://account.proton.me/x y",
  ]) assert.equal(Model.signInUrl(JSON.stringify({ signInUrl: bad })), "", bad)
  assert.equal(Model.signInUrl(""), "")
  assert.equal(Model.signInUrl('{"signInUrl":7}'), "")
})

test("failures: signed out is recognised, the reason is the last line", () => {
  assert.equal(Model.failureKind("You need to login first\n"), "signedOut")
  assert.equal(Model.failureKind("Node not found: nope"), "error")
  assert.equal(Model.failureMessage("Usage:\n  filesystem list path\n\nExpected 1 arguments, got 0\n"),
    "Expected 1 arguments, got 0")
  assert.equal(Model.failureMessage(""), "")
  assert.equal(Model.failureMessage("x".repeat(900)).length, 300)
})

test("markup-shaped text cannot open a tag in a tooltip or notification", () => {
  const out = Model.noMarkup('<img src="https://example.invalid/t">\n<b>x</b>')
  assert.ok(!out.includes("<") && !out.includes(">"))
  assert.ok(!out.includes("\n"))
  assert.equal(Model.noMarkup("y".repeat(500), 80).length, 80)
})

test("download folder and chooser output", () => {
  assert.equal(Model.expandHome("~/Downloads", "/home/u"), "/home/u/Downloads")
  assert.equal(Model.expandHome("", "/home/u/"), "/home/u/Downloads")
  assert.equal(Model.expandHome("~", "/home/u"), "/home/u")
  assert.equal(Model.expandHome("/mnt/x", "/home/u"), "/mnt/x")
  assert.equal(Model.expandHome("Drive", "/home/u"), "/home/u/Drive")
  assert.deepEqual(Model.pickedPaths("/a/b c.txt\n/d\r\n\nrelative\n-flag\n"), ["/a/b c.txt", "/d"])
})

test("fileUrlPath", () => {
  assert.equal(Model.fileUrlPath("file:///home/u/my%20plugin/"), "/home/u/my plugin")
})
