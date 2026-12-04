import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Greetd
import Quickshell.Wayland

ShellRoot {
  id: root

  readonly property string targetUser: "evie"
  readonly property string sessionCommand: "/usr/local/bin/neko-hyprland-session"
  readonly property string wallpaperPath: "/etc/greetd/neko-greeter/wallpaper.png"
  readonly property int maxFingerprintAttempts: 5

  // Theme palette matching neko-shell
  readonly property color bgColor: "#0f131c"
  readonly property color cardColor: "#cc121722"
  readonly property color cardBorder: "#3354d6f3"
  readonly property color textColor: "#f2f2f2"
  readonly property color dimColor: "#9ea6bc"
  readonly property color accentColor: "#54d6f3"
  readonly property color errorColor: "#f9515d"
  readonly property string fontFamily: "JetBrainsMono Nerd Font Mono"

  // Starts automatically in fingerprint mode; if PAM skips straight to Password:
  // without ever prompting for a finger, fingerprintSupported flips to false
  // (e.g. user has no enrolled fingers yet) so no broken retry button is shown.
  property bool fingerprintSupported: true
  property bool sawFingerprintPromptThisSession: false
  property bool sawTimeoutThisSession: false
  property string authMode: "fingerprint" // "fingerprint" | "password"
  property int fingerprintFailures: 0
  readonly property bool fingerprintLockedOut: fingerprintFailures >= maxFingerprintAttempts
  readonly property bool fingerprintAvailable: fingerprintSupported && !fingerprintLockedOut
  property bool awaitingPasswordPrompt: false
  property bool submittingPassword: false
  property bool switchingMode: false
  property bool passwordSubmitPending: false
  property bool showPasswordPlain: false
  property string statusMessage: "Touch the fingerprint sensor"
  property bool statusIsError: false
  property string enteredPassword: ""
  property bool launching: false
  property int shakeTrigger: 0
  property int createRetries: 0

  function isMismatchMessage(msg) {
    return /failed to match|not match|didn'?t match|verify-no-match|try again|unknown/i.test(String(msg || ""))
  }

  function isTimeoutMessage(msg) {
    return /timed out|timeout/i.test(String(msg || ""))
  }

  function isFingerprintPrompt(msg) {
    return /finger|fprint|sensor|reader|touch|swipe|place/i.test(String(msg || ""))
  }

  function triggerShake() {
    shakeTrigger += 1
  }

  function startSessionWithMode(mode) {
    if (launching) return
    var effectiveMode = (mode === "fingerprint" && fingerprintAvailable) ? "fingerprint" : "password"
    switchingMode = true
    authMode = effectiveMode
    sawFingerprintPromptThisSession = false
    sawTimeoutThisSession = false
    awaitingPasswordPrompt = false
    submittingPassword = false
    passwordSubmitPending = false
    statusIsError = false
    createRetries = 0

    if (effectiveMode === "fingerprint") {
      var left = Math.max(0, maxFingerprintAttempts - fingerprintFailures)
      statusMessage = fingerprintFailures > 0
        ? "Touch the fingerprint sensor (" + left + " left)"
        : "Touch the fingerprint sensor"
    } else if (fingerprintLockedOut) {
      statusMessage = "Too many fingerprint attempts — enter password"
    } else if (!fingerprintSupported) {
      statusMessage = "No fingerprint enrolled for " + targetUser + " — enter password"
    } else {
      statusMessage = "Enter password"
    }

    if (Greetd.state !== GreetdState.Inactive) {
      Greetd.cancelSession()
    }

    flagProc.wantPassword = (effectiveMode === "password")
    flagProc.running = true
  }

  function requestPasswordOverride() {
    if (launching || authMode === "password") return
    startSessionWithMode("password")
  }

  function requestFingerprintMode() {
    if (launching || !fingerprintAvailable) return
    enteredPassword = ""
    startSessionWithMode("fingerprint")
  }

  function submitPassword() {
    if (launching || submittingPassword) return
    if (enteredPassword.length === 0) return

    if (authMode !== "password") {
      passwordSubmitPending = true
      startSessionWithMode("password")
      return
    }

    if (!awaitingPasswordPrompt) {
      passwordSubmitPending = true
      return
    }

    submittingPassword = true
    passwordSubmitPending = false
    statusIsError = false
    statusMessage = "Checking password..."
    var pwd = enteredPassword
    enteredPassword = ""
    awaitingPasswordPrompt = false
    Greetd.respond(pwd)
  }

  Process {
    id: flagProc
    property bool wantPassword: false
    command: wantPassword
      ? ["sh", "-c", "mkdir -p /run/greetd-state && touch /run/greetd-state/skip-fprint"]
      : ["sh", "-c", "rm -f /run/greetd-state/skip-fprint"]
    onExited: {
      createDelayTimer.restart()
    }
  }

  Timer {
    id: createDelayTimer
    interval: 120
    repeat: false
    onTriggered: {
      if (!Greetd.available) {
        root.switchingMode = false
        root.statusIsError = true
        root.statusMessage = "greetd socket unavailable"
        return
      }
      if (Greetd.state !== GreetdState.Inactive && root.createRetries < 15) {
        root.createRetries += 1
        createDelayTimer.restart()
        return
      }
      root.switchingMode = false
      Greetd.createSession(root.targetUser)
    }
  }

  Timer {
    id: restartAfterFailureTimer
    interval: 550
    repeat: false
    onTriggered: {
      root.startSessionWithMode(root.authMode)
    }
  }

  Process {
    id: powerProc
    property string action: ""
    command: action === "reboot" ? ["systemctl", "reboot"] : ["systemctl", "poweroff"]
  }

  Connections {
    target: Greetd

    function onAuthMessage(message, error, responseRequired, echoResponse) {
      if (root.switchingMode || root.launching) return
      var msg = String(message || "").trim()

      if (responseRequired) {
        // If we started in fingerprint mode and PAM immediately asked for a password
        // without ever prompting for a finger or timing out, no fingerprint is enrolled.
        if (root.authMode === "fingerprint" && !root.sawFingerprintPromptThisSession && !root.sawTimeoutThisSession) {
          root.fingerprintSupported = false
        }
        root.authMode = "password"
        root.awaitingPasswordPrompt = true
        root.submittingPassword = false
        if (root.fingerprintLockedOut) {
          root.statusIsError = true
          root.statusMessage = "Too many fingerprint attempts — enter password"
        } else if (!root.fingerprintSupported) {
          root.statusIsError = false
          root.statusMessage = "No fingerprint enrolled for " + root.targetUser + " — enter password"
        } else if (root.sawTimeoutThisSession) {
          root.statusIsError = false
          root.statusMessage = "Fingerprint timed out — enter password or retry"
        } else if (!root.statusIsError) {
          root.statusMessage = msg.length > 0 && msg.toLowerCase() !== "password:" ? msg : "Enter password"
        }
        if (root.passwordSubmitPending && root.enteredPassword.length > 0) {
          Qt.callLater(root.submitPassword)
        }
        return
      }

      if (root.isMismatchMessage(msg)) {
        root.sawFingerprintPromptThisSession = true
        root.fingerprintFailures += 1
        root.triggerShake()
        root.statusIsError = true
        if (root.fingerprintLockedOut) {
          root.statusMessage = "Too many fingerprint attempts — enter password"
        } else {
          var left = Math.max(0, root.maxFingerprintAttempts - root.fingerprintFailures)
          root.statusMessage = "Fingerprint not recognized (" + left + " left)"
        }
      } else if (root.isTimeoutMessage(msg)) {
        root.sawFingerprintPromptThisSession = true
        root.sawTimeoutThisSession = true
        root.statusIsError = false
        root.statusMessage = "Fingerprint timed out — enter password or retry"
      } else if (root.isFingerprintPrompt(msg)) {
        root.sawFingerprintPromptThisSession = true
        if (!root.statusIsError) {
          var rem = Math.max(0, root.maxFingerprintAttempts - root.fingerprintFailures)
          root.statusMessage = root.fingerprintFailures > 0
            ? "Touch the fingerprint sensor (" + rem + " left)"
            : "Touch the fingerprint sensor"
        }
      } else if (msg.length > 0) {
        root.statusIsError = !!error
        root.statusMessage = msg
      }
    }

    function onAuthFailure(message) {
      if (root.switchingMode || root.launching) return
      root.awaitingPasswordPrompt = false
      root.submittingPassword = false
      root.passwordSubmitPending = false
      root.enteredPassword = ""
      root.triggerShake()
      root.statusIsError = true
      root.statusMessage = root.authMode === "password"
        ? "Incorrect password"
        : "Authentication failed"
      restartAfterFailureTimer.restart()
    }

    function onReadyToLaunch() {
      root.launching = true
      root.statusIsError = false
      root.statusMessage = "Starting Hyprland..."
      Greetd.launch([root.sessionCommand], [], true)
    }

    function onError(err) {
      if (root.switchingMode || root.launching) return
      root.awaitingPasswordPrompt = false
      root.submittingPassword = false
      root.statusIsError = true
      root.statusMessage = String(err || "Greeter error")
      restartAfterFailureTimer.restart()
    }
  }

  Component.onCompleted: {
    startSessionWithMode("fingerprint")
  }

  SystemClock {
    id: clock
    precision: SystemClock.Minutes
  }

  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: win
      required property var modelData
      screen: modelData

      readonly property bool primaryScreen: Quickshell.screens.length > 0 && modelData === Quickshell.screens[0]
      property bool syncingInput: false

      function syncInputFromRoot() {
        if (passwordInput.text === root.enteredPassword) return
        syncingInput = true
        passwordInput.text = root.enteredPassword
        passwordInput.cursorPosition = passwordInput.text.length
        syncingInput = false
      }

      Connections {
        target: root
        function onEnteredPasswordChanged() {
          win.syncInputFromRoot()
        }
      }

      anchors {
        top: true
        bottom: true
        left: true
        right: true
      }
      color: root.bgColor
      WlrLayershell.namespace: "neko-greeter"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: primaryScreen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand
      exclusionMode: ExclusionMode.Ignore

      // Background wallpaper with soft blur & dark vignette
      Image {
        id: bgImg
        anchors.fill: parent
        source: "file://" + root.wallpaperPath
        fillMode: Image.PreserveAspectCrop
        visible: false
      }

      MultiEffect {
        anchors.fill: parent
        source: bgImg
        blurEnabled: true
        blurMax: 64
        blur: 0.78
        brightness: -0.24
        saturation: -0.08
      }

      Rectangle {
        anchors.fill: parent
        gradient: Gradient {
          GradientStop { position: 0.0; color: "#66000000" }
          GradientStop { position: 0.5; color: "#38000000" }
          GradientStop { position: 1.0; color: "#80000000" }
        }
      }

      MouseArea {
        anchors.fill: parent
        onClicked: passwordInput.forceActiveFocus()
      }

      // Guarded TextInput (never uses a cyclic `text:` binding, so typing is always in exact order)
      TextInput {
        id: passwordInput
        width: 1
        height: 1
        opacity: 0
        focus: true
        activeFocusOnPress: true
        enabled: !root.launching && !root.submittingPassword
        echoMode: TextInput.Password
        passwordMaskDelay: 0

        onTextChanged: {
          if (win.syncingInput) return
          root.enteredPassword = text
          if (root.authMode !== "password" && text.length > 0) {
            root.requestPasswordOverride()
          }
        }

        onAccepted: root.submitPassword()

        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) {
            root.enteredPassword = ""
            if (root.authMode === "password" && root.fingerprintAvailable) {
              root.requestFingerprintMode()
            }
            event.accepted = true
          }
        }

        Component.onCompleted: {
          win.syncInputFromRoot()
          if (win.primaryScreen) forceActiveFocus()
        }
      }

      // Clock + Cat header
      Column {
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.round(parent.height * 0.16)
        spacing: 12

        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          text: " /\\_/\\\n( o.o )\n > ^ <"
          color: root.accentColor
          font.family: root.fontFamily
          font.pixelSize: 18
          lineHeight: 0.95
        }

        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          text: Qt.formatDateTime(clock.date, "HH:mm")
          color: root.textColor
          font.family: root.fontFamily
          font.pixelSize: 84
          font.weight: Font.Bold
        }

        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          text: "──  " + Qt.formatDateTime(clock.date, "dddd, d MMMM").toLowerCase() + "  ──"
          color: root.dimColor
          font.family: root.fontFamily
          font.pixelSize: 15
          font.letterSpacing: 1
        }
      }

      // Central glass authentication card
      Rectangle {
        id: authCard
        width: Math.min(parent.width - 48, 440)
        height: cardCol.implicitHeight + 44
        radius: 22
        color: root.cardColor
        border.width: 1
        border.color: root.statusIsError ? root.errorColor : root.cardBorder
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.horizontalCenterOffset: cardShake.x
        y: Math.round(parent.height * 0.56)

        Item { id: cardShake }

        Connections {
          target: root
          function onShakeTriggerChanged() {
            shakeAnim.restart()
          }
        }

        SequentialAnimation {
          id: shakeAnim
          NumberAnimation { target: cardShake; property: "x"; to: -12; duration: 45 }
          NumberAnimation { target: cardShake; property: "x"; to: 10; duration: 75 }
          NumberAnimation { target: cardShake; property: "x"; to: -7; duration: 65 }
          NumberAnimation { target: cardShake; property: "x"; to: 4; duration: 55 }
          NumberAnimation { target: cardShake; property: "x"; to: 0; duration: 45 }
        }

        Column {
          id: cardCol
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          anchors.margins: 24
          spacing: 14

          Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: root.targetUser + "  ·  Hyprland"
            color: root.textColor
            font.family: root.fontFamily
            font.pixelSize: 15
            font.weight: Font.DemiBold
          }

          // Fingerprint mode display (waits automatically whenever a fingerprint is enrolled)
          Column {
            width: parent.width
            spacing: 10
            visible: root.authMode === "fingerprint" && root.fingerprintAvailable

            Text {
              id: fpIcon
              anchors.horizontalCenter: parent.horizontalCenter
              text: "\u{F0237}"
              color: root.statusIsError ? root.errorColor : root.accentColor
              font.family: "Symbols Nerd Font Mono"
              font.pixelSize: 44

              SequentialAnimation on opacity {
                running: root.authMode === "fingerprint" && root.fingerprintAvailable && !root.launching
                loops: Animation.Infinite
                NumberAnimation { to: 0.45; duration: 850; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1.0; duration: 850; easing.type: Easing.InOutSine }
              }
            }

            Row {
              anchors.horizontalCenter: parent.horizontalCenter
              spacing: 8
              Repeater {
                model: root.maxFingerprintAttempts
                Rectangle {
                  required property int index
                  width: 8
                  height: 8
                  radius: 4
                  color: index < (root.maxFingerprintAttempts - root.fingerprintFailures)
                    ? root.accentColor
                    : "#33f9515d"
                }
              }
            }
          }

          // Password mode input box
          Rectangle {
            id: passwordBox
            width: parent.width
            height: 44
            radius: 12
            color: "#33ffffff"
            border.width: 1
            border.color: root.statusIsError ? root.errorColor : passwordInput.activeFocus ? root.accentColor : "#4454d6f3"
            visible: root.authMode === "password"

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.IBeamCursor
              onClicked: passwordInput.forceActiveFocus()
            }

            Row {
              anchors.fill: parent
              anchors.leftMargin: 14
              anchors.rightMargin: 8
              spacing: 10

              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "\u{F033E}"
                color: root.statusIsError ? root.errorColor : root.accentColor
                font.family: "Symbols Nerd Font Mono"
                font.pixelSize: 18
              }

              Item {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 104
                height: parent.height
                clip: true

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  visible: root.enteredPassword.length === 0
                  text: "Enter password..."
                  color: "#80f2f2f2"
                  font.family: root.fontFamily
                  font.pixelSize: 13
                }

                Text {
                  id: plainText
                  anchors.verticalCenter: parent.verticalCenter
                  visible: root.showPasswordPlain && root.enteredPassword.length > 0
                  text: root.enteredPassword
                  color: root.textColor
                  font.family: root.fontFamily
                  font.pixelSize: 13
                }

                Row {
                  id: dotsRow
                  anchors.verticalCenter: parent.verticalCenter
                  visible: !root.showPasswordPlain && root.enteredPassword.length > 0
                  spacing: 6
                  Repeater {
                    model: Math.min(root.enteredPassword.length, 28)
                    Rectangle {
                      width: 8
                      height: 8
                      radius: 4
                      color: root.textColor
                    }
                  }
                }

                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  x: root.enteredPassword.length === 0 ? 0 : (root.showPasswordPlain ? Math.min(parent.width - 4, plainText.implicitWidth + 2) : dotsRow.width + 6)
                  width: 2
                  height: 18
                  radius: 1
                  color: root.accentColor
                  visible: passwordInput.activeFocus && !root.submittingPassword && !root.launching
                  SequentialAnimation on opacity {
                    running: passwordInput.activeFocus && !root.submittingPassword && !root.launching
                    loops: Animation.Infinite
                    NumberAnimation { to: 0; duration: 500 }
                    NumberAnimation { to: 1; duration: 500 }
                  }
                }
              }

              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 26
                height: 26
                radius: 13
                color: "transparent"
                Text {
                  anchors.centerIn: parent
                  text: root.showPasswordPlain ? "\u{F0209}" : "\u{F0208}"
                  color: root.dimColor
                  font.family: "Symbols Nerd Font Mono"
                  font.pixelSize: 15
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    root.showPasswordPlain = !root.showPasswordPlain
                    passwordInput.forceActiveFocus()
                  }
                }
              }

              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 30
                height: 30
                radius: 15
                color: root.enteredPassword.length > 0 && !root.submittingPassword ? root.accentColor : "#22ffffff"
                Text {
                  anchors.centerIn: parent
                  text: "\u{F0054}"
                  color: root.enteredPassword.length > 0 ? "#0f131c" : root.dimColor
                  font.family: "Symbols Nerd Font Mono"
                  font.pixelSize: 15
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.submitPassword()
                }
              }
            }
          }

          Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: root.statusMessage
            color: root.statusIsError ? root.errorColor : root.dimColor
            font.family: root.fontFamily
            font.pixelSize: 12
          }

          // Mode toggle / Manual password override button
          Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 10

            Rectangle {
              visible: root.authMode === "fingerprint" && root.fingerprintAvailable && !root.launching
              width: overrideLabel.implicitWidth + 24
              height: 30
              radius: 15
              color: "#22ffffff"
              border.width: 1
              border.color: "#33ffffff"

              Text {
                id: overrideLabel
                anchors.centerIn: parent
                text: "Use Password (Docked / Override)"
                color: root.textColor
                font.family: root.fontFamily
                font.pixelSize: 11
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.requestPasswordOverride()
                  passwordInput.forceActiveFocus()
                }
              }
            }

            Rectangle {
              visible: root.authMode === "password" && root.fingerprintAvailable && !root.launching
              width: fpBackLabel.implicitWidth + 24
              height: 30
              radius: 15
              color: "#2254d6f3"
              border.width: 1
              border.color: "#4454d6f3"

              Text {
                id: fpBackLabel
                anchors.centerIn: parent
                text: "Use Fingerprint (" + Math.max(0, root.maxFingerprintAttempts - root.fingerprintFailures) + " left)"
                color: root.accentColor
                font.family: root.fontFamily
                font.pixelSize: 11
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.requestFingerprintMode()
                  passwordInput.forceActiveFocus()
                }
              }
            }
          }
        }
      }

      // Bottom-right Power / Reboot buttons
      Row {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 24
        spacing: 12

        Rectangle {
          width: 40
          height: 40
          radius: 20
          color: "#66121722"
          border.width: 1
          border.color: "#33ffffff"
          Text {
            anchors.centerIn: parent
            text: "\u{F0709}"
            color: root.textColor
            font.family: "Symbols Nerd Font Mono"
            font.pixelSize: 18
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              powerProc.action = "reboot"
              powerProc.running = true
            }
          }
        }

        Rectangle {
          width: 40
          height: 40
          radius: 20
          color: "#66121722"
          border.width: 1
          border.color: "#33ffffff"
          Text {
            anchors.centerIn: parent
            text: "\u{F0425}"
            color: root.errorColor
            font.family: "Symbols Nerd Font Mono"
            font.pixelSize: 18
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              powerProc.action = "poweroff"
              powerProc.running = true
            }
          }
        }
      }
    }
  }
}
