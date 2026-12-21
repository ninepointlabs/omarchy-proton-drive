import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "Model.js" as Model

// Owns every conversation with the `proton-drive` CLI: listings, transfers,
// sign-in and the file chooser. The panel reads state from here and never
// starts a process itself.
//
// Nothing here runs on a timer. Proton's fair-use policy asks scripted clients
// not to poll, so a folder is listed when it is opened and then kept for
// `cacheSec`; the refresh key and a finished transfer are the only other
// triggers.
Item {
  id: root

  property var settings: ({})

  // False on the per-widget fallback instance whenever the shell has mounted
  // the shared one, so a two-monitor bar still runs each command once.
  property bool active: true

  readonly property int cacheSec: 60
  readonly property bool notifyEnabled: setting("notify", true) === true
  readonly property string downloadFolder: Model.expandHome(setting("downloadFolder", "~/Downloads"),
    Quickshell.env("HOME"))

  // ------------------------------------------------------------ published

  property bool checked: false
  property bool installed: false
  // "unknown" until the first listing answers, then "in" or "out".
  property string session: "unknown"

  // Where the panel is: a list of { label, segment }; empty is the top level.
  property var location: []
  property var sections: []
  property var items: []
  property bool truncated: false
  // True once the current location has been listed at least once.
  property bool listed: false

  property string lastError: ""
  property string actionStatus: ""

  property bool signingIn: false
  property string transferLabel: ""
  property var queue: []

  readonly property bool atTop: location.length === 0
  readonly property bool loading: listProcess.running
  readonly property bool transferring: transferProcess.running
  readonly property bool writable: Model.isWritable(location)
  readonly property bool canTrash: Model.canTrash(location)
  readonly property bool signedOut: session === "out"

  property var _cache: ({})
  property string _listingPath: ""
  property bool _relist: false
  property var _job: null
  property bool _visitPending: false

  // Whether the CLI exists is a local question, so it is asked at startup and
  // the bar icon is right from the first frame. Proton is not contacted until
  // the panel is opened.
  Component.onCompleted: if (active) checkProcess.running = true
  onActiveChanged: if (active && !checked) checkProcess.running = true

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function setting(name, fallback) {
    var value = settings ? settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function flash(message) {
    actionStatus = message
    statusTimer.restart()
  }

  function notify(headline, body, critical) {
    if (!notifyEnabled) return
    var command = ["omarchy-notification-send", "--app-name", "Drive for Proton", "-g", "\u{F0163}"]
    if (critical) command = command.concat(["-u", "critical"])
    // Notification bodies can be read as markup, and both lines can carry a
    // file name, so angle brackets are swapped for look-alikes first.
    Quickshell.execDetached(command.concat([plain(headline), plain(body)]))
  }

  function plain(text) {
    return Model.noMarkup(text)
  }

  // ----------------------------------------------------------- listings

  function show(target) {
    location = target
    var cached = _cache[Model.remotePath(target)]
    if (target.length === 0) {
      listed = sections.length > 0
    } else {
      items = cached ? cached.items : []
      truncated = cached ? cached.truncated : false
      listed = !!cached
    }
    lastError = ""
    if (!cached || Date.now() - cached.at > cacheSec * 1000) list()
  }

  function enter(item) {
    if (!item || !item.isFolder) return
    show(location.concat([{ label: item.name || item.uid, segment: item.segment }]))
  }

  function enterSection(section) {
    if (section) show([{ label: section.path, segment: section.path }])
  }

  function up() {
    if (location.length > 0) show(location.slice(0, -1))
  }

  // Called when the panel opens: lists only what has gone stale.
  function visit() {
    if (!active) return
    if (!installed) { _visitPending = true; checkProcess.running = true; return }
    show(location)
  }

  function refresh() {
    if (!active) return
    if (!installed) { checkProcess.running = true; return }
    list()
  }

  function list() {
    if (!active || !installed) return
    if (listProcess.running) {
      _relist = true
      // An answer for somewhere the panel has already left is not worth the
      // wait; its exit is ignored as stale and the current place is listed.
      if (_listingPath !== Model.remotePath(location)) listProcess.running = false
      return
    }
    _listingPath = Model.remotePath(location)
    listProcess.command = Model.listCommand(location)
    listProcess.running = true
  }

  function listingFinished(exitCode, output, errors) {
    var current = _listingPath === Model.remotePath(location)
    if (exitCode !== 0) {
      if (Model.failureKind(errors) === "signedOut") {
        session = "out"
        _cache = ({})
        sections = []
        items = []
        listed = false
        location = []
      } else if (current) {
        lastError = Model.failureMessage(errors) || strings.t("error.list")
      }
    } else {
      session = "in"
      if (_listingPath === "/") {
        var found = Model.parseSections(output)
        if (found === null) { if (current) lastError = strings.t("error.unreadable") }
        else {
          sections = found
          _cache["/"] = { at: Date.now() }
          if (current) { listed = true; lastError = "" }
        }
      } else {
        var parsed = Model.parseListing(output, _listingPath === "/devices")
        if (parsed === null) { if (current) lastError = strings.t("error.unreadable") }
        else {
          _cache[_listingPath] = { items: parsed.items, truncated: parsed.truncated, at: Date.now() }
          if (current) {
            items = parsed.items
            truncated = parsed.truncated
            listed = true
            lastError = ""
          }
        }
      }
    }
    if (_relist || !current) {
      _relist = false
      if (session !== "out") list()
    }
  }

  // ---------------------------------------------------------- transfers

  function download(item) {
    if (!item) return
    enqueue({
      kind: "download",
      name: item.name || item.uid,
      command: Model.downloadCommand(location, item, downloadFolder),
      path: ""
    })
  }

  function chooseUpload() {
    if (!writable || pickProcess.running) return
    pickProcess.target = location
    pickProcess.running = true
  }

  function upload(localPaths, target) {
    if (localPaths.length === 0) return
    enqueue({
      kind: "upload",
      name: localPaths.length === 1 ? localPaths[0].replace(/^.*\//, "") : "",
      count: localPaths.length,
      command: Model.uploadCommand(localPaths, target),
      path: Model.remotePath(target)
    })
  }

  function trash(item) {
    if (!item || !canTrash) return
    enqueue({
      kind: "trash",
      name: item.name || item.uid,
      command: Model.trashCommand(location, item),
      path: Model.remotePath(location)
    })
  }

  function enqueue(job) {
    if (!active || !installed) return
    queue = queue.concat([job])
    pump()
  }

  function pump() {
    if (transferProcess.running || queue.length === 0) return
    _job = queue[0]
    queue = queue.slice(1)
    transferLabel = _job.kind === "upload" && _job.name === ""
      ? strings.tn("status.uploadingMany", _job.count).arg(Commons.I18n.formatNumber(_job.count))
      : strings.t("status." + _job.kind + "ing").arg(_job.name)
    transferProcess.command = _job.command
    transferProcess.running = true
  }

  function transferFinished(exitCode, output, errors) {
    var job = _job
    _job = null
    transferLabel = ""
    if (!job) return

    var failure = ""
    if (job.kind === "trash") {
      var batch = Model.batchSummary(output)
      if (exitCode !== 0 || batch === null || batch.failed > 0)
        failure = Model.failureMessage(errors) || strings.t("error.trash")
    } else {
      var summary = Model.transferSummary(output)
      if (exitCode !== 0 || summary === null || summary.failed > 0)
        failure = (summary && summary.firstFailure) || Model.failureMessage(errors) || strings.t("error.transfer")
      else if (summary.transferred === 0 && summary.skipped > 0)
        failure = strings.t("error.skipped")
    }

    if (Model.failureKind(errors) === "signedOut") session = "out"

    var headline = job.name !== "" ? job.name : strings.tn("notify.files", job.count).arg(Commons.I18n.formatNumber(job.count))
    if (failure !== "") {
      lastError = failure
      notify(strings.t("notify." + job.kind + "Failed"), headline + " · " + failure, true)
    } else {
      lastError = ""
      flash(strings.t("status." + job.kind + "Done").arg(headline))
      if (job.kind !== "trash")
        notify(strings.t("notify." + job.kind + "Done"),
          job.kind === "download" ? strings.t("notify.savedTo").arg(headline).arg(downloadFolder) : headline, false)
    }

    // Whatever changed on the remote side is no longer what the cache holds.
    if (job.path !== "") {
      delete _cache[job.path]
      if (job.path === Model.remotePath(location)) list()
    }
    pump()
  }

  // ------------------------------------------------------------ sign-in

  function signIn() {
    if (!active || !installed || loginProcess.running) return
    lastError = ""
    signingIn = true
    loginProcess.running = true
  }

  function cancelSignIn() {
    if (loginProcess.running) loginProcess.running = false
    signingIn = false
  }

  function copy(text) {
    Quickshell.execDetached(["wl-copy", "--", String(text)])
  }

  Timer { id: statusTimer; interval: 4000; onTriggered: root.actionStatus = "" }

  // A fixed string, so the shell here interpolates nothing.
  Process {
    id: checkProcess
    running: false
    command: ["sh", "-c", "command -v proton-drive >/dev/null"]
    onExited: function(exitCode) {
      root.checked = true
      root.installed = exitCode === 0
      if (root.installed && root._visitPending) root.show(root.location)
      root._visitPending = false
    }
  }

  Process {
    id: listProcess
    running: false
    command: []
    stdout: StdioCollector { id: listOut; waitForEnd: true }
    stderr: StdioCollector { id: listErr; waitForEnd: true }
    onExited: function(exitCode) { root.listingFinished(exitCode, listOut.text, listErr.text) }
  }

  Process {
    id: transferProcess
    running: false
    command: []
    stdout: StdioCollector { id: transferOut; waitForEnd: true }
    stderr: StdioCollector { id: transferErr; waitForEnd: true }
    onExited: function(exitCode) { root.transferFinished(exitCode, transferOut.text, transferErr.text) }
  }

  // Prints the sign-in address, then stays up until the browser finishes.
  Process {
    id: loginProcess
    running: false
    command: Model.loginCommand()
    property bool opened: false
    onStarted: opened = false
    stdout: SplitParser {
      onRead: function(line) {
        if (loginProcess.opened) return
        var url = Model.signInUrl(line)
        if (url === "") return
        loginProcess.opened = true
        Quickshell.execDetached(["xdg-open", url])
      }
    }
    stderr: StdioCollector { id: loginErr; waitForEnd: true }
    onExited: function(exitCode) {
      var wanted = root.signingIn
      root.signingIn = false
      if (!wanted) return
      if (exitCode === 0) {
        root.session = "unknown"
        root.show([])
      } else {
        root.lastError = loginProcess.opened
          ? (Model.failureMessage(loginErr.text) || strings.t("error.signIn"))
          : strings.t("error.signInUrl")
      }
    }
  }

  Process {
    id: pickProcess
    running: false
    property var target: []
    command: ["omarchy-file-select", "--multiple", "--title", strings.t("upload.title")]
    stdout: StdioCollector { id: pickOut; waitForEnd: true }
    // Exit 1 means nothing was picked, which is an answer rather than a fault.
    onExited: function(exitCode) {
      if (exitCode === 0) root.upload(Model.pickedPaths(pickOut.text), target)
      else if (exitCode !== 1) root.lastError = strings.t("error.chooser")
    }
  }
}
