import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "ninepointlabs.proton-drive"
  ipcTarget: "ninepointlabs.proton-drive"
  manageIpc: false

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color accent: Commons.Color.accent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Commons.Style.font.family

  // The bar instantiates a widget per monitor, so the CLI conversation lives
  // in a service the shell mounts once and hands to every screen's widget;
  // `localService` is only a fallback for a host without serviceFor().
  readonly property var sharedService: bar && bar.shell && typeof bar.shell.serviceFor === "function"
    ? bar.shell.serviceFor(moduleName)
    : null
  readonly property var drive: sharedService || localService

  function pushSettings() { if (drive) drive.settings = settings }
  onSettingsChanged: pushSettings()
  onDriveChanged: pushSettings()

  // One flat list drives both the top level (sections) and a folder (items),
  // so a single cursor index covers everything that can be on screen.
  readonly property var entries: drive.atTop ? drive.sections : drive.items
  property int cursor: 0
  property bool cursorActive: false
  readonly property var selected: cursorActive && cursor >= 0 && cursor < entries.length ? entries[cursor] : null

  // Trashing asks for the key twice; this holds the item the first press named.
  property string confirmUid: ""

  readonly property bool usable: drive.installed && !drive.signedOut
  readonly property string heroMeta: drive.atTop
    ? strings.t("hero.top")
    : "/" + drive.location.map(function(part, index) {
        return index === 0 ? strings.t("section." + part.segment) : part.label
      }).join("/")
  readonly property string heroDetail: !drive.installed ? ""
    : drive.signedOut ? strings.t("hero.signedOut")
    : !drive.listed ? strings.t("hero.loading")
    : drive.atTop ? ""
    : strings.tn("hero.items", drive.items.length).arg(Commons.I18n.formatNumber(drive.items.length))
  readonly property string statusText: drive.transferLabel !== ""
    ? drive.transferLabel + (drive.queue.length > 0
      ? " · " + strings.tn("status.queued", drive.queue.length).arg(Commons.I18n.formatNumber(drive.queue.length))
      : "")
    : (drive.actionStatus !== "" ? drive.actionStatus : drive.lastError)
  readonly property bool statusIsError: drive.transferLabel === "" && drive.actionStatus === "" && drive.lastError !== ""

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Service {
    id: localService
    active: root.sharedService === null
    settings: root.settings
  }

  onOpenedChanged: {
    confirmUid = ""
    if (!opened) return
    cursorActive = false
    cursor = 0
    drive.visit()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  onEntriesChanged: {
    confirmUid = ""
    if (cursor > entries.length - 1) cursor = Math.max(0, entries.length - 1)
  }

  // Moving somewhere else starts at the top of the new list.
  Connections {
    target: root.drive
    function onLocationChanged() { root.cursor = 0; list.positionViewAtBeginning() }
  }

  // ------------------------------------------------------------ actions

  function moveCursor(dy) {
    if (entries.length === 0) return
    if (!cursorActive) { cursorActive = true; return }
    cursor = Math.max(0, Math.min(entries.length - 1, cursor + dy))
    list.positionViewAtIndex(cursor, ListView.Contain)
    confirmUid = ""
  }

  function goUp() {
    confirmUid = ""
    drive.up()
  }

  function openEntry(entry) {
    if (!entry) return
    confirmUid = ""
    if (drive.atTop) drive.enterSection(entry)
    else if (entry.isFolder) drive.enter(entry)
    else drive.download(entry)
  }

  function downloadEntry(entry) {
    if (entry && !drive.atTop) drive.download(entry)
  }

  function trashEntry(entry) {
    if (!entry || drive.atTop || !drive.canTrash) return
    if (confirmUid !== entry.uid) {
      confirmUid = entry.uid
      confirmTimer.restart()
      return
    }
    confirmUid = ""
    drive.trash(entry)
  }

  function copyPath(entry) {
    if (!entry || drive.atTop) return
    drive.copy(Model.childPath(drive.location, entry))
    drive.flash(strings.t("status.copied"))
  }

  function activate() {
    if (drive.installed && drive.signedOut) { drive.signingIn ? drive.cancelSignIn() : drive.signIn(); return }
    if (!cursorActive) { cursorActive = entries.length > 0; return }
    openEntry(selected)
  }

  function handleTextKey(key) {
    if (key === "\b" || key === "\u007f") { goUp(); return }
    if (!usable) return
    var lower = String(key || "").toLowerCase()
    if (lower === "r") drive.refresh()
    else if (lower === "u") drive.chooseUpload()
    else if (lower === "d") downloadEntry(selected)
    else if (lower === "c") copyPath(selected)
  }

  Timer { id: confirmTimer; interval: 4000; onTriggered: root.confirmUid = "" }

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { root.drive.refresh(); return "ok" }
    // Opens the panel on one section: my-files, shared-with-me, shared-by-me,
    // devices or trash.
    function browse(section: string): string {
      var known = Model.sectionFor(section)
      if (!known) return "unknown section"
      root.open()
      root.drive.enterSection(known)
      return "ok"
    }
    function status(): string {
      return !root.drive.installed ? "missing" : (root.drive.signedOut ? "signed-out" : (root.drive.transferring ? "transferring" : "idle"))
    }
  }

  // ------------------------------------------------------------------ bar

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.drive.checked && !root.usable ? "\u{F0164}" : "\u{F0163}"
    opacity: root.drive.checked && !root.usable ? 0.45 : 1
    tooltipText: root.drive.transferLabel !== ""
      ? strings.t("tooltip.transferring").arg(Model.noMarkup(root.drive.transferLabel, 80))
      : (root.drive.signedOut ? strings.t("tooltip.signedOut") : strings.t("tooltip"))
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.MiddleButton) root.drive.refresh()
      else root.toggle()
    }
  }

  // ---------------------------------------------------------------- panel

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Commons.Style.space(420))
    contentHeight: panel.fittedContentHeight(
      top.implicitHeight + (list.count > 0 ? Commons.Style.space(8) + list.contentHeight : 0),
      Commons.Style.space(620))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onMoveRequested: function(dx, dy) {
        if (dy !== 0) root.moveCursor(dy)
        else if (dx < 0) root.goUp()
        else if (root.selected && (root.drive.atTop || root.selected.isFolder)) root.openEntry(root.selected)
      }
      onActivateRequested: root.activate()
      onDeleteRequested: root.trashEntry(root.selected)
      onCloseRequested: root.confirmUid !== "" ? root.confirmUid = "" : root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(text) { root.handleTextKey(text) }

      Column {
        id: top
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: Commons.Style.space(10)

        Item {
          id: header
          width: parent.width
          implicitHeight: hero.implicitHeight
          // The hero's trailingControl resolves `root` to PanelHero, so panel
          // state is reached through this wrapper instead.
          readonly property bool canGoUp: !root.drive.atTop
          readonly property bool canUpload: root.drive.writable && root.usable
          readonly property bool canRefresh: root.usable
          readonly property string backLabel: strings.t("action.back")
          readonly property string uploadLabel: strings.t("action.upload")
          readonly property string refreshLabel: strings.t("action.refresh")
          function back() { root.goUp() }
          function upload() { root.drive.chooseUpload() }
          function refresh() { root.drive.refresh() }

          PanelHero {
            id: hero
            width: parent.width
            title: strings.t("title")
            meta: root.heroMeta
            detail: root.heroDetail
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconOpacity: root.usable ? 1.0 : 0.5

            iconComponent: Component {
              Text {
                textFormat: Text.PlainText
                text: "\u{F0163}"
                color: hero.foreground
                font.family: hero.fontFamily
                font.pixelSize: Commons.Style.font.display
              }
            }

            trailingControl: Component {
              Row {
                spacing: Commons.Style.space(6)

                PanelActionButton {
                  visible: header.canGoUp
                  iconText: "\u{F004D}"
                  tooltipText: header.backLabel
                  foreground: hero.foreground
                  fontFamily: hero.fontFamily
                  onClicked: header.back()
                }

                PanelActionButton {
                  visible: header.canUpload
                  iconText: "\u{F0552}"
                  tooltipText: header.uploadLabel
                  foreground: hero.foreground
                  fontFamily: hero.fontFamily
                  onClicked: header.upload()
                }

                PanelActionButton {
                  visible: header.canRefresh
                  iconText: "\u{F0450}"
                  tooltipText: header.refreshLabel
                  foreground: hero.foreground
                  fontFamily: hero.fontFamily
                  onClicked: header.refresh()
                }
              }
            }
          }
        }

        NoticeRow {
          visible: root.statusText !== ""
          message: root.statusText
          textColor: root.statusIsError ? root.urgent : root.dim
        }

        NoticeRow {
          visible: root.confirmUid !== "" && root.selected !== null
          message: root.selected ? strings.t("notice.confirmTrash").arg(root.selected.name || root.selected.uid) : ""
          textColor: root.urgent
        }

        NoticeRow {
          visible: root.drive.checked && !root.drive.installed
          message: strings.t("notice.missing")
        }

        NoticeRow {
          visible: root.drive.installed && root.drive.signedOut
          message: root.drive.signingIn ? strings.t("notice.signingIn") : strings.t("notice.signedOut")
        }

        ActionRow {
          visible: root.drive.installed && root.drive.signedOut
          icon: root.drive.signingIn ? "\u{F0156}" : "\u{F0342}"
          label: root.drive.signingIn ? strings.t("action.cancel") : strings.t("action.signIn")
          onTriggered: root.activate()
        }

        NoticeRow {
          visible: root.drive.installed && root.drive.signedOut
          message: strings.t("notice.thirdParty")
        }

        NoticeRow {
          visible: root.usable && !root.drive.atTop && root.drive.listed && root.drive.items.length === 0
          message: strings.t("notice.empty")
        }

        NoticeRow {
          visible: root.usable && !root.drive.atTop && root.drive.truncated
          message: strings.t("notice.truncated").arg(Commons.I18n.formatNumber(Model.MAX_ITEMS))
        }

        PanelSeparator {
          visible: list.count > 0
          foreground: root.foreground
        }
      }

      ListView {
        id: list
        anchors.top: top.bottom
        anchors.topMargin: Commons.Style.space(8)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        visible: count > 0
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: root.usable ? root.entries : []
        spacing: Commons.Style.space(2)
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        delegate: EntryRow {
          required property var modelData
          required property int index
          width: list.width
          entry: modelData
          rowIndex: index
        }
      }
    }
  }

  // ------------------------------------------------------------ row types

  component NoticeRow: Item {
    property string message: ""
    property color textColor: root.dim
    width: parent ? parent.width : 0
    implicitHeight: visible ? noticeText.implicitHeight + Commons.Style.space(4) : 0

    Text {
      id: noticeText
      textFormat: Text.PlainText
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      text: parent.message
      color: parent.textColor
      font.family: root.fontFamily
      font.pixelSize: Commons.Style.font.bodySmall
      wrapMode: Text.Wrap
    }
  }

  component ActionRow: CursorSurface {
    id: actionRow
    property string icon: ""
    property string label: ""
    signal triggered()

    width: parent ? parent.width : 0
    hasCursor: actionHover.hovered
    foreground: root.foreground
    accent: root.accent
    bordered: true
    implicitHeight: Commons.Style.spacing.popupRowHeight

    HoverHandler { id: actionHover }
    TapHandler { onTapped: actionRow.triggered() }

    RowLayout {
      anchors.fill: parent
      anchors.leftMargin: Commons.Style.spacing.rowPaddingX
      anchors.rightMargin: Commons.Style.spacing.rowPaddingX
      spacing: Commons.Style.space(10)

      Text {
        textFormat: Text.PlainText
        text: actionRow.icon
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Commons.Style.font.iconSmall
      }

      Text {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        text: actionRow.label
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Commons.Style.font.body
        elide: Text.ElideRight
      }
    }
  }

  component EntryRow: CursorSurface {
    id: entryRow
    property var entry: null
    property int rowIndex: 0

    readonly property bool isSection: root.drive.atTop
    readonly property bool isFolder: isSection || (entry && entry.isFolder === true)
    readonly property bool isCurrent: root.cursorActive && root.cursor === rowIndex
    readonly property string title: !entry ? ""
      : isSection ? strings.t("section." + entry.path)
      : (entry.name || entry.uid)
    readonly property string detail: !entry || isSection || isFolder ? ""
      : Model.formatBytes(entry.size) + (entry.modified > 0
        ? " · " + new Date(entry.modified).toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), Locale.ShortFormat)
        : "")

    hasCursor: isCurrent
    foreground: root.foreground
    accent: root.accent
    implicitHeight: Commons.Style.spacing.popupRowHeight

    function focusRow() { root.cursor = rowIndex; root.cursorActive = true }

    HoverHandler { onHoveredChanged: if (hovered) entryRow.focusRow() }
    TapHandler { onTapped: root.openEntry(entryRow.entry) }

    RowLayout {
      anchors.fill: parent
      anchors.leftMargin: Commons.Style.spacing.rowPaddingX
      anchors.rightMargin: Commons.Style.spacing.rowPaddingX
      spacing: Commons.Style.space(10)

      Text {
        textFormat: Text.PlainText
        text: entryRow.isSection && entryRow.entry ? entryRow.entry.icon
          : (entryRow.isFolder ? "\u{F0256}" : "\u{F0224}")
        color: entryRow.isFolder ? root.foreground : root.dim
        font.family: root.fontFamily
        font.pixelSize: Commons.Style.font.iconSmall
        // Glyphs differ in width; a fixed slot keeps the names in one column.
        Layout.preferredWidth: Commons.Style.space(16)
        horizontalAlignment: Text.AlignHCenter
      }

      Text {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        text: entryRow.title
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Commons.Style.font.body
        elide: Text.ElideMiddle
      }

      Text {
        textFormat: Text.PlainText
        visible: text !== "" && !entryRow.isCurrent
        text: entryRow.detail
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Commons.Style.font.caption
      }

      PanelActionButton {
        visible: entryRow.isCurrent && !entryRow.isSection
        iconText: "\u{F01DA}"
        tooltipText: strings.t("action.download")
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: root.downloadEntry(entryRow.entry)
      }

      PanelActionButton {
        visible: entryRow.isCurrent && !entryRow.isSection && root.drive.canTrash
        iconText: "\u{F0A7A}"
        tooltipText: strings.t("action.trash")
        foreground: root.foreground
        hoverColor: root.urgent
        fontFamily: root.fontFamily
        onClicked: root.trashEntry(entryRow.entry)
      }

      Text {
        textFormat: Text.PlainText
        visible: entryRow.isFolder && (entryRow.isSection || !entryRow.isCurrent)
        text: "\u{F0142}"
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Commons.Style.font.iconSmall
      }
    }
  }
}
