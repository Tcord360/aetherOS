// AetherOS default Plasma layout (runs once, when a user first logs in).
// A thin top bar (launcher, global menu, tray, clock) plus a centred floating
// dock that moves out of the way of windows. Uses the Plasma scripting API:
// https://develop.kde.org/docs/plasma/scripting/

var desktops = desktopsForActivity(currentActivity());
for (var i = 0; i < desktops.length; i++) {
    desktops[i].wallpaperPlugin = "org.kde.image";
}

// ---- top bar ---------------------------------------------------------------
var top = new Panel;
top.location = "top";
top.height = Math.round(gridUnit * 1.6);
top.floating = false;
top.opacity = "translucent";                 // glass shows through; tuner may switch to opaque

var launcher = top.addWidget("org.kde.plasma.kickoff");
launcher.currentConfigGroup = ["General"];
launcher.writeConfig("icon", "start-here-kde-symbolic");
top.addWidget("org.kde.plasma.appmenu");      // global menu for the focused app
top.addWidget("org.kde.plasma.panelspacer");
top.addWidget("org.kde.plasma.systemtray");
var clock = top.addWidget("org.kde.plasma.digitalclock");
clock.currentConfigGroup = ["Appearance"];
clock.writeConfig("showDate", true);
clock.writeConfig("dateFormat", "shortDate");

// ---- dock ------------------------------------------------------------------
// AetherOS Dock: pinned + running apps, spring magnification, built-in Trash.
// Icons zoom inside the panel, so the panel is taller than the resting icons.
var dock = new Panel;
dock.location = "bottom";
dock.alignment = "center";
dock.lengthMode = "fit";                       // width follows the dock's (constant) length
dock.height = Math.round(gridUnit * 4.6);      // ≈ 52 px resting / 68 px magnified icons (Cutefish-sized)
dock.floating = true;
dock.hiding = "dodgewindows";                  // slides away when a window overlaps it
dock.opacity = "translucent";

var tasks = dock.addWidget("org.aetheros.dock");
tasks.currentConfigGroup = ["General"];
tasks.writeConfig("launchers", [
    "applications:org.kde.dolphin.desktop",
    "applications:firefox.desktop",
    "applications:org.kde.konsole.desktop",
    "applications:org.kde.discover.desktop",
    "applications:systemsettings.desktop",
    "applications:aether-setup.desktop"
].join(","));
tasks.writeConfig("magnification", true);
tasks.writeConfig("zoom", 1.3);
