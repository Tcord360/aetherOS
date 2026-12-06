// SPDX-License-Identifier: GPL-3.0-or-later
// AetherOS Dock — magnification math (pure functions, no Qt types).
// Shared by the plasmoid (main.qml) and by tests/test_dock_magnify.js (node).
.pragma library

// Gaussian falloff: how strongly an icon `d` steps away from the cursor is zoomed.
// sigma ≈ 1 gives the familiar "three icons grow" curve; beyond 3 sigma we cut to 0.
function falloff(d, sigma) {
    if (Math.abs(d) > 3 * sigma) {
        return 0;
    }
    return Math.exp(-(d * d) / (2 * sigma * sigma));
}

// Icon sizes derived from the panel thickness so the dock adapts when the user
// resizes the panel: zoomed icons fill the plate, resting icons are 1/zoom of that.
function metrics(thickness, zoom, enabled) {
    var padTop = 7;                         // breathing room above a fully zoomed icon
    var padBottom = 8;                      // room for the running-app indicator
    var maxSize = Math.max(16, thickness - padTop - padBottom);
    var z = enabled ? Math.max(1, zoom) : 1;
    var rest = Math.max(16, Math.floor(maxSize / z));
    return { rest: rest, max: Math.round(rest * z), padTop: padTop, padBottom: padBottom };
}

// Extra length the row can grow by at full magnification (integral of the falloff),
// reserved on both ends so the panel never has to resize while hovering.
function reserve(rest, zoom, sigma) {
    var extra = 0;
    for (var d = -6; d <= 6; d++) {
        extra += falloff(d, sigma);
    }
    return Math.ceil(rest * (zoom - 1) * extra / 2) + 2;
}

// Target scale per icon. `mouse` is in the dock's coordinates (or < 0 when not
// hovering); distances are measured against the RESTING layout, so the targets
// never feed back into themselves.
function targetScales(count, mouse, restStart, step, zoom, sigma) {
    var out = [];
    for (var i = 0; i < count; i++) {
        if (mouse < 0 || zoom <= 1) {
            out.push(1);
            continue;
        }
        var center = restStart + step * (i + 0.5);
        out.push(1 + (zoom - 1) * falloff((mouse - center) / step, sigma));
    }
    return out;
}

// Positions for the (animated) widths. While hovering, the point under the
// cursor stays under the cursor (macOS behaviour); otherwise the row is centred.
// Returns { start, xs } with xs[i] = left edge of item i.
function layout(widths, containerWidth, mouse, restStart, step) {
    var total = 0;
    var i;
    for (i = 0; i < widths.length; i++) {
        total += widths[i];
    }
    var start = (containerWidth - total) / 2;
    if (mouse >= 0 && widths.length > 0) {
        // u = cursor position in "resting icon units"; outside the row the margin is unscaled,
        // so hovering in the end margins keeps the nearest end of the row fixed (no jumps).
        var n = widths.length;
        var u = (mouse - restStart) / step;
        var p;
        if (u <= 0) {
            p = u * step;
        } else if (u >= n) {
            p = total + (u - n) * step;
        } else {
            var k = Math.floor(u);
            var before = 0;
            for (i = 0; i < k; i++) {
                before += widths[i];
            }
            p = before + (u - k) * widths[k];
        }
        var anchored = mouse - p;
        if (total <= containerWidth) {
            start = Math.min(Math.max(anchored, 0), containerWidth - total);
        }
    }
    var xs = [];
    var x = start;
    for (i = 0; i < widths.length; i++) {
        xs.push(x);
        x += widths[i];
    }
    return { start: start, xs: xs, total: total };
}
