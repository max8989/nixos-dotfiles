pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Networking
import Quickshell.Bluetooth
import Quickshell.Services.UPower
import Quickshell.Services.SystemTray
import ".."
import "../widgets"
import "../services"
import "../Logic.js" as Logic

PanelWindow {
    id: root
    signal powerRequested(string action)
    visible: Runtime.menu !== "" && !Runtime.locked && Config.features.menus && !wallpaperPanel.choosing
    screen: Runtime.menuScreen || Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) || Quickshell.screens[0]
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-menu"
    WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    readonly property bool fromBar: Runtime.menuAnchorX >= 0
    readonly property string surfaceName: Runtime.menu === "apps" ? "launcher" : root.fromBar || root.settingsPanel ? "popups" : "menu"
    readonly property var surfaceStyle: Config.surface(surfaceName)
    readonly property bool settingsPanel: ["audio", "wifi", "display", "battery"].indexOf(Runtime.menu) >= 0
    readonly property var settingsPanelItem: Runtime.menu === "audio" ? audioPanel : Runtime.menu === "wifi" ? wifiPanel : Runtime.menu === "display" ? displayPanel : Runtime.menu === "battery" ? batteryPanel : null
    readonly property bool controlsNavigation: Runtime.menu === "controls" || Runtime.menu === "theme" || Runtime.menu === "wallpaper" || Runtime.menuHistory.some(entry => entry.menu === "controls")
    readonly property bool categoryPage: Runtime.menu === "controls" && !search.text.trim()
    readonly property bool namingDesktop: Runtime.menu === "desktop-name"
    property bool pointerPositionKnown: false
    property point pointerPosition: Qt.point(0, 0)
    color: fromBar || settingsPanel ? "transparent" : Qt.alpha(surfaceStyle.scrim, surfaceStyle.scrimAlpha)
    property var rows: []
    readonly property var applicationRows: Logic.rankApplications(DesktopEntries.applications.values.filter(a => !a.noDisplay), Preferences.appLaunchCounts).map(a => {
        var item = row(a.name, () => {
            if (!Config.preview) {
                Runtime.launchApp([a.id.endsWith(".desktop") ? a.id : a.id + ".desktop"]);
                Preferences.recordAppLaunch(a.id);
            }
            Runtime.closeMenu();
        }, a.genericName || a.comment, a.icon);
        item.id = a.id;
        item.favoriteKey = "app:" + a.id;
        return item;
    })
    readonly property var favoriteRows: Logic.resolveFavoriteItems(Preferences.favoriteItems,
        controls.all.concat(controls.themes, controls.desktopNames, controls.workspaces, applicationRows))
    readonly property var pageRows: {
        switch (Runtime.menu) {
        case "controls":
            return search.text.trim() ? controls.all : controls.home;
        case "favorites":
            return favoriteRows;
        case "apps":
            return applicationRows;
        case "desktop-names":
            return controls.desktopNames;
        case "display":
            return controls.display;
        case "desktop":
            return controls.desktop;
        case "learn":
            return controls.learn;
        case "trigger":
            return controls.trigger;
        case "capture":
            return controls.capture;
        case "settings":
            return controls.settings;
        case "fingerprint":
            return controls.fingerprint;
        case "configuration":
            return controls.configuration;
        case "style":
            return controls.style;
        case "theme":
            return controls.themes;
        case "workspaces":
            return controls.workspaces;
        case "audio":
            return controls.audio.slice(0, 2).concat(rows);
        case "power":
            return controls.system;
        case "tray":
            return root.trayRows();
        case "trayMenu":
            return trayOpener.children.values.filter(e => !e.isSeparator).map(e => ({
                        id: e.text,
                        title: e.text.replace(/&(.)/g, "$1"),
                        subtitle: e.enabled ? "" : "Unavailable",
                        icon: "",
                        submenu: e.hasChildren,
                        value: e.checkState === Qt.Checked ? "✓" : "",
                        action: () => {
                            if (!e.enabled || Config.preview)
                                return;
                            if (e.hasChildren)
                                root.openTrayMenu(e, e.text.replace(/&(.)/g, "$1"));
                            else {
                                e.triggered();
                                Runtime.closeMenu();
                            }
                        }
                    }));
        default:
            return rows;
        }
    }
    readonly property bool sectionedPage: Runtime.menu === "aliases" || Runtime.menu === "lazyvim"
    readonly property bool clipboardPage: Runtime.menu === "clipboard"
    readonly property bool listPage: !settingsPanel && !namingDesktop && Runtime.menu !== "wallpaper" && Runtime.menu !== "notifications" && Runtime.menu !== "calendar"
    // Cheat-sheet sections start collapsed on every open; a query expands all.
    // While searching, Enter on a header reveals the whole section.
    property var expandedSections: ({})
    property var revealedSections: ({})
    property var filtered: sectionedPage ? Logic.sectionRows(pageRows, search.text.trim() ? Logic.search(pageRows.filter(item => !item.section), search.text) : null, expandedSections, revealedSections) : Logic.search(pageRows, search.text)
    readonly property var selectedRow: filtered[list.currentIndex] || null
    property string selectionKey: ""
    property var trayHandle: null
    property string trayTitle: ""
    property string passwordPrompt: ""
    property var pendingWifi: null
    property string confirmation: ""
    property string folderPath: Config.paths.home || "/"
    Component.onCompleted: if (Preferences.initialized && Preferences.folder)
        folderPath = Preferences.folder
    property int requestSerial: 0
    property bool clipboardBusy: false
    // Full text of the selected clipboard entry; `cliphist list` truncates.
    property string clipboardPreviewId: ""
    property string clipboardPreviewText: ""
    // Image URL when the decoded entry is a path to an image file.
    property string clipboardPreviewImage: ""
    readonly property var wifiNetworks: Networking.devices.values.filter(d => d.type === DeviceType.Wifi).reduce((all, d) => all.concat(d.networks.values), [])
    readonly property var bluetoothDevices: Bluetooth.devices.values
    readonly property string heading: headingFor(Runtime.menu, trayTitle)
    readonly property string breadcrumb: controlsNavigation && Runtime.menuHistory.length ? Runtime.menuHistory.map(entry => headingFor(entry.menu, entry.trayTitle)).concat([heading]).join(" › ") : ""
    readonly property string listKeyHints: {
        var hints = ["↑ ↓  Select"];
        if (controlsNavigation) {
            if (Runtime.menuHistory.length)
                hints.push("←  Back");
            if (selectedRow)
                hints.push(selectedRow.submenu ? "Enter / →  Open" : "Enter  Activate");
            if (selectedRow?.adjust)
                hints.push("Ctrl+−/+  Adjust");
            if (!search.text && Runtime.menuHistory.length)
                hints.push("Backspace  Back");
        } else if (sectionedPage) {
            hints.push(selectedRow?.section ? (search.text.trim() ? (selectedRow.revealed ? "Enter  Matches only" : "Enter  Show all " + selectedRow.total) : "Enter / ← →  " + (selectedRow.expanded ? "Collapse" : "Expand")) : "Enter  Copy");
        } else if (clipboardPage) {
            hints.push("Enter  Copy");
        } else {
            hints.push("Enter  Open / toggle");
            if (selectedRow?.adjust)
                hints.push("← →  Adjust");
        }
        if (selectedRow?.favoriteKey)
            hints.push("Ctrl+D  " + (Preferences.favoriteItems.indexOf(selectedRow.favoriteKey) >= 0 ? "Unfavorite" : "Favorite"));
        hints.push("Esc  Close");
        return hints.join("    ");
    }
    function headingFor(name, title) {
        return ({
            controls: "Desktop menu",
            favorites: "Favorites",
            "desktop-names": "Manage desktops",
            "desktop-name": "Desktop name",
            display: "Display",
            desktop: "Desktop",
            capture: "Capture",
            settings: "Setup",
            fingerprint: "Fingerprint",
            configuration: "Configuration files",
            learn: "Learn",
            trigger: "Trigger",
            style: "Style",
            theme: "Theme",
            wallpaper: "Wallpaper · " + Config.theme.displayName,
            workspaces: "Workspaces",
            tray: "System tray",
            trayMenu: title,
            apps: "Applications",
            clipboard: "Clipboard",
            files: "Files",
            aliases: "NixOS Cheatsheet",
            lazyvim: "LazyVim reference",
            todos: "TickTick",
            audio: "Audio",
            battery: "Battery",
            wifi: "Wi-Fi",
            bluetooth: "Bluetooth",
            power: "System",
            powerProfiles: "Power profile",
            notifications: "Notifications",
            calendar: "Calendar",
            status: "About"
        })[name] || "Desktop";
    }
    function row(title, action, subtitle, icon, submenu) {
        return {
            title: title,
            action: action,
            subtitle: subtitle || "",
            icon: icon || "",
            submenu: !!submenu
        };
    }
    ControlActions {
        id: controls
        onOpenMenu: name => root.openPage(name)
        onRenameDesktop: id => root.renameDesktop(id)
        onPowerRequested: action => root.requestPower(action)
    }
    QsMenuOpener {
        id: trayOpener
        menu: root.visible && Runtime.menu === "trayMenu" ? root.trayHandle : null
    }
    // Keep parent menus acquired while browsing their descendants.
    Instantiator {
        model: root.visible ? Runtime.menuHistory.filter(entry => entry.menu === "trayMenu" && entry.trayHandle).map(entry => entry.trayHandle) : []
        delegate: QsMenuOpener {
            required property var modelData
            menu: modelData
        }
    }
    function trayRows() {
        if (Config.preview)
            return [];
        var rows = [];
        SystemTray.items.values.forEach(item => {
            var title = item.title || item.tooltipTitle || item.id || "Application";
            if (!item.onlyMenu)
                rows.push(row("Open " + title, () => {
                    item.activate();
                    Runtime.closeMenu();
                }, "Tray application"));
            if (item.hasMenu)
                rows.push(row(title + " menu", () => openTrayMenu(item.menu, title), "Browse application actions", "", true));
        });
        return rows;
    }
    function openTrayMenu(handle, title) {
        openPage("trayMenu");
        trayHandle = handle;
        trayTitle = title;
    }
    function openPage(name) {
        Runtime.menuHistory = Runtime.menuHistory.concat([
            {
                menu: Runtime.menu,
                query: search.text,
                index: list.currentIndex,
                trayHandle: trayHandle,
                trayTitle: trayTitle
            }
        ]);
        // A nested application menu keeps the same page name.
        if (Runtime.menu === name) {
            search.text = "";
            selectionKey = "";
            focusTimer.restart();
        } else
            Runtime.menu = name;
    }
    function renameDesktop(id) {
        if (!Logic.validWorkspaceId(id)) {
            Runtime.report("No current desktop is available. Choose one in Manage desktops.");
            return;
        }
        Runtime.workspaceNameId = id;
        openPage("desktop-name");
    }
    function back() {
        var trail = Runtime.menuHistory;
        if (!trail.length) {
            Runtime.closeMenu();
            return;
        }
        var previous = trail[trail.length - 1];
        Runtime.menu = previous.menu;
        trayHandle = previous.trayHandle;
        trayTitle = previous.trayTitle;
        // Acquire the parent before releasing its retained menu opener.
        Runtime.menuHistory = trail.slice(0, -1);
        search.text = previous.query;
        selectIndex(previous.index);
        focusTimer.restart();
    }
    function dismissOrBack() {
        if (Runtime.menu === "wallpaper" && wallpaperPanel.dismiss()) {
            return;
        } else if (Runtime.menu === "display" && Display.scaleBusy) {
            Display.revertScale();
        } else if (passwordPrompt) {
            password.text = "";
            passwordPrompt = "";
            pendingWifi = null;
            focusTimer.restart();
        } else if (confirmation) {
            confirmation = "";
            focusTimer.restart();
        } else
            back();
    }
    function selectIndex(index) {
        list.currentIndex = Math.max(0, Math.min(filtered.length - 1, index));
        var item = filtered[list.currentIndex];
        selectionKey = item ? item.id || item.title : "";
        list.positionViewAtIndex(list.currentIndex, ListView.Contain);
    }
    function movePointer(position) {
        if (!visible)
            return;
        if (!pointerPositionKnown) {
            pointerPosition = position;
            pointerPositionKnown = true;
            return;
        }
        if (position.x === pointerPosition.x && position.y === pointerPosition.y)
            return;
        pointerPosition = position;
        if (!list.visible || !list.enabled)
            return;
        var local = list.mapFromItem(root.contentItem, position.x, position.y);
        if (local.x < 0 || local.y < 0 || local.x >= list.width || local.y >= list.height)
            return;
        var index = list.indexAt(local.x + list.contentX, local.y + list.contentY);
        if (index >= 0)
            selectIndex(index);
    }
    function toggleFavorite() {
        var item = filtered[list.currentIndex];
        if (!item?.favoriteKey || confirmation || passwordPrompt)
            return;
        if (Config.preview) {
            Runtime.report("Favorites are disabled in preview");
            return;
        }
        var added = Preferences.toggleFavoriteItem(item.favoriteKey);
        Runtime.report((added ? "Added to" : "Removed from") + " favorites · " + item.title);
        if (Runtime.menu === "favorites")
            selectIndex(Math.min(list.currentIndex, filtered.length - 1));
    }
    // Esc closes the whole menu; only inline prompts are cancelled in place.
    function dismissOrClose() {
        if (Runtime.menu === "wallpaper" && wallpaperPanel.dismiss())
            return;
        if (Runtime.menu === "display" && Display.scaleBusy)
            Display.revertScale();
        else if (passwordPrompt || confirmation)
            dismissOrBack();
        else
            Runtime.closeMenu();
    }
    function adjust(direction) {
        var item = filtered[list.currentIndex];
        if (!item?.adjust || confirmation || passwordPrompt)
            return false;
        item.adjust(direction);
        if (!controlsNavigation)
            focusTimer.restart();
        return true;
    }
    function horizontalKey(event, direction) {
        // Modified arrows keep text selection/editing and Alt+Left navigation.
        if (event.modifiers !== Qt.NoModifier || confirmation || passwordPrompt)
            return false;
        if (selectedRow?.section && !search.text.trim()) {
            toggleSection(selectedRow.section, direction > 0);
            return true;
        }
        if (!controlsNavigation)
            return adjust(direction);
        if (direction < 0) {
            if (Runtime.menuHistory.length)
                back();
        } else if (selectedRow?.submenu)
            activate();
        // A root-level Left or a leaf-level Right must not edit or activate.
        return true;
    }
    function listKey(event) {
        if (!controlsNavigation || confirmation || passwordPrompt)
            return false;
        var modifiers = event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier);
        if (modifiers === Qt.ControlModifier) {
            if (event.key === Qt.Key_Plus || event.key === Qt.Key_Equal)
                return adjust(1);
            if (event.key === Qt.Key_Minus)
                return adjust(-1);
        }
        if (event.key === Qt.Key_Backspace && event.modifiers === Qt.NoModifier && !search.text) {
            if (Runtime.menuHistory.length)
                back();
            return true;
        }
        return false;
    }
    function requestPower(action) {
        if (Config.preview) {
            Runtime.report("Power actions are disabled in preview");
            return;
        }
        if (action === "lock" || action === "suspend") {
            powerRequested(action);
            Runtime.closeMenu();
        } else {
            confirmation = action;
            cancelPower.forceActiveFocus(Qt.TabFocusReason);
        }
    }
    function refresh() {
        var menu = Runtime.menu;
        var items = [];
        if (menu === "clipboard") {
            var serial = ++requestSerial;
            rows = [];
            Runtime.run([Config.bin.cliphist, "list"], function (code, out) {
                if (serial !== root.requestSerial || Runtime.menu !== "clipboard")
                    return;
                var entries = Logic.clipboardEntries(out);
                root.rows = entries.map(entry => {
                    var item = root.row(entry.image ? "Image" : entry.title.trim() || "(whitespace)", () => root.restoreClipboard(entry.id), entry.image ? entry.title.replace(/^\[\[ binary data (.*) \]\]$/, "$1") : "Text");
                    item.id = entry.id;
                    item.image = entry.image;
                    // Copied image paths (e.g. screenshots) preview the file.
                    // Long paths are truncated here; decode fills them in.
                    item.imageFile = entry.image ? "" : Logic.clipboardImageFile(entry.title);
                    return item;
                });
                if (code) {
                    Runtime.report("Clipboard history could not be loaded");
                    return;
                }
                var images = entries.filter(entry => entry.image).map(entry => entry.id);
                if (!images.length)
                    return;
                Runtime.run([Config.bin.clipboardThumbs].concat(images), function (thumbCode, thumbOut) {
                    if (serial !== root.requestSerial || Runtime.menu !== "clipboard")
                        return;
                    var paths = Logic.clipboardThumbs(thumbOut);
                    root.rows = root.rows.map(item => {
                        if (!paths[item.id])
                            return item;
                        var copy = Object.assign({}, item);
                        copy.thumbnail = "file://" + paths[item.id];
                        return copy;
                    });
                });
            });
            return;
        } else if (menu === "wallpaper") {
            rows = [];
            return;
        } else if (menu === "files") {
            items.push(row("↑ Parent directory", () => navigate(folderPath.replace(/\/?[^/]+\/?$/, "") || "/"), folderPath, "", true));
            items.push(row("Open this folder", () => {
                Runtime.launch([Config.bin.xdgOpen, folderPath]);
                Runtime.closeMenu();
            }));
            for (var i = 0; i < folders.count; i++) {
                var name = folders.get(i, "fileName"), directory = folders.get(i, "fileIsDir"), path = folders.get(i, "filePath");
                items.push(fileRow(name, path, directory, folders.get(i, "fileUrl")));
            }
        } else if (menu === "aliases" || menu === "lazyvim") {
            // Cheat-sheet format: "## Section" starts a group, "# ..." is a
            // file comment, "command   # description" is one entry.
            // The NixOS cheatsheet shows the shortcut first. Enter copies it.
            const commandFirst = menu === "aliases";
            let group = "";
            reference.text().split("\n").forEach(line => {
                const heading = /^##\s+(.+)$/.exec(line);
                if (heading) {
                    group = heading[1].trim();
                    const name = group;
                    const header = row(group, () => root.toggleSection(name));
                    header.id = "section:" + group;
                    header.section = group;
                    items.push(header);
                } else if (line.trim() && !/^#\s/.test(line)) {
                    const parts = line.split(/\s+#\s+/);
                    const command = parts[0].trim();
                    const description = parts.slice(1).join(" # ").trim();
                    const entry = row(commandFirst ? command : description || command, () => {
                        Runtime.launch([Config.bin.wlCopy, "--", command]);
                        Runtime.closeMenu();
                        Runtime.report("Copied " + command);
                    });
                    if (description)
                        entry.value = commandFirst ? description : command;
                    entry.keywords = command + " " + description + " " + group;
                    entry.group = group;
                    items.push(entry);
                }
            });
        } else if (menu === "todos") {
            items = Reminders.tasks.map((task, i) => row((Reminders.isOverdue(task) ? "⚠ " : "") + Reminders.items[i], () => {
                    Reminders.openTask(task);
                    Runtime.closeMenu();
                }, task.project));
            items.push(row("Open TickTick", () => Reminders.openTask(), Reminders.status));
            items.push(row("Refresh", () => Reminders.refresh(), Reminders.syncing ? "Syncing TickTick…" : "Check for task changes"));
        } else if (menu === "audio") {
            items = Audio.sinks.map(n => row((n === Audio.sink ? "✓ " : "") + n.description, () => Audio.select(n), "Output"));
            items = items.concat(Audio.sources.map(n => row((n === Audio.source ? "✓ " : "") + n.description, () => Audio.select(n), "Input")));
        } else if (menu === "wifi") {
            items.push(row(Networking.wifiEnabled ? "Turn Wi-Fi off" : "Turn Wi-Fi on", () => {
                if (!Config.preview)
                    Networking.wifiEnabled = !Networking.wifiEnabled;
            }));
            items = items.concat(wifiNetworks.slice().sort((a, b) => (b.signalStrength || 0) - (a.signalStrength || 0)).map(n => row((n.connected ? "✓ " : "") + n.name, () => connectNetwork(n), (n.connected ? "Connected · click to disconnect" : n.known ? "Saved" : "Available") + (n.signalStrength === undefined ? "" : " · " + Math.round(n.signalStrength * 100) + "%"))));
            items.push(row("Hidden networks / advanced settings", () => {
                Runtime.launchApp([Config.bin.kitty, "-e", Config.bin.nmtui]);
                Runtime.closeMenu();
            }));
        } else if (menu === "bluetooth") {
            items = Bluetooth.adapters.values.map(a => row(a.enabled ? "Turn Bluetooth off" : "Turn Bluetooth on", () => {
                    if (!Config.preview)
                        a.enabled = !a.enabled;
                }, a.name));
            items = items.concat(bluetoothDevices.map(d => row((d.connected ? "✓ " : "") + d.name, () => {
                    if (!Config.preview)
                        d.connected = !d.connected;
                }, d.paired ? "Paired" : "Pair in Bluetooth settings")));
            items.push(row("Pair / manage devices", () => {
                Runtime.launchApp([Config.bin.bluetooth]);
                Runtime.closeMenu();
            }));
        } else if (menu === "powerProfiles") {
            items = [row("Power saver", () => setProfile(PowerProfile.PowerSaver)), row("Balanced", () => setProfile(PowerProfile.Balanced))];
            if (PowerProfiles.hasPerformanceProfile)
                items.push(row("Performance", () => setProfile(PowerProfile.Performance)));
        } else if (menu === "status") {
            items = [
                row("CPU " + Math.round(Metrics.cpu) + "%", () => Runtime.launchApp([Config.bin.kitty, "--class", "btop-popup", "-e", Config.bin.btop]), Metrics.temperature === null ? "Temperature unavailable" : Math.round(Metrics.temperature) + " °C"),
                row("Memory " + Metrics.ram.percent + "%", () => Runtime.launchApp([Config.bin.kitty, "--class", "btop-popup", "-e", Config.bin.btop]), (Metrics.ram.used / 1048576).toFixed(1) + " / " + (Metrics.ram.total / 1048576).toFixed(1) + " GiB"),
                row("Battery " + (Battery.present ? Battery.percent + "%" : "AC"), () => {}, Battery.band),
                row("Network", () => openPage("wifi"), Metrics.networkRate, "", true),
                row("Bluetooth", () => openPage("bluetooth"), "", "", true),
                row("Audio and microphone", () => openPage("audio"), "", "", true),
                row("Night light", () => Display.toggleNightlight(), Preferences.nightlight ? Preferences.temperature + " K" : "Off")
            ];
        }
        rows = items;
    }
    function navigate(path) {
        folderPath = path;
        Preferences.folder = path;
    }
    function fileRow(name, path, directory, url) {
        var item = row((directory ? "▸ " : "") + name, () => {
            if (directory)
                navigate(path);
            else {
                Runtime.launch([Config.bin.xdgOpen, path]);
                Runtime.closeMenu();
            }
        }, directory ? "Folder" : "File", "", directory);
        return item;
    }
    function connectNetwork(network) {
        if (Config.preview)
            return;
        if (network.connected) {
            network.disconnect();
            return;
        }
        pendingWifi = network;
        network.connect();
    }
    function setProfile(profile) {
        if (!Config.preview)
            PowerProfiles.profile = profile;
        Runtime.closeMenu();
    }
    function activate() {
        if (confirmation || passwordPrompt)
            return;
        var item = filtered[list.currentIndex];
        if (item) {
            item.action();
            focusTimer.restart();
        }
    }
    function toggleSection(name, open) {
        if (search.text.trim()) {
            const shown = Object.assign({}, revealedSections);
            shown[name] = !shown[name];
            selectionKey = "section:" + name;
            revealedSections = shown;
            if (shown[name])
                Qt.callLater(() => list.positionViewAtIndex(list.currentIndex, ListView.Beginning));
            return;
        }
        var next = Object.assign({}, expandedSections);
        next[name] = open === undefined ? !next[name] : open;
        if (!!next[name] === !!expandedSections[name])
            return;
        selectionKey = "section:" + name;
        expandedSections = next;
        // Bring the opened group into view below its header.
        if (next[name])
            Qt.callLater(() => list.positionViewAtIndex(list.currentIndex, ListView.Beginning));
    }
    function loadClipboardPreview() {
        var item = selectedRow;
        if (!clipboardPage || !item || item.image || item.id === clipboardPreviewId)
            return;
        var id = item.id, serial = requestSerial;
        clipboardPreviewId = id;
        clipboardPreviewText = item.title;
        clipboardPreviewImage = item.imageFile;
        Runtime.run([Config.bin.cliphist, "decode", id], function (code, out) {
            if (serial !== root.requestSerial || root.clipboardPreviewId !== id || code)
                return;
            root.clipboardPreviewText = out.length > 20000 ? out.slice(0, 20000) + "\n…" : out;
            root.clipboardPreviewImage = Logic.clipboardImageFile(out);
        });
    }
    onSelectedRowChanged: if (clipboardPage)
        clipboardPreviewTimer.restart()
    function restoreClipboard(id) {
        if (Config.preview || clipboardBusy)
            return;
        clipboardBusy = true;
        var serial = requestSerial;
        Runtime.run([Config.bin.clipboard, id], function (code) {
            root.clipboardBusy = false;
            if (serial !== root.requestSerial || Runtime.menu !== "clipboard")
                return;
            if (code) {
                Runtime.report("Could not copy this entry. It may have been removed from history.");
                root.refresh();
            } else {
                Runtime.closeMenu();
            }
        });
    }
    onWifiNetworksChanged: if (Runtime.menu === "wifi")
        refresh()
    onBluetoothDevicesChanged: if (Runtime.menu === "bluetooth")
        refresh()
    onFolderPathChanged: search.text = ""
    onVisibleChanged: if (visible) {
        pointerPositionKnown = false;
        reveal.restart();
        search.text = "";
        confirmation = "";
        passwordPrompt = "";
        pendingWifi = null;
        expandedSections = {};
        revealedSections = {};
        clipboardPreviewId = "";
        refresh();
        focusTimer.restart();
    }
    Connections {
        target: Runtime
        function onMenuChanged() {
            root.requestSerial++;
            root.passwordPrompt = "";
            root.pendingWifi = null;
            root.confirmation = "";
            password.text = "";
            root.selectionKey = "";
            root.expandedSections = {};
            root.revealedSections = {};
            root.clipboardPreviewId = "";
            search.text = "";
            if (Runtime.menu === "controls" || Runtime.menu === "display")
                Display.refreshBrightness();
            if (!Runtime.menu) {
                root.trayHandle = null;
                root.trayTitle = "";
            }
            root.refresh();
            focusTimer.restart();
        }
    }
    Connections {
        target: Config
        function onSelectedThemeChanged() {
            if (Runtime.menu === "wallpaper") root.refresh();
        }
    }
    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() {
            if (Runtime.menu === "apps")
                root.refresh();
        }
    }
    Connections {
        target: Reminders
        function onItemsChanged() {
            if (Runtime.menu === "todos")
                root.refresh();
        }
        function onOverdueChanged() {
            if (Runtime.menu === "todos")
                root.refresh();
        }
        function onStatusChanged() {
            if (Runtime.menu === "todos")
                root.refresh();
        }
    }
    Connections {
        target: Audio
        function onSinkChanged() {
            if (Runtime.menu === "audio")
                root.refresh();
        }
        function onSinksChanged() {
            if (Runtime.menu === "audio")
                root.refresh();
        }
        function onSourceChanged() {
            if (Runtime.menu === "audio")
                root.refresh();
        }
        function onSourcesChanged() {
            if (Runtime.menu === "audio")
                root.refresh();
        }
    }
    Connections {
        target: Preferences
        function onAppLaunchCountsChanged() {
            if (Runtime.menu === "apps")
                root.refresh();
        }
        function onInitializedChanged() {
            if (Preferences.folder)
                root.folderPath = Preferences.folder;
        }
        function onNightlightChanged() {
            if (Runtime.menu === "power" || Runtime.menu === "status")
                root.refresh();
        }
    }
    Instantiator {
        model: root.wifiNetworks
        delegate: Connections {
            required property var modelData
            target: modelData
            function onConnectedChanged() {
                if (Runtime.menu === "wifi")
                    root.refresh();
            }
            function onSignalStrengthChanged() {
                if (Runtime.menu === "wifi")
                    root.refresh();
            }
        }
    }
    Instantiator {
        model: Bluetooth.devices
        delegate: Connections {
            required property var modelData
            target: modelData
            function onConnectedChanged() {
                if (Runtime.menu === "bluetooth")
                    root.refresh();
            }
            function onPairedChanged() {
                if (Runtime.menu === "bluetooth")
                    root.refresh();
            }
        }
    }
    Instantiator {
        model: Bluetooth.adapters
        delegate: Connections {
            required property var modelData
            target: modelData
            function onEnabledChanged() {
                if (Runtime.menu === "bluetooth")
                    root.refresh();
            }
        }
    }
    Connections {
        target: root.pendingWifi
        ignoreUnknownSignals: true
        function onConnectionFailed(reason) {
            if (reason === ConnectionFailReason.NoSecrets) {
                root.passwordPrompt = "Password for " + root.pendingWifi.name;
                password.forceActiveFocus();
            } else
                Runtime.report("Wi-Fi connection failed: " + ConnectionFailReason.toString(reason));
        }
        function onConnectedChanged() {
            root.refresh();
        }
    }
    Instantiator {
        model: Networking.devices
        delegate: QtObject {
            required property var modelData
            property bool scan: root.visible && Runtime.menu === "wifi" && !Config.preview
            onScanChanged: if (modelData.type === DeviceType.Wifi)
                modelData.scannerEnabled = scan
        }
    }
    Connections {
        target: Networking
        function onWifiEnabledChanged() {
            if (Runtime.menu === "wifi")
                root.refresh();
        }
    }
    FolderListModel {
        id: folders
        folder: "file://" + encodeURIComponent(root.folderPath).replace(/%2F/g, "/")
        showDotAndDotDot: false
        showHidden: false
        sortField: FolderListModel.Name
        sortCaseSensitive: false
        showDirsFirst: true
        onCountChanged: if (Runtime.menu === "files")
            root.refresh()
        onStatusChanged: if (status === FolderListModel.Ready && Runtime.menu === "files")
            root.refresh()
    }
    ReferenceFile {
        id: reference
        sourcePath: Runtime.menu === "aliases" ? Config.paths.aliases : Runtime.menu === "lazyvim" ? Config.paths.lazyvim : ""
        onReady: root.refresh()
    }
    Timer {
        interval: 5000
        repeat: true
        running: root.visible && Runtime.menu === "status"
        onTriggered: root.refresh()
    }
    Timer {
        interval: 3000
        repeat: true
        running: root.visible && (Runtime.menu === "controls" || Runtime.menu === "display")
        onTriggered: Display.refreshBrightness()
    }
    Timer {
        id: clipboardPreviewTimer
        interval: 60
        onTriggered: root.loadClipboardPreview()
    }
    Timer {
        id: focusTimer
        interval: 40
        onTriggered: if (root.visible) {
            if (root.confirmation)
                cancelPower.forceActiveFocus(Qt.TabFocusReason);
            else if (root.passwordPrompt)
                password.forceActiveFocus();
            else if (root.namingDesktop)
                desktopNameEditor.focusDefault();
            else if (Runtime.menu === "wallpaper")
                wallpaperPanel.focusDefault();
            else if (search.visible)
                search.forceActiveFocus();
            else if (Runtime.menu === "notifications")
                dndButton.forceActiveFocus(Qt.TabFocusReason);
            else if (Runtime.menu === "calendar")
                calendar.focusDefault();
            else if (Runtime.menu === "audio")
                audioPanel.focusDefault();
            else if (Runtime.menu === "wifi")
                wifiPanel.focusDefault();
            else if (Runtime.menu === "display")
                displayPanel.focusDefault();
            else if (Runtime.menu === "battery")
                batteryPanel.focusDefault();
        }
    }
    Shortcut {
        sequence: "Escape"
        enabled: root.visible
        onActivated: root.dismissOrClose()
    }
    Shortcut {
        sequence: "Ctrl+D"
        enabled: root.visible && !!root.selectedRow?.favoriteKey
        onActivated: root.toggleFavorite()
    }
    Shortcut {
        sequence: "Alt+Left"
        enabled: root.visible && Runtime.menuHistory.length > 0
        onActivated: root.dismissOrBack()
    }
    Shortcut {
        sequence: "Ctrl+L"
        enabled: root.visible && ((search.visible && search.enabled) || Runtime.menu === "wallpaper")
        onActivated: {
            if (Runtime.menu === "wallpaper") wallpaperPanel.focusDefault();
            else { search.forceActiveFocus(); search.selectAll(); }
        }
    }
    MouseArea {
        anchors.fill: parent
        onClicked: Runtime.closeMenu()
    }
    Glass {
        id: card
        surface: root.surfaceName
        width: Math.min(root.settingsPanel ? 540 : Runtime.menu === "controls" || root.namingDesktop || root.fromBar ? 480 : root.clipboardPage ? 1080 : 720, root.width - 32)
        height: Math.min(root.namingDesktop ? desktopNameEditor.implicitHeight + 152 : root.settingsPanel ? Math.max(360, (root.settingsPanelItem?.bodyHeight || 0) + 184 + (root.passwordPrompt ? 125 : 0) + (Runtime.message ? 50 : 0) + (Config.preview ? 26 : 0)) : Runtime.menu === "controls" ? 520 : root.fromBar ? 560 : 650, root.height - 80)
        x: root.settingsPanel ? root.width - width - 16 : root.fromBar ? Math.max(16, Math.min(root.width - width - 16, Runtime.menuAnchorX - width / 2)) : (root.width - width) / 2
        y: root.fromBar || root.settingsPanel ? (Config.preview ? root.height - Config.bar.height - Config.bar.margin - height - 12 : Config.bar.height + Config.bar.margin + 12) : (root.height - height) / 2
        transformOrigin: root.fromBar ? (Config.preview ? Item.Bottom : Item.Top) : Item.Center
        MouseArea {
            anchors.fill: parent
        }
        HoverHandler {
            // Opening or rebuilding rows under a stationary cursor is not
            // pointer navigation. Track scene positions across layout changes.
            parent: root.contentItem
            blocking: false
            onPointChanged: root.movePointer(point.scenePosition)
        }
        ColumnLayout {
            anchors {
                fill: parent
                margins: Config.spacing.panelPadding
            }
            spacing: Config.spacing.rowGap
            RowLayout {
                Chip {
                    objectName: "menuBack"
                    text: "‹"
                    visible: Runtime.menuHistory.length > 0
                    Accessible.name: "Back"
                    onClicked: root.dismissOrBack()
                }
                Text {
                    text: root.heading
                    elide: Text.ElideRight
                    Layout.minimumWidth: 0
                    font.family: Config.theme.uiFont
                    font.pixelSize: Config.fonts.displayLarge
                    color: Config.theme.text
                    Layout.fillWidth: true
                }
                Chip {
                    text: "×"
                    onClicked: Runtime.closeMenu()
                }
            }
            Text {
                objectName: "menuBreadcrumb"
                visible: root.breadcrumb !== ""
                text: root.breadcrumb
                textFormat: Text.PlainText
                elide: Text.ElideMiddle
                color: Config.theme.dim
                font.pixelSize: Config.fonts.bodySmall
                Layout.fillWidth: true
            }
            Text {
                visible: Config.preview
                text: "Preview · device and session actions disabled"
                color: Config.theme.warning
                font.pixelSize: Config.fonts.bodySmall
            }
            RowLayout {
                visible: root.settingsPanel
                Layout.fillWidth: true
                spacing: 6
                Repeater {
                    model: [
                        {
                            id: "audio",
                            title: "Audio"
                        },
                        {
                            id: "wifi",
                            title: "Wi-Fi"
                        },
                        {
                            id: "display",
                            title: "Display"
                        },
                        {
                            id: "battery",
                            title: "Battery"
                        }
                    ]
                    SettingsButton {
                        required property var modelData
                        Layout.fillWidth: true
                        text: modelData.title
                        selected: Runtime.menu === modelData.id
                        enabled: !Display.scaleBusy && !root.passwordPrompt
                        onClicked: Runtime.menu = modelData.id
                    }
                }
            }
            TextField {
                id: search
                objectName: "menuSearch"
                visible: !root.settingsPanel && !root.namingDesktop && Runtime.menu !== "wallpaper" && Runtime.menu !== "calendar" && Runtime.menu !== "notifications"
                enabled: !root.confirmation && !root.passwordPrompt
                Layout.fillWidth: true
                placeholderTextColor: Config.theme.dim
                placeholderText: Runtime.menu === "files" ? root.folderPath : Runtime.menu === "controls" ? "Search menu…" : "Search…"
                color: Config.theme.text
                font.pixelSize: Config.fonts.heading
                selectByMouse: true
                background: Rectangle {
                    radius: 9
                    color: Config.theme.surface
                    border.color: search.activeFocus ? Config.theme.accent : Config.theme.border
                }
                onAccepted: root.activate()
                onTextEdited: {
                    root.selectionKey = "";
                    root.selectIndex(0);
                }
                Keys.onDownPressed: root.selectIndex(list.currentIndex + 1)
                Keys.onUpPressed: root.selectIndex(list.currentIndex - 1)
                Keys.onLeftPressed: event => event.accepted = root.horizontalKey(event, -1)
                Keys.onRightPressed: event => event.accepted = root.horizontalKey(event, 1)
                Keys.onPressed: event => event.accepted = root.listKey(event)
            }
            Text {
                visible: Runtime.message !== ""
                text: Runtime.message
                color: Config.theme.warning
                wrapMode: Text.Wrap
                Layout.fillWidth: true
            }
            Text {
                visible: Runtime.menu === "clipboard" && !Runtime.message
                text: root.clipboardBusy ? "Copying…" : "Select an entry to copy, then paste in your app."
                color: Config.theme.dim
                font.family: Config.theme.uiFont
                font.pixelSize: Config.fonts.body
                Layout.fillWidth: true
                wrapMode: Text.Wrap
            }
            ColumnLayout {
                visible: root.passwordPrompt !== ""
                Layout.fillWidth: true
                Text {
                    text: root.passwordPrompt
                    color: Config.theme.text
                }
                TextField {
                    id: password
                    objectName: "wifiPassword"
                    Layout.fillWidth: true
                    echoMode: TextInput.Password
                    color: Config.theme.text
                    background: Rectangle {
                        color: Config.theme.surface
                        radius: 8
                    }
                    onAccepted: {
                        if (root.pendingWifi && !Config.preview)
                            root.pendingWifi.connectWithPsk(text);
                        text = "";
                        root.passwordPrompt = "";
                        focusTimer.restart();
                    }
                }
                Chip {
                    text: "Connect"
                    onClicked: password.accepted()
                }
            }
            RowLayout {
                visible: root.confirmation !== ""
                Text {
                    text: "Confirm " + root.confirmation + "?"
                    color: Config.theme.warning
                    Layout.fillWidth: true
                }
                Chip {
                    id: cancelPower
                    objectName: "cancelPower"
                    text: "Cancel"
                    onClicked: root.dismissOrBack()
                }
                Chip {
                    objectName: "confirmPower"
                    text: "Confirm"
                    onClicked: {
                        root.powerRequested(root.confirmation);
                        Runtime.closeMenu();
                    }
                }
            }
            RowLayout {
                visible: Runtime.menu === "notifications"
                Chip {
                    id: dndButton
                    objectName: "notificationDnd"
                    text: Preferences.dnd ? "DND on" : "DND off"
                    highlighted: Preferences.dnd
                    onClicked: Preferences.dnd = !Preferences.dnd
                }
                Chip {
                    text: "Clear all"
                    onClicked: Notifications.clear()
                }
            }
            RowLayout {
                visible: root.listPage
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 14
                ListView {
                    id: list
                    objectName: "menuList"
                    visible: root.listPage
                    enabled: !root.confirmation && !root.passwordPrompt
                    Layout.fillWidth: !root.clipboardPage
                    Layout.preferredWidth: root.clipboardPage ? Math.round(card.width * 0.42) : -1
                    Layout.fillHeight: true
                    opacity: enabled ? 1 : 0.4
                    clip: true
                    keyNavigationEnabled: true
                    Keys.onReturnPressed: root.activate()
                    Keys.onEnterPressed: root.activate()
                    Keys.onLeftPressed: event => event.accepted = root.horizontalKey(event, -1)
                    Keys.onRightPressed: event => event.accepted = root.horizontalKey(event, 1)
                    Keys.onPressed: event => event.accepted = root.listKey(event)
                    model: root.filtered
                    // Assigning a new model resets currentIndex to 0, so restore the
                    // selection after the reset rather than on root.filteredChanged.
                    onModelChanged: currentIndex = Math.max(0, root.filtered.findIndex(item => (item.id || item.title) === root.selectionKey))
                    spacing: 4
                    ScrollBar.vertical: ScrollBar {}
                    delegate: ItemDelegate {
                        id: rowDelegate
                        required property var modelData
                        required property int index
                        readonly property bool sectionHeader: !!modelData.section
                        readonly property bool commandEntry: root.sectionedPage && !sectionHeader
                        width: list.width
                        height: root.categoryPage ? Math.min(48, Math.floor((list.height - list.spacing * (root.filtered.length - 1)) / Math.max(1, root.filtered.length))) : root.clipboardPage ? 58 : sectionHeader ? 46 : commandEntry ? Math.max(40, implicitContentHeight + topPadding + bottomPadding) : subtitle.visible ? 65 : 44
                        // Entries sit indented under their section header.
                        leftPadding: commandEntry && modelData.group ? 38 : horizontalPadding
                        highlighted: ListView.isCurrentItem
                        focusPolicy: Qt.NoFocus
                        background: Rectangle {
                            radius: 9
                            color: rowDelegate.highlighted ? Qt.alpha(Config.theme.text, Config.controls.hoverFillAlpha) : rowDelegate.sectionHeader ? Qt.alpha(Config.theme.accent, rowDelegate.modelData.expanded ? 0.1 : 0.05) : "transparent"
                            border.color: rowDelegate.highlighted ? Config.theme.accent : "transparent"
                        }
                        contentItem: RowLayout {
                            spacing: 10
                            Text {
                                visible: !!rowDelegate.modelData.glyph || rowDelegate.sectionHeader
                                text: rowDelegate.sectionHeader ? (rowDelegate.modelData.expanded ? "▾" : "▸") : rowDelegate.modelData.glyph || ""
                                font.family: Config.theme.uiFont
                                font.pixelSize: rowDelegate.sectionHeader ? Config.fonts.displayLarge * 0.7 : Config.fonts.heading
                                color: Config.theme.accent
                                horizontalAlignment: Text.AlignHCenter
                                Layout.preferredWidth: visible ? (rowDelegate.sectionHeader ? 18 : 26) : 0
                            }
                            Image {
                                visible: modelData.icon !== ""
                                source: modelData.icon ? Quickshell.iconPath(modelData.icon) : ""
                                Layout.preferredWidth: visible ? 26 : 0
                                Layout.preferredHeight: 26
                                fillMode: Image.PreserveAspectFit
                            }
                            Rectangle {
                                // Clipboard images get a small thumbnail; the
                                // preview pane shows the full picture.
                                visible: root.clipboardPage && !!(rowDelegate.modelData.image || rowDelegate.modelData.imageFile)
                                color: Qt.alpha(Config.theme.text, 0.05)
                                radius: 6
                                clip: true
                                Layout.preferredWidth: visible ? 56 : 0
                                Layout.preferredHeight: 40
                                Image {
                                    anchors.fill: parent
                                    anchors.margins: 2
                                    visible: !!source.toString()
                                    source: rowDelegate.modelData.thumbnail || rowDelegate.modelData.imageFile || ""
                                    asynchronous: true
                                    cache: false
                                    fillMode: Image.PreserveAspectFit
                                    sourceSize.height: 80
                                }
                            }
                            ColumnLayout {
                                spacing: 3
                                Layout.fillWidth: true
                                Text {
                                    text: modelData.title
                                    color: rowDelegate.sectionHeader ? Config.theme.accent : Config.theme.text
                                    font.family: rowDelegate.commandEntry && Runtime.menu === "aliases" ? Config.theme.font : Config.theme.uiFont
                                    font.pixelSize: rowDelegate.sectionHeader ? Config.fonts.body : root.clipboardPage ? Config.fonts.body : Config.fonts.heading
                                    font.bold: rowDelegate.sectionHeader
                                    font.capitalization: rowDelegate.sectionHeader ? Font.AllUppercase : Font.MixedCase
                                    font.letterSpacing: rowDelegate.sectionHeader ? 1.2 : 0
                                    textFormat: Text.PlainText
                                    wrapMode: rowDelegate.commandEntry ? Text.Wrap : Text.NoWrap
                                    elide: rowDelegate.commandEntry ? Text.ElideNone : Text.ElideRight
                                    maximumLineCount: root.clipboardPage ? 1 : 1000
                                    Layout.fillWidth: true
                                }
                                Text {
                                    id: subtitle
                                    visible: !root.categoryPage && !!rowDelegate.modelData?.subtitle
                                    text: modelData.subtitle
                                    color: Config.theme.dim
                                    font.family: Config.theme.uiFont
                                    font.pixelSize: Config.fonts.bodySmall
                                    textFormat: Text.PlainText
                                    elide: Text.ElideRight
                                    Layout.fillWidth: true
                                }
                            }
                            Text {
                                visible: !!rowDelegate.modelData.favoriteKey && Preferences.favoriteItems.indexOf(rowDelegate.modelData.favoriteKey) >= 0
                                text: "★"
                                color: Config.theme.accent
                                font.family: Config.theme.uiFont
                                font.pixelSize: Config.fonts.body
                            }
                            Rectangle {
                                // Entry count badge on cheat-sheet section headers.
                                visible: rowDelegate.sectionHeader
                                radius: height / 2
                                color: Qt.alpha(Config.theme.accent, 0.16)
                                Layout.preferredHeight: 22
                                Layout.preferredWidth: Math.max(30, countLabel.implicitWidth + 16)
                                Text {
                                    id: countLabel
                                    anchors.centerIn: parent
                                    text: search.text.trim() && rowDelegate.modelData.count < rowDelegate.modelData.total ? rowDelegate.modelData.count + " / " + rowDelegate.modelData.total : String(rowDelegate.modelData.count || 0)
                                    color: Config.theme.accent
                                    font.family: Config.theme.uiFont
                                    font.pixelSize: Config.fonts.bodySmall
                                    font.bold: true
                                }
                            }
                            Text {
                                visible: !rowDelegate.sectionHeader
                                text: rowDelegate.modelData.value || (rowDelegate.modelData.submenu ? "›" : "")
                                color: rowDelegate.commandEntry ? Config.theme.dim : Config.theme.accent
                                font.family: Config.theme.uiFont
                                font.pixelSize: Config.fonts.body
                                textFormat: Text.PlainText
                                wrapMode: rowDelegate.commandEntry ? Text.Wrap : Text.NoWrap
                                horizontalAlignment: Text.AlignRight
                                Layout.maximumWidth: rowDelegate.commandEntry ? list.width * 0.42 : Number.POSITIVE_INFINITY
                            }
                        }
                        onClicked: {
                            root.selectIndex(index);
                            root.activate();
                        }
                    }
                    Label {
                        anchors.centerIn: parent
                        visible: list.count === 0
                        text: search.text ? "No matches" : Runtime.menu === "favorites" ? "No favorites yet · press Ctrl+D on any item to add it" : Runtime.menu === "tray" ? "No tray applications" : Runtime.menu === "clipboard" ? "Clipboard history is empty" : "Nothing here yet"
                        color: Config.theme.dim
                    }
                }
                Rectangle {
                    id: preview
                    // Omarchy-style preview: the selected entry at full size.
                    objectName: "clipboardPreview"
                    visible: root.clipboardPage
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 12
                    color: Qt.alpha(Config.theme.surface, 0.6)
                    border.color: Qt.alpha(Config.theme.text, 0.1)
                    readonly property var entry: root.clipboardPage ? root.selectedRow : null
                    readonly property bool decoded: !!entry && root.clipboardPreviewId === entry.id
                    // Text entries naming an image file preview the picture;
                    // a missing or unreadable file falls back to the text.
                    readonly property string imageSource: !entry ? "" : entry.image ? entry.thumbnail || "" : decoded ? root.clipboardPreviewImage : entry.imageFile || ""
                    readonly property bool imageFile: !!entry && !entry.image && !!imageSource && previewImage.status !== Image.Error
                    readonly property bool showImage: !!entry?.image || imageFile
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 10
                        Image {
                            id: previewImage
                            objectName: "clipboardPreviewImage"
                            visible: preview.showImage
                            source: preview.imageSource
                            asynchronous: true
                            cache: false
                            smooth: true
                            mipmap: true
                            sourceSize.width: 1600
                            fillMode: Image.PreserveAspectFit
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Text {
                                anchors.centerIn: parent
                                visible: parent.status !== Image.Ready
                                text: "Loading preview…"
                                color: Config.theme.dim
                                font.family: Config.theme.uiFont
                            }
                        }
                        ScrollView {
                            id: previewScroll
                            visible: !!preview.entry && !preview.showImage
                            clip: true
                            contentWidth: availableWidth
                            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Text {
                                width: previewScroll.availableWidth
                                text: root.clipboardPreviewId === preview.entry?.id ? root.clipboardPreviewText : preview.entry?.title || ""
                                textFormat: Text.PlainText
                                wrapMode: Text.WrapAnywhere
                                color: Config.theme.text
                                font.family: Config.theme.font
                                font.pixelSize: Config.fonts.body
                                lineHeight: 1.15
                            }
                        }
                        Text {
                            visible: !preview.entry
                            text: "No entry selected"
                            color: Config.theme.dim
                            font.family: Config.theme.uiFont
                            Layout.alignment: Qt.AlignCenter
                            Layout.fillHeight: true
                        }
                        Rectangle {
                            visible: !!preview.entry
                            color: Qt.alpha(Config.theme.text, 0.1)
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                        }
                        Text {
                            visible: !!preview.entry
                            text: !preview.entry ? "" : preview.entry.image ? "Image · " + preview.entry.subtitle : preview.imageFile ? "Image file · " + Logic.fileUrlPath(preview.imageSource) : "Text · " + (preview.decoded ? root.clipboardPreviewText : preview.entry.title).length + " characters"
                            color: Config.theme.dim
                            elide: Text.ElideMiddle
                            font.family: Config.theme.uiFont
                            font.pixelSize: Config.fonts.bodySmall
                            Layout.fillWidth: true
                        }
                    }
                }
            }
            DesktopNameEditor {
                id: desktopNameEditor
                visible: root.namingDesktop
                Layout.fillWidth: true
                Layout.fillHeight: true
                onFinished: root.back()
            }
            AudioPanel {
                id: audioPanel
                objectName: "audioPanel"
                visible: Runtime.menu === "audio"
                Layout.fillWidth: true
                Layout.fillHeight: true
            }
            WifiPanel {
                id: wifiPanel
                objectName: "wifiPanel"
                visible: Runtime.menu === "wifi"
                enabled: !root.passwordPrompt
                Layout.fillWidth: true
                Layout.fillHeight: true
                onConnectRequested: network => root.connectNetwork(network)
            }
            DisplayPanel {
                id: displayPanel
                objectName: "displayPanel"
                visible: Runtime.menu === "display"
                Layout.fillWidth: true
                Layout.fillHeight: true
            }
            BatteryPanel {
                id: batteryPanel
                objectName: "batteryPanel"
                visible: Runtime.menu === "battery"
                Layout.fillWidth: true
                Layout.fillHeight: true
            }
            ScrollView {
                id: notificationScroll
                objectName: "notificationScroll"
                visible: Runtime.menu === "notifications"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: availableWidth
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                Column {
                    id: notificationColumn
                    width: notificationScroll.availableWidth
                    spacing: 8
                    Repeater {
                        model: Notifications.entries
                        NotificationCard {
                            required property var modelData
                            width: notificationColumn.width
                            entry: modelData
                            expandable: true
                            onFocusRequested: item => {
                                var position = item.mapToItem(notificationColumn, 0, 0).y;
                                var flickable = notificationScroll.contentItem as Flickable;
                                if (!flickable)
                                    return;
                                if (position < flickable.contentY)
                                    flickable.contentY = position;
                                else if (position + item.height > flickable.contentY + flickable.height)
                                    flickable.contentY = position + item.height - flickable.height;
                            }
                        }
                    }
                    Text {
                        visible: Notifications.entries.length === 0
                        text: "No notifications"
                        color: Config.theme.dim
                    }
                }
            }
            WallpaperPanel {
                id: wallpaperPanel
                objectName: "wallpaperPanel"
                active: Runtime.menu === "wallpaper"
                visible: active
                Layout.fillWidth: true
                Layout.fillHeight: true
            }
            CalendarPanel {
                id: calendar
                objectName: "menuCalendar"
                visible: Runtime.menu === "calendar"
                Layout.fillWidth: true
                Layout.fillHeight: true
            }
            Text {
                objectName: "menuKeyHints"
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Config.theme.dim
                font.family: Config.theme.uiFont
                font.pixelSize: Config.fonts.bodySmall
                text: Runtime.menu === "wallpaper" ? "Arrows  Select    Enter  Apply    Delete  Remove    Tab  Move focus    Esc  Back / close" : root.namingDesktop ? "Enter  Save    Tab  Move focus    Esc  Cancel" : root.confirmation || root.passwordPrompt ? "Tab  Move focus    Enter / Space  Activate    Esc  Cancel" : root.settingsPanel ? "Tab / Shift+Tab  Move    ← →  Adjust    Enter  Select    Esc  Back / close" : Runtime.menu === "calendar" ? "← →  Month    Home  Today    Tab  Move focus    Esc  Back / close" : Runtime.menu === "notifications" ? "Tab / Shift+Tab  Move focus    Enter / Space  Activate    Esc  Back / close" : root.listKeyHints
            }
        }
    }
    ParallelAnimation {
        id: reveal
        NumberAnimation {
            target: card
            property: "opacity"
            from: 0
            to: 1
            duration: 150
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: card
            property: "scale"
            from: 0.98
            to: 1
            duration: 180
            easing.type: Easing.OutCubic
        }
    }
}
