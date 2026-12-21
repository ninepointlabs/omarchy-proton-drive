// Pure logic for the Drive for Proton plugin.
//
// Everything here is a plain function over plain data so it can be exercised
// from node (`tests/model.test.js`) without a running shell. The QML side
// loads this with `import "Model.js" as Model`; nothing in here may touch a
// QML type, a singleton, or the filesystem.
//
// Everything the CLI prints is treated as untrusted: names are decrypted file
// names chosen by whoever shared the item, so they are length-bounded here and
// only ever reach the CLI again as single argv entries, never through a shell.

var CLI = "proton-drive"

var KIB = 1024
var UNITS = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"]

var MAX_ITEMS = 2000
var MAX_NAME = 255
var MAX_MESSAGE = 300
var MAX_OUTPUT = 8 * 1024 * 1024

// The sections this plugin browses, in display order. The photo sections use a
// different command family (`photo`, `album`) and are left out.
var SECTIONS = [
  { path: "my-files", icon: "\u{F0256}", writable: true },
  { path: "shared-with-me", icon: "\u{F0B9C}", writable: true },
  { path: "shared-by-me", icon: "\u{F1514}", writable: false },
  { path: "devices", icon: "\u{F0322}", writable: true },
  { path: "trash", icon: "\u{F0A7A}", writable: false }
]

// ------------------------------------------------------------ formatting

function formatBytes(bytes) {
  var n = Number(bytes)
  if (!isFinite(n) || n <= 0) return "0 B"
  var unit = 0
  while (n >= KIB && unit < UNITS.length - 1) {
    n = n / KIB
    unit++
  }
  var digits = unit === 0 ? 0 : (n < 10 ? 1 : 0)
  return n.toFixed(digits) + " " + UNITS[unit]
}

function clip(value, max) {
  var text = String(value === undefined || value === null ? "" : value)
  return text.length > max ? text.slice(0, max - 1) + "…" : text
}

// One line, no control characters: names and error text end up in tooltips,
// status lines and notifications.
function oneLine(value, max) {
  return clip(String(value === undefined || value === null ? "" : value)
    .replace(/[\u0000-\u001f\u007f]+/g, " ").trim(), max)
}

// For text handed to a shell-owned sink (a tooltip, a notification) that may
// read it as markup: angle brackets become look-alikes, so nothing in a file
// name can open a tag.
function noMarkup(value, max) {
  return oneLine(value, max || MAX_MESSAGE).replace(/</g, "\u2039").replace(/>/g, "\u203a")
}

function fileUrlPath(url) {
  return decodeURIComponent(String(url || "").replace(/^file:\/\//, "")).replace(/\/+$/, "")
}

// --------------------------------------------------------------- parsing

function parseJson(text) {
  var raw = String(text || "")
  if (raw.length === 0 || raw.length > MAX_OUTPUT) return null
  try {
    return JSON.parse(raw)
  } catch (error) {
    return null
  }
}

function sectionFor(path) {
  for (var i = 0; i < SECTIONS.length; i++) {
    if (SECTIONS[i].path === path) return SECTIONS[i]
  }
  return null
}

// `filesystem list --json /` prints [{"path": "/my-files"}, ...]. Only the
// sections this plugin knows are kept, in its own order.
function parseSections(text) {
  var data = parseJson(text)
  if (!Array.isArray(data)) return null
  var present = {}
  for (var i = 0; i < data.length; i++) {
    var path = data[i] && typeof data[i].path === "string" ? data[i].path.replace(/^\//, "") : ""
    if (sectionFor(path)) present[path] = true
  }
  return SECTIONS.filter(function(section) { return present[section.path] })
}

function timeMs(value) {
  var ms = Date.parse(String(value || ""))
  return isFinite(ms) ? ms : 0
}

function normalizeItem(raw) {
  if (!raw || typeof raw !== "object") return null
  var uid = typeof raw.uid === "string" ? raw.uid : ""
  // A UID becomes a path segment when the name cannot be used, so one that
  // could change the path's meaning is dropped along with its item.
  if (uid === "" || uid.length > 200 || /[\/\\\s]/.test(uid)) return null
  var nameOk = !!(raw.name && raw.name.ok === true && typeof raw.name.value === "string" && raw.name.value !== "")
  var revision = raw.activeRevision && typeof raw.activeRevision === "object" ? raw.activeRevision : null
  var size = revision ? Number(revision.claimedSize) : Number(raw.totalStorageSize)
  var type = raw.type === "folder" ? "folder" : (raw.type === "file" ? "file" : String(raw.type || "other").slice(0, 20))
  return {
    uid: uid,
    name: nameOk ? oneLine(raw.name.value, MAX_NAME) : "",
    // The exact name is needed to address the item; the display name above is
    // cleaned and clipped, so the two are kept apart.
    rawName: nameOk ? raw.name.value : "",
    nameOk: nameOk,
    type: type,
    isFolder: type === "folder",
    mediaType: oneLine(raw.mediaType, 100),
    size: isFinite(size) && size > 0 ? size : 0,
    modified: timeMs(revision && revision.claimedModificationTime ? revision.claimedModificationTime : raw.modificationTime)
  }
}

function compareItems(a, b) {
  if (a.isFolder !== b.isFolder) return a.isFolder ? -1 : 1
  var x = a.name.toLowerCase()
  var y = b.name.toLowerCase()
  if (x < y) return -1
  if (x > y) return 1
  return a.uid < b.uid ? -1 : (a.uid > b.uid ? 1 : 0)
}

// Returns { items, truncated } or null when the output is not a listing.
//
// The top of /devices lists computers, not nodes: `type` there is the
// operating system, and the CLI addresses one by name only (its UID answers
// "Device not found"). With `devices` set, every entry is a folder reached by
// name, and one without a usable name is left out.
function parseListing(text, devices) {
  var data = parseJson(text)
  if (!Array.isArray(data)) return null
  var items = []
  for (var i = 0; i < data.length && items.length < MAX_ITEMS; i++) {
    var item = normalizeItem(data[i])
    if (!item) continue
    if (devices) {
      if (!item.nameOk) continue
      item.type = "device"
      item.isFolder = true
    }
    items.push(item)
  }
  items.sort(compareItems)
  var counts = {}
  items.forEach(function(item) { counts[item.rawName] = (counts[item.rawName] || 0) + 1 })
  items.forEach(function(item) {
    item.segment = devices ? item.rawName.replace(/\//g, "\\/") : segmentFor(item, counts[item.rawName] > 1)
  })
  return { items: items, truncated: data.length > MAX_ITEMS }
}

// The CLI addresses an item by name, with `/` escaped, or by UID when the name
// cannot be decrypted or is shared with a sibling. A name holding a backslash
// also goes by UID, since the CLI documents no escape for one.
function segmentFor(item, duplicated) {
  if (!item.nameOk || duplicated || item.rawName.indexOf("\\") !== -1) return item.uid
  if (item.rawName === "." || item.rawName === "..") return item.uid
  return item.rawName.replace(/\//g, "\\/")
}

function transferSummary(text) {
  var data = parseJson(text)
  if (!data || typeof data !== "object" || Array.isArray(data)) return null
  var count = function(value) { var n = Number(value); return isFinite(n) && n > 0 ? Math.floor(n) : 0 }
  var failures = Array.isArray(data.failures) ? data.failures : []
  return {
    transferred: count(data.transferredItems),
    bytes: count(data.transferredBytes),
    skipped: count(data.skippedItems),
    failed: count(data.failedItems),
    firstFailure: failures.length > 0 && failures[0]
      ? oneLine(String(failures[0].name || "") + ": " + String(failures[0].error || ""), MAX_MESSAGE)
      : ""
  }
}

// Batch commands (trash, move, copy) exit 0 even when an item fails and print
// one { uid, ok } per item, so success is only what every item reports.
function batchSummary(text) {
  var data = parseJson(text)
  if (!Array.isArray(data)) return null
  var failed = data.filter(function(entry) { return !entry || entry.ok !== true }).length
  return { ok: data.length - failed, failed: failed }
}

// `auth login --json` prints {"signInUrl": "https://..."} and then waits. The
// URL is handed to the browser, so only an https address on a Proton host is
// accepted.
function signInUrl(text) {
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var data = parseJson(lines[i].trim())
    var url = data && typeof data.signInUrl === "string" ? data.signInUrl : ""
    var match = /^https:\/\/([a-z0-9.-]+)(?::443)?(?:[\/?#][^\s]*)?$/i.exec(url)
    if (!match || url.length > 2000) continue
    var host = match[1].toLowerCase()
    if (host === "proton.me" || /\.proton\.me$/.test(host)) return url
  }
  return ""
}

// What a failed command means for the panel. The CLI reports a missing session
// only as text on stderr, with the same exit code as any other failure.
function failureKind(stderrText) {
  return /you need to login first/i.test(String(stderrText || "")) ? "signedOut" : "error"
}

function failureMessage(stderrText) {
  var lines = String(stderrText || "").split("\n").map(function(line) { return line.trim() })
    .filter(function(line) { return line !== "" })
  // Usage errors print the whole help text first; the reason is the last line.
  return oneLine(lines.length > 0 ? lines[lines.length - 1] : "", MAX_MESSAGE)
}

// ----------------------------------------------------------------- paths

// A location is a list of { label, segment } from the section downwards; the
// empty list is the top level, where the sections are shown.
function remotePath(location) {
  return "/" + (location || []).map(function(part) { return part.segment }).join("/")
}

function childPath(location, item) {
  return remotePath(location) + "/" + item.segment
}

function displayPath(location) {
  return "/" + (location || []).map(function(part) { return part.label }).join("/")
}

function isWritable(location) {
  if (!location || location.length === 0) return false
  var section = sectionFor(location[0].segment)
  if (!section || !section.writable) return false
  // Uploads go into a folder, and the two sections below only list other
  // people's shares and this account's devices at their own top level.
  if (location.length === 1 && location[0].segment !== "my-files") return false
  return true
}

function canTrash(location) {
  return !!location && location.length > 0 && location[0].segment === "my-files"
}

function expandHome(path, home) {
  var value = String(path || "").trim()
  var base = String(home || "").replace(/\/+$/, "")
  if (value === "" || value === "~") return base + (value === "" ? "/Downloads" : "")
  if (value.indexOf("~/") === 0) return base + value.slice(1)
  return value.charAt(0) === "/" ? value : base + "/" + value
}

// The file chooser prints one absolute path per line.
function pickedPaths(text) {
  return String(text || "").split("\n")
    .map(function(line) { return line.replace(/\r$/, "") })
    .filter(function(line) { return line.charAt(0) === "/" && line.length < 4096 })
    .slice(0, 200)
}

// -------------------------------------------------------------- commands
//
// Each is an argv array for Quickshell's Process. `--json` also turns off the
// CLI's prompts, so a conflict strategy is always given: without one a
// conflict would simply fail the item. Nothing is ever overwritten or
// replaced; a clash gets a suffixed name.

function listCommand(location) {
  return [CLI, "filesystem", "list", "--json", remotePath(location)]
}

function downloadCommand(location, item, localFolder) {
  return [CLI, "filesystem", "download", "--json", "-f", "rename", "-d", "rename",
    childPath(location, item), localFolder]
}

function uploadCommand(localPaths, location) {
  return [CLI, "filesystem", "upload", "--json", "-f", "rename", "-d", "rename"]
    .concat(localPaths).concat([remotePath(location)])
}

function trashCommand(location, item) {
  return [CLI, "filesystem", "trash", "--json", childPath(location, item)]
}

function loginCommand() {
  return [CLI, "auth", "login", "--json"]
}

if (typeof module !== "undefined") {
  module.exports = {
    CLI: CLI,
    SECTIONS: SECTIONS,
    MAX_ITEMS: MAX_ITEMS,
    formatBytes: formatBytes,
    clip: clip,
    oneLine: oneLine,
    noMarkup: noMarkup,
    fileUrlPath: fileUrlPath,
    parseSections: parseSections,
    sectionFor: sectionFor,
    normalizeItem: normalizeItem,
    parseListing: parseListing,
    segmentFor: segmentFor,
    transferSummary: transferSummary,
    batchSummary: batchSummary,
    signInUrl: signInUrl,
    failureKind: failureKind,
    failureMessage: failureMessage,
    remotePath: remotePath,
    childPath: childPath,
    displayPath: displayPath,
    isWritable: isWritable,
    canTrash: canTrash,
    expandHome: expandHome,
    pickedPaths: pickedPaths,
    listCommand: listCommand,
    downloadCommand: downloadCommand,
    uploadCommand: uploadCommand,
    trashCommand: trashCommand,
    loginCommand: loginCommand
  }
}
