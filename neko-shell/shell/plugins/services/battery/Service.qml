import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.UPower
import "BatteryModel.js" as BatteryModel

Item {
  id: root

  property var shell: null
  property string nekoPath: Quickshell.env("NEKO_PATH")

  readonly property int batteryThreshold: 10
  property string pendingPowerSource: ""
  property string activePowerProfile: ""
  readonly property bool powerSaverOnBattery: UPower.onBattery && activePowerProfile === "power-saver"

  PersistentProperties {
    id: persisted
    reloadableId: "neko-battery"
    property bool notifiedLowBattery: false
  }

  function batteryPercentage() {
    return BatteryModel.batteryPercentage(UPower.displayDevice)
  }

  function isDischarging() {
    return BatteryModel.isDischarging(UPower.displayDevice, UPower.onBattery, UPowerDeviceState.Discharging)
  }

  function checkBattery() {
    var state = BatteryModel.shouldWarnLowBattery(UPower.displayDevice, UPower.onBattery, UPowerDeviceState.Discharging, batteryThreshold, persisted.notifiedLowBattery)
    persisted.notifiedLowBattery = state.notifiedLowBattery
    if (state.notify) sendLowBatteryWarning(state.level)
  }

  function sendLowBatteryWarning(level) {
    if (warningProcess.running) return
    warningProcess.command = [
      "neko-battery-low",
      String(level)
    ]
    warningProcess.running = true
  }

  function applyPowerProfile() {
    pendingPowerSource = UPower.onBattery ? "battery" : "ac"
    if (!powerProfileProcess.running) runPendingPowerProfile()
  }

  function syncPowerAndDisplays() {
    powerSyncDebounce.restart()
  }

  function runPendingPowerProfile() {
    powerProfileProcess.command = ["neko-powerprofiles-set", pendingPowerSource]
    pendingPowerSource = ""
    powerProfileProcess.running = true
  }

  function refreshPowerProfile() {
    if (!powerProfileReadProcess.running) powerProfileReadProcess.running = true
  }

  function parseActiveProfile(text) {
    // busctl --json=short prints {"type":"s","data":"balanced"}; an empty or
    // malformed reply (daemon not running) reads as no active profile.
    try {
      return String(JSON.parse(text).data || "").trim()
    } catch (e) {
      return ""
    }
  }

  Process { id: warningProcess }

  Process {
    id: powerSyncProcess
    command: ["neko-power-sync"]
  }

  Timer {
    id: powerSyncDebounce
    interval: 250
    repeat: false
    onTriggered: {
      if (!powerSyncProcess.running) powerSyncProcess.running = true
    }
  }

  Process {
    id: powerProfileProcess
    onExited: {
      if (root.pendingPowerSource !== "") root.runPendingPowerProfile()
      root.refreshPowerProfile()
    }
  }

  Process {
    id: powerProfileReadProcess
    // Read the property straight from the daemon rather than via
    // `powerprofilesctl get`. That is a PyGObject script, and spawning a Python
    // interpreter for it every two seconds trips a CPython 3.14 shutdown race
    // (python/cpython#124619): the GLib D-Bus worker thread re-enters the
    // interpreter after finalization and the process dies with SIGSEGV,
    // leaving a core dump and a crash notification behind roughly daily.
    command: ["busctl", "--json=short", "get-property", "net.hadess.PowerProfiles", "/net/hadess/PowerProfiles", "net.hadess.PowerProfiles", "ActiveProfile"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.activePowerProfile = root.parseActiveProfile(text)
    }
  }

  // Subscribe to PowerProfiles PropertiesChanged signals via gdbus monitor so
  // profile switches reflect immediately with zero idle polling wakeups.
  Process {
    id: powerProfileMonitor
    running: true
    command: ["setpriv", "--pdeathsig", "TERM", "gdbus", "monitor", "--system", "--dest", "net.hadess.PowerProfiles", "--object-path", "/net/hadess/PowerProfiles"]
    stdout: SplitParser {
      onRead: function(line) {
        if (String(line || "").indexOf("ActiveProfile") !== -1) powerProfileRefreshDebounce.restart()
      }
    }
    onExited: powerProfileMonitorRewatch.restart()
  }

  Timer {
    id: powerProfileRefreshDebounce
    interval: 150
    repeat: false
    onTriggered: root.refreshPowerProfile()
  }

  Timer {
    id: powerProfileMonitorRewatch
    interval: 10000
    repeat: false
    onTriggered: powerProfileMonitor.running = true
  }

  Timer {
    // Low-frequency safety net only when the D-Bus signal monitor is not active.
    interval: 60000
    running: !powerProfileMonitor.running
    repeat: true
    onTriggered: root.refreshPowerProfile()
  }

  Timer {
    interval: 30000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.checkBattery()
  }

  Connections {
    target: UPower
    function onOnBatteryChanged() {
      root.checkBattery()
      root.applyPowerProfile()
      root.refreshPowerProfile()
      root.syncPowerAndDisplays()
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = String(event && event.name ? event.name : "")
      if (name === "monitoradded" || name === "monitoraddedv2" || name === "monitorremoved" || name === "monitorremovedv2") {
        root.syncPowerAndDisplays()
      }
    }
  }

  Component.onCompleted: {
    root.refreshPowerProfile()
    root.syncPowerAndDisplays()
  }
}
