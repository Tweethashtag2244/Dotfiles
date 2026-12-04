import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

// System monitor: on the bar, CPU use, CPU temperature and memory as rings
// filling clockwise around their icons, read from /proc and the CPU's sensor
// every two seconds without starting a process. A click opens the details:
// every core, the temperatures, memory and swap, disks, network, power and
// the busiest processes, from neko-system-stats --details while it's open.
Panel {
  id: root
  moduleName: "neko.system-monitor"
  ipcTarget: "neko.system-monitor"
  manageIpc: false

  readonly property color foreground: NekoColor.popups.text
  readonly property color dim: Util.alpha(foreground, 0.6)
  readonly property color accent: NekoColor.accent
  readonly property color urgent: NekoColor.urgent
  readonly property string fontFamily: Style.font.family

  // ---------- The bar's figures ----------
  property real cpu: 0
  property real temperature: 0
  property real memoryUsed: 0
  property real memoryTotal: 0
  readonly property real memory: memoryTotal > 0 ? memoryUsed / memoryTotal * 100 : 0
  property var lastCpu: null
  property string temperatureFile: ""

  // ---------- The panel's details ----------
  property var details: null
  property var previous: null
  // Per core use in percent, and network bytes a second, from two reads
  property var coreUse: []
  property real receiving: 0
  property real sending: 0

  function levelColor(value, warning, critical) {
    if (value >= critical) return urgent
    if (value >= warning) return Qt.tint(accent, Util.alpha(urgent, 0.55))
    return accent
  }

  function gib(kib) {
    return (kib / 1024 / 1024).toFixed(1)
  }

  function bytes(n) {
    var units = ["B", "KB", "MB", "GB", "TB"]
    var i = 0
    while (n >= 1000 && i < units.length - 1) { n /= 1000; i++ }
    return (i === 0 ? Math.round(n) : n.toFixed(n < 10 ? 1 : 0)) + " " + units[i]
  }

  function duration(seconds) {
    var days = Math.floor(seconds / 86400)
    var hours = Math.floor(seconds % 86400 / 3600)
    var minutes = Math.floor(seconds % 3600 / 60)
    return (days > 0 ? days + "d " : "") + (days > 0 || hours > 0 ? hours + "h " : "") + minutes + "m"
  }

  function readCpu(text) {
    var fields = String(text).split("\n")[0].trim().split(/\s+/).slice(1).map(Number)
    if (fields.length < 4) return
    var idle = fields[3] + (fields[4] || 0)
    var total = fields.reduce(function(sum, n) { return sum + n }, 0)
    if (lastCpu && total > lastCpu.total) cpu = 100 * (1 - (idle - lastCpu.idle) / (total - lastCpu.total))
    lastCpu = { idle: idle, total: total }
  }

  function readMemory(text) {
    var total = /MemTotal:\s+(\d+)/.exec(text)
    var available = /MemAvailable:\s+(\d+)/.exec(text)
    if (!total || !available) return
    memoryTotal = Number(total[1])
    memoryUsed = memoryTotal - Number(available[1])
  }

  function readDetails(text) {
    var next
    try { next = JSON.parse(String(text || "")) } catch (e) { return }
    if (!next || !next.cpus) return
    if (previous) {
      var use = []
      for (var i = 1; i < next.cpus.length && i < previous.cpus.length; i++) {
        var idle = next.cpus[i][0] - previous.cpus[i][0]
        var total = next.cpus[i][1] - previous.cpus[i][1]
        use.push(total > 0 ? Math.max(0, Math.min(100, 100 * (1 - idle / total))) : 0)
      }
      coreUse = use
      var seconds = (next.time - previous.time) / 1000
      if (seconds > 0) {
        receiving = Math.max(0, (next.network.rx - previous.network.rx) / seconds)
        sending = Math.max(0, (next.network.tx - previous.network.tx) / seconds)
      }
    }
    previous = next
    details = next
    if (Array.isArray(next.gpus)) {
      root.gpus = next.gpus
      var foundIgpu = null
      var foundDgpu = null
      for (var g = 0; g < next.gpus.length; g++) {
        var entry = next.gpus[g]
        if (!entry) continue
        if (entry.kind === "dgpu") foundDgpu = entry
        else if (!foundIgpu) foundIgpu = entry
      }
      root.gpu = foundIgpu || (next.gpus.length > 0 ? next.gpus[0] : null)
      root.dgpu = foundDgpu
      root.gpuChecked = true
    } else if (next.gpu !== undefined) {
      root.gpu = next.gpu
      root.gpus = next.gpu ? [next.gpu] : []
      root.gpuChecked = true
    }
  }

  // Temperatures by what they belong to, hottest core in place of each core
  readonly property var temperatures: {
    if (!details) return []
    var names = { k10temp: "CPU", zenpower: "CPU", coretemp: "CPU", amdgpu: "iGPU", nvme: "SSD", mt7921_phy0: "Wi-Fi", iwlwifi_1: "Wi-Fi", iwlwifi: "Wi-Fi", acpitz: "Board" }
    var list = [], cores = []
    for (var i = 0; i < details.temps.length; i++) {
      var t = details.temps[i]
      if (/^Core \d+/.test(t.label)) { cores.push(t.value); continue }
      if (t.sensor === "nvme" && t.label !== "Composite" && t.label !== "") continue
      var name = names[t.sensor] || t.sensor
      if (/^Package/.test(t.label)) name = "CPU package"
      if (list.some(function(entry) { return entry.name === name })) continue
      list.push({ name: name, value: t.value })
    }
    if (cores.length > 0) list.push({ name: "Hottest core", value: Math.max.apply(null, cores) })
    if (root.dgpu && root.dgpu.temp !== null && root.dgpu.temp !== undefined) {
      list.push({ name: root.shortGpuName(root.dgpu.name), value: root.dgpu.temp })
    }
    // The CPU first, then the rest as the sensors come
    var order = ["CPU package", "Hottest core", "CPU"]
    return list.sort(function(a, b) {
      var x = order.indexOf(a.name), y = order.indexOf(b.name)
      return (x < 0 ? order.length : x) - (y < 0 ? order.length : y)
    })
  }

  function shortGpuName(raw) {
    return String(raw || "")
      .replace(/^NVIDIA GeForce /, "")
      .replace(/ Laptop GPU$/, "")
      .replace(/^AMD Radeon /, "")
  }

  function formatWatts(w) {
    var v = Number(w)
    if (!isFinite(v)) return ""
    return (v < 10 ? v.toFixed(1) : Math.round(v)) + " W"
  }

  readonly property real averageFreq: {
    if (!details || details.freqs.length === 0) return 0
    return details.freqs.reduce(function(sum, n) { return sum + n }, 0) / details.freqs.length
  }

  readonly property var memoryDetails: details ? details.memory : ({})
  readonly property real memoryCache: details ? (memoryDetails.Cached + memoryDetails.Buffers + memoryDetails.SReclaimable - memoryDetails.Shmem) : 0

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight
  // The rings round off the capsule's ends themselves, so it needs no padding
  readonly property bool capsulePadded: false

  FileView {
    id: statFile
    path: "/proc/stat"
    onLoaded: root.readCpu(text())
  }
  FileView {
    id: memoryFile
    path: "/proc/meminfo"
    onLoaded: root.readMemory(text())
  }
  FileView {
    id: temperatureReader
    path: root.temperatureFile
    onLoaded: root.temperature = Number(String(text()).trim()) / 1000 || 0
  }

  Process {
    running: true
    command: ["neko-system-stats", "--cpu-temperature-file"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.temperatureFile = String(text || "").trim()
    }
  }

  // Graphics cards: read AMD iGPU busy% and NVIDIA PCI runtime_status straight
  // from sysfs via zero-fork FileView so a sleeping/D3cold dGPU is never woken.
  // Only when the dGPU's runtime_status is "active" do we query live stats and
  // display the dGPU ring and panel card.
  property var gpu: null
  property var gpus: []
  property var dgpu: null
  property bool gpuChecked: false
  property string gpuBusyFile: ""
  property bool gpuBusyProbed: false
  property real gpuDirectUse: -1
  property string dgpuStatusFile: ""
  property bool dgpuPciActive: false
  readonly property bool gpuVisible: root.gpuDirectUse >= 0 || (!!root.gpu && root.gpu.use !== null)
  readonly property real gpuUse: root.gpuDirectUse >= 0 ? root.gpuDirectUse : (gpu && gpu.use !== null ? gpu.use : 0)
  readonly property bool dgpuVisible: root.dgpuPciActive && !!root.dgpu
  readonly property real dgpuVramPct: root.dgpu && root.dgpu.vramTotal > 0 ? (root.dgpu.vramUsed / root.dgpu.vramTotal * 100) : 0
  readonly property real dgpuUse: root.dgpu && root.dgpu.use !== null ? root.dgpu.use : 0
  // On the bar ring, show compute load when busy or VRAM residency when a model is loaded idle.
  readonly property real dgpuBarFill: Math.max(root.dgpuUse, root.dgpuVramPct)
  readonly property var activeGpus: {
    if (Array.isArray(root.gpus) && root.gpus.length > 0) {
      var out = []
      for (var i = 0; i < root.gpus.length; i++) {
        var g = root.gpus[i]
        if (!g) continue
        if (g.kind === "dgpu" && !root.dgpuPciActive) continue
        out.push(g)
      }
      return out
    }
    return root.gpu ? [root.gpu] : []
  }

  FileView {
    id: gpuBusyReader
    path: root.gpuBusyFile
    onLoaded: {
      var v = Number(String(text()).trim())
      if (isFinite(v)) root.gpuDirectUse = Math.max(0, Math.min(100, v))
    }
  }

  FileView {
    id: dgpuStatusReader
    path: root.dgpuStatusFile
    onLoaded: {
      var st = String(text()).trim()
      var active = (st === "active")
      root.dgpuPciActive = active
      if (!active) {
        root.dgpu = null
      } else if (!root.opened && !dgpuProc.running) {
        dgpuProc.running = true
      }
    }
  }

  Process {
    running: true
    command: ["neko-system-stats", "--gpu-busy-file"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.gpuBusyFile = String(text || "").trim()
        root.gpuBusyProbed = true
        if (root.gpuBusyFile) gpuBusyReader.reload()
        else if (!gpuProc.running) gpuProc.running = true
      }
    }
  }

  Process {
    running: true
    command: ["neko-system-stats", "--dgpu-status-file"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.dgpuStatusFile = String(text || "").trim()
        if (root.dgpuStatusFile) dgpuStatusReader.reload()
      }
    }
  }

  Process {
    id: gpuProc
    command: ["neko-system-stats", "--gpu"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try { root.gpu = JSON.parse(String(text || "null")) } catch (error) { root.gpu = null }
        root.gpuChecked = true
      }
    }
  }

  Process {
    id: dgpuProc
    command: ["neko-system-stats", "--dgpu"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (!root.dgpuPciActive) {
          root.dgpu = null
          return
        }
        try { root.dgpu = JSON.parse(String(text || "null")) } catch (error) { root.dgpu = null }
      }
    }
  }

  readonly property string screenName: root.QsWindow.window && root.QsWindow.window.screen ? root.QsWindow.window.screen.name : ""
  readonly property bool barOccluded: !root.opened && (Island.isFullscreen(root.screenName) || !!(root.bar && root.bar.barHidden))

  Timer {
    interval: root.opened ? 2000 : 3000
    running: root.visible && !root.barOccluded
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      statFile.reload()
      memoryFile.reload()
      if (root.temperatureFile) temperatureReader.reload()
      if (root.gpuBusyFile) gpuBusyReader.reload()
      else if (root.gpuBusyProbed && (!root.gpuChecked || root.gpu) && !gpuProc.running) gpuProc.running = true
      if (root.dgpuStatusFile) dgpuStatusReader.reload()
      if (root.opened && !detailsProc.running) detailsProc.running = true
    }
  }

  // The details are read once at startup and whenever the pointer comes to
  // the widget (see Bar's prefetch), and kept between opens, so the panel
  // opens on the last figures and updates them in place instead of opening
  // empty and growing
  function prefetch() {
    if (!detailsProc.running) detailsProc.running = true
  }

  onOpenedChanged: if (opened) prefetch()
  Component.onCompleted: prefetch()

  Process {
    id: detailsProc
    command: ["neko-system-stats", "--details"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.readDetails(text)
    }
    // The first read only sets the counters; the second gives the rates
    onExited: if (root.coreUse.length === 0 && root.previous) running = true
  }

  // ---------- On the bar ----------
  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    hasVisualContent: true
    fixedWidth: rings.implicitWidth + Style.space(14)
    tooltipText: ""
    onPressed: function(b) {
      if (b === Qt.MiddleButton) root.bar.run("neko-launch-tui btop")
      else root.toggle()
    }

    Row {
      id: rings
      anchors.centerIn: parent
      spacing: Style.space(6)

      Ring { icon: "󰻠"; value: root.cpu / 100; tint: root.levelColor(root.cpu, 80, 90) }
      Ring { icon: "󰔏"; value: root.temperature / 100; tint: root.levelColor(root.temperature, 70, 80) }
      Ring { icon: "󰍛"; value: root.memory / 100; tint: root.levelColor(root.memory, 80, 90) }
      Ring { visible: root.gpuVisible; icon: "󰢮"; value: root.gpuUse / 100; tint: root.levelColor(root.gpuUse, 80, 90) }
      Ring { visible: root.dgpuVisible; icon: "󰾲"; value: root.dgpuBarFill / 100; tint: root.levelColor(root.dgpuUse, 80, 90) }
    }
  }

  // ---------- The details ----------
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      ColumnLayout {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(12)

        // Header: up how long, and btop
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(10)
          ColumnLayout {
            Layout.fillWidth: true
            spacing: 0
            Text {
              text: "System"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.weight: Font.DemiBold
            }
            Caption {
              Layout.fillWidth: true
              text: root.details ? "Up " + root.duration(root.details.uptime) + "  ·  load " + root.details.load.map(function(n) { return n.toFixed(2) }).join("  ") : ""
            }
          }
          PanelActionButton {
            iconText: "󰄪"
            tooltipText: "Open btop"
            foreground: root.foreground
            onClicked: {
              root.bar.run("neko-launch-tui btop")
              root.close()
            }
          }
        }

        // CPU: the total, then a bar per core
        Section { title: "CPU"; value: Math.round(root.cpu) + "%"; tint: root.levelColor(root.cpu, 80, 90) }
        RowLayout {
          Layout.fillWidth: true
          Layout.topMargin: -Style.space(8)
          Caption {
            Layout.fillWidth: true
            text: root.details ? root.details.freqs.length + " threads, " + (root.averageFreq / 1000).toFixed(2) + " GHz on average" : ""
          }

        }
        Row {
          id: cores
          Layout.fillWidth: true
          Layout.preferredWidth: column.width
          Layout.preferredHeight: Style.space(64)
          spacing: Style.space(4)
          readonly property int count: Math.max(1, root.coreUse.length || (root.details ? root.details.freqs.length : 1))

          Repeater {
            model: root.coreUse.length > 0 ? root.coreUse : (root.details ? root.details.freqs.map(function() { return 0 }) : [])

            Column {
              required property var modelData
              required property int index
              width: Math.floor((column.width - cores.spacing * (cores.count - 1)) / cores.count)
              spacing: Style.space(3)

              Rectangle {
                width: parent.width
                height: Style.space(48)
                radius: Style.space(4)
                color: Util.alpha(root.foreground, 0.1)

                Rectangle {
                  anchors.bottom: parent.bottom
                  width: parent.width
                  height: Math.max(parent.radius, parent.height * modelData / 100)
                  radius: parent.radius
                  color: root.levelColor(modelData, 80, 90)
                  Behavior on height { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                }
              }
              Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: Math.round(modelData)
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }
          }
        }

        PanelSeparator { foreground: root.foreground; Layout.fillWidth: true }

        // Temperatures
        Section { title: "Temperatures"; value: Math.round(root.temperature) + "°C"; tint: root.levelColor(root.temperature, 70, 80) }
        GridLayout {
          Layout.fillWidth: true
          columns: 2
          columnSpacing: Style.space(20)
          rowSpacing: Style.space(4)
          Repeater {
            model: root.temperatures
            RowLayout {
              required property var modelData
              Layout.fillWidth: true
              Layout.preferredWidth: 1
              Caption { Layout.fillWidth: true; text: modelData.name }
              Text {
                text: Math.round(modelData.value) + "°C"
                color: modelData.value >= 70 ? root.levelColor(modelData.value, 70, 80) : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }
            }
          }
        }

        PanelSeparator { foreground: root.foreground; Layout.fillWidth: true }

        // Memory: used, then cache, on one bar; swap below
        Section { title: "Memory"; value: Math.round(root.memory) + "%"; tint: root.levelColor(root.memory, 80, 90) }
        Meter {
          Layout.fillWidth: true
          value: root.memoryTotal > 0 ? root.memoryUsed / root.memoryTotal : 0
          extra: root.memoryTotal > 0 ? root.memoryCache / root.memoryTotal : 0
          tint: root.levelColor(root.memory, 80, 90)
        }
        RowLayout {
          Layout.fillWidth: true
          Caption {
            Layout.fillWidth: true
            text: root.gib(root.memoryUsed) + " of " + root.gib(root.memoryTotal) + " GiB used"
          }
          Caption {
            visible: !!root.details
            text: root.details ? root.gib(root.memoryCache) + " GiB cache, " + root.gib(root.memoryDetails.MemAvailable) + " free" : ""
          }
        }
        RowLayout {
          Layout.fillWidth: true
          visible: !!root.details && root.memoryDetails.SwapTotal > 0
          spacing: Style.space(10)
          Caption { text: "Swap" }
          Meter {
            Layout.fillWidth: true
            value: root.details && root.memoryDetails.SwapTotal > 0 ? 1 - root.memoryDetails.SwapFree / root.memoryDetails.SwapTotal : 0
            tint: root.accent
          }
          Caption {
            text: root.details ? root.gib(root.memoryDetails.SwapTotal - root.memoryDetails.SwapFree) + " of " + root.gib(root.memoryDetails.SwapTotal) + " GiB" : ""
          }
        }

        PanelSeparator { foreground: root.foreground; Layout.fillWidth: true }

        // Discrete GPU (e.g. RTX 4060): shown ONLY when awake and in use, hidden cleanly in D3cold.
        GpuCard {
          visible: root.dgpuVisible
          card: root.dgpu
          useOverride: -1
        }

        // Integrated GPU (e.g. AMD Radeon 780M): always shown via zero-wake sysfs.
        GpuCard {
          visible: !!root.gpu
          card: root.gpu
          useOverride: root.gpuDirectUse
        }

        // Disks, one per filesystem
        Section { title: "Disks" }
        Repeater {
          model: root.details ? root.details.disks : []
          ColumnLayout {
            required property var modelData
            Layout.fillWidth: true
            spacing: Style.space(4)
            RowLayout {
              Layout.fillWidth: true
              Text {
                Layout.fillWidth: true
                text: modelData.mount === "/" ? "System" : modelData.mount === "/home" ? "Home" : modelData.mount
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                elide: Text.ElideMiddle
              }
              Caption { text: root.bytes(modelData.used) + " of " + root.bytes(modelData.size) }
            }
            Meter {
              Layout.fillWidth: true
              value: modelData.size > 0 ? modelData.used / modelData.size : 0
              tint: root.levelColor(modelData.size > 0 ? modelData.used / modelData.size * 100 : 0, 80, 90)
            }
          }
        }

        PanelSeparator { foreground: root.foreground; Layout.fillWidth: true }

        // Network and power
        GridLayout {
          Layout.fillWidth: true
          columns: 2
          columnSpacing: Style.space(20)
          rowSpacing: Style.space(4)
          Figure { label: "Download"; value: root.bytes(root.receiving) + "/s" }
          Figure { label: "Upload"; value: root.bytes(root.sending) + "/s" }
          Figure { visible: !!root.details && root.details.power !== null; label: "Battery draw"; value: root.details && root.details.power !== null ? root.details.power.toFixed(1) + " W" : "" }
          Figure { label: "Received"; value: root.details ? root.bytes(root.details.network.rx) : "" }
        }

        PanelSeparator { foreground: root.foreground; Layout.fillWidth: true }

        // The busiest processes right now
        Section { title: "Busiest" }
        Repeater {
          model: root.details ? root.details.procs : []
          RowLayout {
            required property var modelData
            Layout.fillWidth: true
            spacing: Style.space(10)
            Text {
              Layout.fillWidth: true
              text: modelData.name
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideRight
            }
            Caption { text: modelData.cpu.toFixed(1) + "% CPU" }
            Caption {
              Layout.preferredWidth: Style.space(70)
              horizontalAlignment: Text.AlignRight
              text: modelData.memory.toFixed(1) + "% RAM"
            }
          }
        }
      }
    }
  }

  // A ring filling clockwise from the top around an icon
  component Ring: Item {
    id: ring
    property string icon: ""
    property real value: 0
    property color tint: root.accent
    property real shown: Math.round(Math.max(0, Math.min(1, value)) * 100) / 100
    // Inside the capsule behind the widget, with a little to spare
    readonly property real size: root.bar ? root.bar.barSize - 2 * Style.bar.capsuleInset - 4 : 22
    readonly property real stroke: Math.max(2, size / 10)

    width: size
    height: size

    Behavior on shown { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

    Shape {
      anchors.fill: parent
      preferredRendererType: Shape.CurveRenderer

      ShapePath {
        strokeColor: Util.alpha(button.foreground, 0.2)
        strokeWidth: ring.stroke
        fillColor: "transparent"
        PathAngleArc {
          centerX: ring.size / 2
          centerY: ring.size / 2
          radiusX: (ring.size - ring.stroke) / 2
          radiusY: radiusX
          startAngle: 0
          sweepAngle: 360
        }
      }
      ShapePath {
        strokeColor: ring.tint
        strokeWidth: ring.stroke
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathAngleArc {
          centerX: ring.size / 2
          centerY: ring.size / 2
          radiusX: (ring.size - ring.stroke) / 2
          radiusY: radiusX
          startAngle: -90
          sweepAngle: 360 * ring.shown
        }
      }
    }

    Text {
      anchors.centerIn: parent
      text: ring.icon
      color: ring.tint === root.accent ? button.foreground : ring.tint
      font.family: button.fontFamily
      // The bar's text size, as far as the inside of the ring allows
      font.pixelSize: Math.min(Style.bar.fontSize, Math.round((ring.size - 2 * ring.stroke) * 0.8))
    }
  }

  // A section's title, with its headline figure on the right
  component Section: RowLayout {
    property string title: ""
    property string value: ""
    property color tint: root.foreground
    Layout.fillWidth: true
    Text {
      Layout.fillWidth: true
      text: parent.title
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.weight: Font.DemiBold
    }
    Text {
      visible: parent.value !== ""
      text: parent.value
      color: parent.tint
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
      font.weight: Font.DemiBold
    }
  }

  // A horizontal meter, with an optional lighter second part after the first
  component Meter: Item {
    property real value: 0
    property real extra: 0
    property color tint: root.accent
    implicitHeight: Style.space(6)

    Rectangle {
      anchors.fill: parent
      radius: height / 2
      color: Util.alpha(root.foreground, 0.1)
    }
    Rectangle {
      height: parent.height
      radius: height / 2
      width: Math.min(parent.width, parent.width * (parent.value + parent.extra))
      color: Util.alpha(parent.tint, 0.35)
      visible: parent.extra > 0
    }
    Rectangle {
      height: parent.height
      radius: height / 2
      width: Math.max(height, parent.width * Math.min(1, parent.value))
      color: parent.tint
      Behavior on width { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
    }
  }

  component Figure: ColumnLayout {
    property string label: ""
    property string value: ""
    Layout.fillWidth: true
    Layout.preferredWidth: 1
    spacing: 0
    Caption { text: parent.label }
    Text {
      text: parent.value
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
  }

  component GpuCard: ColumnLayout {
    id: gpuBlock
    property var card: null
    property real useOverride: -1
    readonly property real cardUse: useOverride >= 0
      ? useOverride
      : (card && card.use !== null && card.use !== undefined ? card.use : 0)
    readonly property real vramPct: card && card.vramTotal > 0
      ? (card.vramUsed / card.vramTotal * 100)
      : 0
    Layout.fillWidth: true
    spacing: Style.space(8)

    Section {
      title: gpuBlock.card ? "GPU · " + root.shortGpuName(gpuBlock.card.name) : "GPU"
      value: gpuBlock.card && (gpuBlock.card.use !== null || gpuBlock.useOverride >= 0)
        ? Math.round(gpuBlock.cardUse) + "%"
        : ""
      tint: root.levelColor(gpuBlock.cardUse, 80, 90)
    }
    Meter {
      Layout.fillWidth: true
      visible: !!gpuBlock.card && gpuBlock.card.vramTotal > 0
      value: gpuBlock.card && gpuBlock.card.vramTotal > 0 ? gpuBlock.card.vramUsed / gpuBlock.card.vramTotal : 0
      tint: root.levelColor(gpuBlock.vramPct, 85, 95)
    }
    RowLayout {
      Layout.fillWidth: true
      Figure {
        Layout.minimumWidth: Style.space(170)
        visible: !!gpuBlock.card && gpuBlock.card.vramTotal > 0
        label: "Video memory"
        value: gpuBlock.card && gpuBlock.card.vramTotal > 0
          ? (gpuBlock.card.vramUsed / 1024).toFixed(1) + " of " + (gpuBlock.card.vramTotal / 1024).toFixed(gpuBlock.card.vramTotal < 1024 ? 1 : 0) + " GiB"
          : ""
      }
      Figure {
        Layout.minimumWidth: Style.space(170)
        visible: !!gpuBlock.card && gpuBlock.card.temp !== null && gpuBlock.card.temp !== undefined
        label: "Temperature"
        value: gpuBlock.card && gpuBlock.card.temp !== null && gpuBlock.card.temp !== undefined
          ? gpuBlock.card.temp + "°C"
          : ""
      }
    }
    RowLayout {
      Layout.fillWidth: true
      Figure {
        Layout.minimumWidth: Style.space(170)
        visible: !!gpuBlock.card && gpuBlock.card.power !== null && gpuBlock.card.power !== undefined
        label: "Power"
        value: gpuBlock.card && gpuBlock.card.power !== null && gpuBlock.card.power !== undefined
          ? root.formatWatts(gpuBlock.card.power)
          : ""
      }
      Figure {
        Layout.minimumWidth: Style.space(170)
        visible: !!gpuBlock.card && gpuBlock.card.mhz !== null && gpuBlock.card.mhz !== undefined
        label: "Clock"
        value: gpuBlock.card && gpuBlock.card.mhz !== null && gpuBlock.card.mhz !== undefined
          ? gpuBlock.card.mhz + (gpuBlock.card.max ? " / " + gpuBlock.card.max : "") + " MHz"
          : ""
      }
    }
    PanelSeparator { foreground: root.foreground; Layout.fillWidth: true }
  }

  component Caption: Text {
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    elide: Text.ElideRight
  }
}
