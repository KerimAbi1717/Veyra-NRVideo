// 首页, rebuilt from the design (pages-a.js PAGES.home + pages.css .home).
//
// The design is: a large logo, a two-line greeting, a 4-up grid of source cards
// (164x124 each), a "continue last capture" row, and a row of recent chips.
// The logo in the dock returns here; there is no other home affordance.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects

VPage {
    id: root
    signal requestPage(string page)
    signal requestOnboarding()
    signal requestGuide()
    readonly property Item onboardingEntry: guideEntry
    readonly property alias sourceViewport: homeScroll
    readonly property bool compact: height < 500
    function captureCard() {
        for (let i = 0; i < sourceCards.count; ++i) {
            const slot = sourceCards.itemAt(i)
            if (slot && slot.modelData.act === "capture") return slot.card
        }
        return null
    }
    // The coffee line under the title: Main opens 设置 → 赞助作者.
    signal requestSponsor()
    // Main.qml keeps the home logo / wordmark hidden while the startup intro flies a
    // copy of it in, and aims that copy at these items.
    property bool introHold: false
    readonly property Item wordmarkItem: wordmark
    readonly property Item classicLogoItem: logoImg
    readonly property Item classicTitleItem: classicTitle

    Flickable {
        id: homeScroll
        objectName: "source-card-scroll"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: guideRow.top
        anchors.bottomMargin: 8
        contentWidth: width
        contentHeight: Math.max(height, homeContent.implicitHeight + 24)
        flickableDirection: Flickable.VerticalFlick
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        ScrollBar.vertical: VScrollBar { }
    }

    ColumnLayout {
        id: homeContent
        parent: homeScroll.contentItem
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.max(root.compact ? 8 : 12, Math.round((homeScroll.height - height) / 2))
        spacing: root.compact ? 8 : 18

        // .home .mark: 128px wide, drop-shadow(0 0 20px rgba(255,255,255,.35)) and the
        // 4.5s "breathe" loop: at 50% the glow is 30px at .55 and the mark scales 1.02.
        // MultiEffect blur is 0..1 of blurMax (32px): 20px = .625, 30px = .94.
        // The layer is padded 40px on every side so the glow has room (a layer on the
        // bare image clips the shadow to the image's own bounds). Negative margins
        // keep the layout the same as a plain 128px image.
        Item {
            id: mark
            visible: !Theme.dusk
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: -40
            Layout.bottomMargin: -40
            implicitWidth: logoImg.implicitWidth + 80
            implicitHeight: logoImg.implicitHeight + 80
            property real breath: 0
            scale: 1 + 0.02 * breath
            // Only while the home page shows on GPU UI; in software UI mode keep the
            // idle home page completely static (0 presents/s) so CPU stays at 0%.
            SequentialAnimation on breath {
                running: !Theme.reduced && mark.visible && !root.introHold && !(typeof vySoftwareUi !== "undefined" && vySoftwareUi)
                loops: Animation.Infinite
                NumberAnimation { to: 1; duration: Theme.d(2250); easing.type: Easing.InOutSine }
                NumberAnimation { to: 0; duration: Theme.d(2250); easing.type: Easing.InOutSine }
            }
            Image {
                id: logoImg
                objectName: "home-logo"
                anchors.centerIn: parent
                source: Theme.logoImage
                sourceSize.width: root.compact ? 42 : 84
                fillMode: Image.PreserveAspectFit
                opacity: root.introHold ? 0 : 1
            }
            // A sibling MultiEffect, not layer.effect: Qt recreates a layer's effect item on
            // a screen DPI change while it walks the parent's children, and the walk then touched
            // the deleted item (crash moving the window to a 200 % monitor, field 2026-10-01).
            MultiEffect {
                source: logoImg
                anchors.fill: logoImg
                visible: !root.introHold && !Theme.light
                shadowEnabled: true
                shadowColor: Theme.dusk ? "#F396CE" : "#FFFFFF"
                shadowHorizontalOffset: 0
                shadowVerticalOffset: 0
                blurMax: 64
                shadowBlur: 0.625 + 0.3125 * mark.breath
                shadowOpacity: (Theme.dusk ? 0.22 : 0.35) + 0.2 * mark.breath
            }
        }

        // 日落: the user's wordmark (tools/qt_probe/make-wordmark-dusk.py) in place of the gamepad
        // and the title, a baked glow breathing behind it (the software scene graph draws no
        // MultiEffect). 0.24 of the page height, 130..210 px, so short windows keep the cards.
        Item {
            id: duskMark
            visible: Theme.dusk
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: wordmark.width
            implicitHeight: wordmark.height
            property real breath: 0
            // Only while it shows on GPU UI; keep software UI idle at 0 presents/s.
            SequentialAnimation on breath {
                running: !Theme.reduced && duskMark.visible && !root.introHold && !(typeof vySoftwareUi !== "undefined" && vySoftwareUi)
                loops: Animation.Infinite
                NumberAnimation { to: 1; duration: Theme.d(2250); easing.type: Easing.InOutSine }
                NumberAnimation { to: 0; duration: Theme.d(2250); easing.type: Easing.InOutSine }
            }
            Image {
                // wordmark-dusk-glow.png is the wordmark's box grown by 186/1164 of its width.
                readonly property real pad: wordmark.width * 186 / 1164
                x: -pad
                y: -pad
                width: wordmark.width + 2 * pad
                height: wordmark.height + 2 * pad
                source: "wordmark-dusk-glow.png"
                opacity: root.introHold ? 0 : 0.16 + 0.14 * duskMark.breath
            }
            Image {
                id: wordmark
                objectName: "home-wordmark"
                height: Math.round(root.compact ? Math.min(90, root.height * 0.15)
                                               : Math.max(130, Math.min(210, root.height * 0.24)))
                width: Math.round(height * 1164 / 969)
                source: "wordmark-dusk.png"
                sourceSize: Qt.size(width, height)
                opacity: root.introHold ? 0 : 1
            }
        }

        // .hello: .h1 plus a muted line. The line asks for a coffee; the whole of it
        // opens the sponsor section of 设置.
        ColumnLayout {
            id: hello
            Layout.alignment: Qt.AlignHCenter
            spacing: 6
            Text {
                id: classicTitle
                objectName: "home-title"
                Layout.alignment: Qt.AlignHCenter
                visible: !Theme.dusk                    // the dusk wordmark says it
                opacity: root.introHold ? 0 : 1
                text: "Veyra · Kerim"
                color: Theme.t1
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsH1
                font.weight: Font.DemiBold; font.variableAxes: Theme.axesDemiBold
            }
        }

        // Kerim edition: one large tile starts the capture card with its last settings.
        Rectangle {
            id: resume
            objectName: "home-resume"
            Layout.alignment: Qt.AlignHCenter
            readonly property var last: veyra.lastSource
            // The capture card always comes first; any other source is the fallback.
            readonly property bool capture: veyra.hasCaptureSession === true
            readonly property bool ready: capture || last.kind !== undefined
            readonly property var parts: capture ? String(veyra.captureSessionSummary || "").split(" · ") : []
            readonly property string format: (parts[1] || "").replace(/\.0+ fps/, " FPS").replace(" x ", " × ")
            readonly property bool mjpeg: capture && String(veyra.preferences.captureFormatLabel || "").indexOf("MJPEG") >= 0
            function start() {
                veyra.logUi("ui-source", "kerim start ready=" + ready)
                // Unknown (older) settings are replaced by the recommended profile first.
                if (capture && modes.mode === "") modes.apply("clean", modes.profiles.clean)
                if (capture) veyra.resumeCaptureSession()
                else if (ready) veyra.resumeLastSource()
                else veyra.openCaptureDialog()
            }
            implicitWidth: Math.min(srcGrid.width, 692)
            implicitHeight: root.compact ? 64 : 112
            radius: 18
            border.width: activeFocus ? 2 : 1
            border.color: activeFocus || heroHover.hovered ? Theme.accent : Theme.stroke2
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, heroHover.hovered ? 0.30 : 0.22) }
                GradientStop { position: 1.0; color: Theme.tint(0.04) }
            }
            scale: heroTap.pressed ? 0.985 : 1
            Behavior on scale { NumberAnimation { duration: Theme.d(300); easing.bezierCurve: Theme.spring } }
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: heroTitle.text
            Accessible.onPressAction: start()
            function activationKey(key) { return key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space }
            Keys.onShortcutOverride: event => { if (activationKey(event.key)) event.accepted = true }
            Keys.onPressed: event => {
                if (!activationKey(event.key)) return
                event.accepted = true
                if (!event.isAutoRepeat) start()
            }
            HoverHandler { id: heroHover; cursorShape: Qt.PointingHandCursor }
            TapHandler { id: heroTap; gesturePolicy: TapHandler.WithinBounds; onTapped: resume.start() }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: root.compact ? 14 : 24
                anchors.rightMargin: root.compact ? 14 : 24
                spacing: 20
                Rectangle {
                    implicitWidth: root.compact ? 40 : 60; implicitHeight: implicitWidth; radius: width / 2
                    color: Theme.accent
                    VIcon { anchors.centerIn: parent; name: "playfill"; filled: true; size: root.compact ? 16 : 24; color: Theme.accentInk }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    Text {
                        id: heroTitle
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: !resume.ready ? "Capture-Karte einrichten"
                            : resume.capture ? resume.parts[0] + " starten" : "Weiter, wo du warst"
                        color: Theme.t1
                        font.family: Theme.fontUi
                        font.pixelSize: root.compact ? 15 : 21
                        font.weight: Font.DemiBold; font.variableAxes: Theme.axesDemiBold
                    }
                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: !resume.ready ? "Gerät und Format auswählen"
                            : resume.capture ? ("Modus: " + modes.label(modes.mode || "clean") + "  ·  " + (resume.format || "letztes Format")) + (resume.mjpeg ? "  ·  MJPEG" : "")
                            : resume.last.summary || ""
                        color: Theme.t2
                        font.family: Theme.fontUi
                        font.pixelSize: Theme.fsBody
                    }
                }
                VButton {
                    objectName: "home-capture-format"
                    visible: resume.capture
                    text: "Format ändern"
                    iconName: "sliders"
                    tip: resume.mjpeg ? "Aktuell MJPEG. Falls deine Karte NV12 oder YUY2 anbietet, kann das die Verzögerung senken." : ""
                    onClicked: veyra.openCaptureDialog()
                }
            }
        }

        // Kerim edition: capture profiles for the PS5 through the capture card.
        //   gta6   30 FPS games: the doubled 60 Hz frames become 30 real + 30 generated ones
        //   direct 60 FPS games: every real frame, nothing generated
        //   old    the setup this copy came with
        // gta6 / direct skip NR and keep the 1440p super-resolution result (old shrank it back
        // to 1080p). Nothing changes until one is picked.
        ColumnLayout {
            id: modes
            visible: resume.capture
            Layout.alignment: Qt.AlignHCenter
            spacing: 6
            // content: 5 = 60 to 30 that finds repeated frames, 6 = fixed every second frame.
            // smooth: fills the 50 ms gap when the console game itself drops a frame (+16.7 ms).
            // tier: 1 medium, 2 high, 3 high + medium. guard (FG anti-flicker + edge repair) stays off:
            // it sharpened only generated frames (hair shimmer) and rewrote 205 px at both sides.
            // nr null: keep Kerim's own NR switch.
            // hud: the engine's fixed HUD lock. It finds the minimap frame; at 2X with the high
            // model the map moves on its own, at 3X it shows the nearest real frame.
            readonly property var profiles: ({
                clean: { fg: true, mult: 2, content: 5, smooth: false, nr: null, out: 0, perf: true, tier: 2, latency: 1, flicker: false, hud: true, denoise: false, text: "2X · beste Zwischenbilder, Kartenschutz" },
                test: { fg: true, mult: 2, content: 5, smooth: false, nr: null, out: 0, perf: true, tier: 2, latency: 1, flicker: true, hud: true, denoise: false, text: "TEST · wie flüssig, plus Flimmerschutz ohne Schärfung" },
                triple: { fg: true, mult: 3, content: 5, smooth: false, nr: null, out: 0, perf: true, tier: 1, latency: 1, flicker: false, hud: true, denoise: false, text: "3X · 90 Bilder, Karte aus echten Bildern" },
                gta6: { fg: true, mult: 2, content: 5, smooth: false, nr: null, out: 0, perf: true, tier: 1, latency: 1, flicker: false, hud: true, denoise: false, text: "2X · schnelle Zwischenbilder, niedrigste Verzögerung" },
                direct: { fg: false, mult: 2, content: 0, smooth: false, nr: false, out: 0, perf: true, tier: 1, latency: 1, flicker: false, hud: false, denoise: false, text: "Alle 60 echten Bilder, scharf in 1440p, wenig Verzögerung" },
                old: { fg: true, mult: 2, content: 6, smooth: false, nr: true, out: 1, perf: true, tier: 3, latency: 0, flicker: false, hud: false, denoise: true, text: "Deine alten Einstellungen, ohne Verbesserungen" }
            })
            readonly property string mode: {
                for (const id of ["clean", "test", "triple", "gta6", "direct", "old"]) {
                    const p = profiles[id]
                    if (veyra.srEnabled === true && veyra.fgEnabled === p.fg && veyra.contentRate === p.content
                        && (p.nr === null || veyra.nrAnyEnabled === p.nr) && veyra.srOutput === p.out && veyra.vfgQuality === p.tier
                        && veyra.latencyProfile === p.latency && veyra.fgAntiFlicker === p.flicker
                        && veyra.edgeRepair === false && veyra.fgSmooth === p.smooth
                        && veyra.vfgPerfOptimized === p.perf && veyra.hudLock === p.hud && (!p.fg || veyra.fgMultiplier === p.mult)
                        && veyra.videoDenoiseEnabled === p.denoise) return id
                }
                return ""
            }
            readonly property var options: [{ id: "clean", label: "GTA 6 flüssig" }, { id: "test", label: "GTA 6 Test" }, { id: "triple", label: "GTA 6 · 3X" }, { id: "gta6", label: "GTA 6 schnell" }, { id: "direct", label: "60-FPS-Spiele" }, { id: "old", label: "Wie vorher" }]
            function label(id) {
                for (const o of options) if (o.id === id) return o.label
                return ""
            }
            function pick(id) {
                const p = profiles[id]
                if (!p) return
                if (id !== mode) apply(id, p)
                // One click is enough: choosing a mode also starts the capture card.
                if (veyra.running !== true) resume.start()
            }
            function apply(id, p) {
                veyra.logUi("ui-kerim-mode", id)
                veyra.srEnabled = true
                veyra.vfgPerfOptimized = p.perf
                veyra.vfgQuality = p.tier
                veyra.latencyProfile = p.latency // 1 = ultra low, 0 = balanced
                if (p.fg) veyra.fgMultiplier = p.mult
                veyra.fgEnabled = p.fg
                veyra.contentRate = p.content
                veyra.fgSmooth = p.smooth
                if (p.nr !== null) veyra.nrEnabled = p.nr
                veyra.srOutput = p.out
                veyra.fgAntiFlicker = p.flicker
                veyra.edgeRepair = false
                veyra.hudLock = p.hud
                veyra.videoDenoiseEnabled = p.denoise
            }
            VSeg {
                objectName: "home-kerim-mode"
                Layout.alignment: Qt.AlignHCenter
                options: modes.options
                current: modes.mode
                onPicked: id => modes.pick(id)
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                visible: !root.compact
                text: (modes.mode ? modes.profiles[modes.mode].text : "Alte Einstellungen gefunden, Start nimmt GTA 6 flüssig") + "  ·  Klick auf einen Modus startet direkt"
                color: Theme.t2
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSmall
            }
            // The engine's own counter, drawn into the picture: no extra window over the video.
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                spacing: 10
                Text {
                    text: "FPS oben rechts im Vollbild (" + (veyra.shortcuts.fullscreenStats || "F10") + ")"
                    color: Theme.t1
                    font.family: Theme.fontUi
                    font.pixelSize: Theme.fsBody
                }
                VSwitch {
                    objectName: "home-fps"
                    checked: veyra.preferences.fullscreenFrameStats === true
                    onToggled: on => {
                        if (on) veyra.setPreference("fullscreenFrameStatsCorner", 1)
                        veyra.setPreference("fullscreenFrameStats", on)
                    }
                }
            }
        }

        // .srcgrid: 164px cards, gap 12. Six cards since PC and Xbox streaming (1044 wide,
        // fits a 1280 window); a narrower window wraps them onto a second row.
        Flow {
            id: srcGrid
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: Math.min(1044, root.width - 48)
            spacing: root.compact ? 8 : 12
            readonly property int cardWidth: root.compact
                ? Math.max(1, Math.min(164, Math.floor((Layout.preferredWidth - 5 * spacing) / 6))) : 164
            readonly property int cardHeight: root.compact ? 80 : 124
            // Capture subtitles name the last device. Remote Play always names
            // both supported transports, including before a console is saved.
            // Only the subtitle follows the live state. The cards themselves are a fixed
            // list: when the whole array was one binding, every Xbox / PC state change
            // (polling after sign-in) destroyed and rebuilt all six cards, and a click
            // landing during the rebuild was lost (field report 2026-10-02).
            function cardSub(act) {
                switch (act) {
                case "file": return qsTr("MP4 · MKV · 图片")
                case "capture": return veyra.hasCaptureSession ? veyra.captureSessionSummary.split(" · ")[0] : qsTr("HDMI 采集设备")
                case "ps5": return qsTr("PSN 远程 / 局域网")
                case "moonlight": return veyra.moonlight && veyra.moonlight.state.lastLabel ? veyra.moonlight.state.lastLabel : qsTr("Sunshine 主机")
                case "xbox": return veyra.xbox && veyra.xbox.state.lastLabel ? veyra.xbox.state.lastLabel : qsTr("账号登录 · 实验")
                default: return qsTr("窗口或显示器")
                }
            }
            Repeater {
                id: sourceCards
                model: [
                    { glyph: "folder", title: qsTr("打开视频"), act: "file" },
                    { glyph: "video", title: qsTr("采集卡"), act: "capture" },
                    { glyph: "gamepad", title: qsTr("PS5 / PS4 串流"), act: "ps5" },
                    { glyph: "cast", title: qsTr("PC 串流"), act: "moonlight" },
                    { glyph: "gamepad", title: qsTr("Xbox 串流"), act: "xbox" },
                    { glyph: "monitor", title: qsTr("屏幕捕获"), act: "screen" }
                ]
                // The layout owns the slot's position, so the card inside it is free to
                // move its own y for the hover lift (a y set on a layout child is
                // overwritten); the entrance rise goes on the slot.
                delegate: Item {
                    id: slot
                    required property var modelData
                    required property int index
                    readonly property alias card: srcCard
                    implicitWidth: srcGrid.cardWidth
                    implicitHeight: srcGrid.cardHeight
                    VRise { page: root; target: slot; d: 3 + slot.index }
                  Rectangle {
                    id: srcCard
                    objectName: "home-source-" + modelData.act
                    readonly property var modelData: slot.modelData
                    // .srccard: 164x124, radius 14, content pinned top and bottom.
                    width: slot.width
                    height: slot.height
                    radius: Theme.rCard
                    color: cardHover.hovered ? Theme.card2 : Theme.card
                    border.width: 1
                    border.color: activeFocus ? Theme.accent : cardHover.hovered ? Theme.stroke2 : Theme.stroke
                    activeFocusOnTab: true
                    Accessible.role: Accessible.Button
                    Accessible.name: sourceTitle.text
                    Accessible.description: sourceSubtitle.text
                    Accessible.onPressAction: activate()
                    function activationKey(key) {
                        return key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space
                    }
                    Keys.onShortcutOverride: event => {
                        if (activationKey(event.key)) event.accepted = true
                    }
                    Keys.onPressed: event => {
                        if (!activationKey(event.key)) return
                        event.accepted = true
                        if (!event.isAutoRepeat) activate()
                    }
                    onActiveFocusChanged: {
                        if (!activeFocus) return
                        const top = mapToItem(homeScroll.contentItem, 0, 0).y
                        const bottom = top + height
                        const offset = bottom > homeScroll.contentY + homeScroll.height
                            ? bottom - homeScroll.height : Math.min(top, homeScroll.contentY)
                        homeScroll.contentY = Math.max(0, Math.min(offset, homeScroll.contentHeight - homeScroll.height))
                    }
                    function activate() {
                        veyra.logUi("ui-source", "home card act=" + modelData.act)
                        switch (modelData.act) {
                        case "file": veyra.openFileDialog(); break
                        case "capture": veyra.openCaptureDialog(); break
                        case "ps5": veyra.openPs5Dialog(); break
                        case "moonlight": veyra.openMoonlightDialog(); break
                        case "xbox": veyra.openXboxDialog(); break
                        case "screen": veyra.openScreenCaptureDialog(); break
                        }
                    }
                    // .srccard:hover { transform: translateY(-4px) }
                    y: cardHover.hovered ? -4 : 0
                    Behavior on y { NumberAnimation { duration: Theme.d(500); easing.bezierCurve: Theme.spring } }
                    scale: cardTap.pressed ? 0.97 : 1.0
                    Behavior on scale { NumberAnimation { duration: Theme.d(500); easing.bezierCurve: Theme.spring } }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: root.compact ? 8 : 14
                        spacing: 0
                        Rectangle {
                            // .srccard .ico: 34x34, radius 10, translucent plate.
                            implicitWidth: 34
                            implicitHeight: 34
                            radius: 10
                            color: Theme.tint(0.06)
                            VIcon {
                                anchors.centerIn: parent
                                name: modelData.glyph
                            }
                        }
                        Item { Layout.fillHeight: true }
                        ColumnLayout {
                            spacing: 3
                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                elide: Text.ElideRight
                                id: sourceTitle
                                text: modelData.title
                                color: Theme.t1
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsBody
                                font.weight: Font.Medium
                            }
                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                elide: Text.ElideRight
                                id: sourceSubtitle
                                text: srcGrid.cardSub(modelData.act)
                                color: Theme.t3
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsSmall
                            }
                        }
                    }
                    // PS5 手柄控制 is switched on for the capture card.
                    VTag {
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.margins: 12
                        visible: modelData.act === "capture" && veyra.ps5Control.enabled === true
                        text: qsTr("PS5 手柄")
                        kind: "acc"
                    }
                    HoverHandler { id: cardHover; cursorShape: Qt.PointingHandCursor }
                    ToolTip.visible: cardHover.hovered && (sourceTitle.truncated || sourceSubtitle.truncated)
                    ToolTip.text: sourceTitle.text + " · " + sourceSubtitle.text
                    TapHandler {
                        id: cardTap
                        onTapped: srcCard.activate()
                    }
                  }
                }
            }
        }

        Row {
            Layout.alignment: Qt.AlignHCenter
            spacing: 10
            VButton {
                objectName: "home-resume-last"
                visible: resume.capture && resume.last.kind !== undefined && resume.last.kind !== "capture"
                text: qsTr("继续上次"); iconName: "play"
                tip: resume.last.summary || ""
                maxTextWidth: 220
                onClicked: veyra.resumeLastSource()
            }
            VButton {
                objectName: "home-network"
                text: qsTr("播放地址…"); iconName: "cast"
                onClicked: veyra.openNetworkDialog()
            }
            VButton {
                objectName: "home-playlist"
                text: qsTr("播放列表 · 导入文件夹"); iconName: "list"
                onClicked: veyra.showPlaylist()
            }
        }

        // .recent: 692 wide, left-aligned, wrapping; "最近" in --v-t3 then 28px chips
        // with a film/image icon. Present only when there are recent files; a chip
        // whose file is gone is dimmed and does nothing (clicking it cannot open it).
        // Custom: a "清空" action sits at the right edge of this block, so it lines up
        // with 继续上次's "开始" button above it, and it wears the same primary button.
        // Anchored Item rather than a layout: the chips' own width is what a layout
        // would use for its implicit size, and the long file names then widened the
        // whole column and pushed the button out of line.
        // It confirms first, because the list is a convenience the user may still want.
        Item {
            id: recentBlock
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: srcGrid.width
            implicitHeight: recent.height
            Layout.preferredHeight: implicitHeight
            visible: veyra.recentFiles.length > 0
            Flow {
                id: recent
                anchors.left: parent.left
                anchors.right: clearRecent.left
                anchors.rightMargin: 12
                anchors.top: parent.top
                spacing: 8
                Text {
                    height: 28
                    verticalAlignment: Text.AlignVCenter
                    text: qsTr("最近")
                    color: Theme.t3
                    font.family: Theme.fontUi
                    font.pixelSize: 12
                }
                Repeater {
                    model: veyra.recentFiles
                    delegate: Rectangle {
                        id: chip
                        required property var modelData
                        readonly property bool isImage: !modelData.network && /\.(png|jpe?g|bmp|webp|tiff?)$/i.test(modelData.path)
                    width: Math.min(recent.width, chipRow.implicitWidth + 22)
                    height: 28
                    radius: 99
                    opacity: modelData.exists ? 1 : 0.45
                    color: chipHover.hovered && modelData.exists ? Theme.tint(0.08) : Theme.tint(0.04)
                    border.width: 1
                    border.color: Theme.stroke
                    RowLayout {
                        id: chipRow
                        anchors.fill: parent
                        anchors.leftMargin: 11
                        anchors.rightMargin: 11
                        spacing: 7
                        VIcon {
                            name: chip.isImage ? "image" : "film"
                            size: 14
                            color: chipText.color
                        }
                        Text {
                            id: chipText
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            elide: Text.ElideMiddle
                            text: modelData.label
                            color: chipHover.hovered && modelData.exists ? Theme.t1 : Theme.t2
                            font.family: Theme.fontUi
                            font.pixelSize: 12
                        }
                    }
                    ToolTip.visible: chipHover.hovered && (!modelData.exists || chipText.truncated)
                    ToolTip.text: modelData.exists ? modelData.label : qsTr("文件已不存在")
                    HoverHandler { id: chipHover; cursorShape: modelData.exists ? Qt.PointingHandCursor : Qt.ArrowCursor }
                    TapHandler { onTapped: if (modelData.exists) veyra.openPath(modelData.path) }
                }
            }
            }
            VButton {
                id: clearRecent
                objectName: "home-clear-recent"
                // Same right inset as the resume card's own row (10), so this button's
                // right edge lands exactly on 开始's.
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.top: parent.top
                text: qsTr("清空")
                iconName: "trash"
                primary: true
                tip: qsTr("只清空这个列表，不会删除文件。")
                onClicked: clearRecentConfirm.open()
            }
        }
    }

    Item {
        id: sponsorLine
        objectName: "home-sponsor"
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 24
        visible: root.width >= 1240
        opacity: root.introHold ? 0 : 1
        Behavior on opacity { NumberAnimation { duration: Theme.d(260) } }
        implicitWidth: sponsorRow.implicitWidth
        implicitHeight: sponsorRow.implicitHeight
        Row {
            id: sponsorRow
            spacing: 5
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("本软件开源免费，如果对你有帮助，你可以 →")
                color: sponsorHover.hovered ? Theme.t1 : Theme.t2
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsBody
            }
            VIcon {
                anchors.verticalCenter: parent.verticalCenter
                name: "coffee"
                size: 14
                color: Theme.accent
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("请作者喝杯咖啡")
                color: Theme.accent
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsBody
                font.weight: Font.Medium
                font.underline: sponsorHover.hovered
            }
        }
        HoverHandler { id: sponsorHover; cursorShape: Qt.PointingHandCursor }
        TapHandler {
            onTapped: {
                veyra.logUi("ui-sponsor", "home link")
                root.requestSponsor()
            }
        }
    }

    Row {
        id: guideRow
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.margins: 16
        spacing: 4
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("第一次使用？")
            color: Theme.t2
            font.family: Theme.fontUi
            font.pixelSize: Theme.fsBody
        }
        VButton {
            id: guideEntry
            objectName: "home-onboarding"
            text: qsTr("查看新手引导")
            activeFocusOnTab: true
            Accessible.role: Accessible.Button
            Accessible.name: text
            border.width: activeFocus ? 2 : 1
            border.color: activeFocus ? Theme.accent : Theme.stroke2
            onClicked: {
                forceActiveFocus()
                root.requestOnboarding()
            }
        }
        VButton {
            objectName: "home-guide"
            ghost: true
            text: qsTr("画质与采集速查指南")
            onClicked: root.requestGuide()
        }
    }

    // [data-in] entrance order from pages-a.js (the source cards rise from their delegate, --d 2-5).
    VRise { target: mark; d: 0 }
    VRise { target: hello; d: 1 }
    VRise { target: resume; d: 2 }
    VRise { target: recent; d: 7 }

    // Custom: clearing the home page's recent list. It only drops the history (the
    // files stay on disk), so the question says so, and the accept button repeats
    // the action word from the button that opened it.
    VConfirm {
        id: clearRecentConfirm
        objectName: "home-clear-recent-confirm"
        glyph: "film"
        title: qsTr("清空最近播放记录？")
        text: qsTr("只清空这个列表，不会删除文件。")
        acceptText: qsTr("清空")
        rejectText: qsTr("取消")
        onAccepted: veyra.clearRecentFiles()
    }
}
