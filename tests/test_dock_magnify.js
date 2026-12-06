// SPDX-License-Identifier: GPL-3.0-or-later
// node tests/test_dock_magnify.js — checks the dock magnification math.
"use strict";
const fs = require("fs");
const path = require("path");
const assert = require("assert");

// Load the QML ".pragma library" file as plain JS.
const src = fs.readFileSync(path.join(__dirname, "../src/dock/org.aetheros.dock/contents/ui/magnify.js"), "utf8")
    .replace(/^\.pragma library\s*$/m, "");
const M = new Function(src + "\nreturn { falloff, metrics, reserve, targetScales, layout };")();

let passed = 0;
function test(name, fn) { fn(); passed++; console.log("ok   " + name); }
const sum = (a) => a.reduce((x, y) => x + y, 0);

test("metrics: zoomed icons fill the plate, resting = max/zoom", () => {
    const m = M.metrics(80, 1.5, true);
    assert.strictEqual(m.max <= 80 - m.padTop - m.padBottom, true);
    assert.ok(Math.abs(m.rest * 1.5 - m.max) <= 1);
    assert.strictEqual(M.metrics(80, 1.5, false).rest, 80 - 7 - 8);   // magnification off
});

test("no hover → every scale is 1", () => {
    assert.deepStrictEqual(M.targetScales(5, -1, 0, 50, 1.6, 1.0), [1, 1, 1, 1, 1]);
});

test("hover over icon 2 → it is the biggest, neighbours symmetric", () => {
    const s = M.targetScales(5, 125, 0, 50, 1.6, 1.0);      // centre of icon 2
    assert.ok(Math.abs(s[2] - 1.6) < 1e-9);
    assert.ok(Math.abs(s[1] - s[3]) < 1e-9 && s[1] < s[2] && s[0] < s[1]);
});

test("reserve covers the growth at full zoom", () => {
    const rest = 48, zoom = 1.8, sigma = 1.0, n = 9, step = rest + 6;
    const res = M.reserve(rest, zoom, sigma);
    const container = n * step + 2 * res;
    for (let mouse = res; mouse <= container - res; mouse += 3) {
        const s = M.targetScales(n, mouse, res, step, zoom, sigma);
        const widths = s.map((f) => rest * f + 6);
        assert.ok(sum(widths) <= container + 1e-6, `overflow at mouse ${mouse}`);
    }
});

test("cursor anchoring: the point under the cursor stays put", () => {
    const rest = 44, step = 50, n = 7, res = M.reserve(rest, 1.6, 1.0);
    const container = n * step + 2 * res;
    const mouse = res + step * 3.3;                           // over icon 3
    const s = M.targetScales(n, mouse, res, step, 1.6, 1.0);
    const widths = s.map((f) => rest * f + (step - rest));
    const L = M.layout(widths, container, mouse, res, step);
    const u = (mouse - res) / step, k = Math.floor(u);
    const displayed = L.xs[k] + (u - k) * widths[k];
    assert.ok(Math.abs(displayed - mouse) < 1e-6, `drift ${displayed - mouse}`);
    assert.ok(L.xs[0] >= 0 && L.xs[n - 1] + widths[n - 1] <= container + 1e-6);
});

test("layout without hover is centred and gap-free", () => {
    const L = M.layout([50, 50, 50], 200, -1, 25, 50);
    assert.deepStrictEqual(L.xs, [25, 75, 125]);
});

test("monotonic: icons never overlap during a hover sweep", () => {
    const rest = 40, step = 46, n = 10, res = M.reserve(rest, 2.0, 1.2);
    const container = n * step + 2 * res;
    for (let mouse = 0; mouse < container; mouse += 1) {
        const w = M.targetScales(n, mouse, res, step, 2.0, 1.2).map((f) => rest * f + 6);
        const xs = M.layout(w, container, mouse, res, step).xs;
        for (let i = 1; i < n; i++) assert.ok(xs[i] >= xs[i - 1] + w[i - 1] - 1e-6);
    }
});

test("continuity: sweeping across margins and icons never makes the row jump", () => {
    const rest = 44, step = 50, n = 6, zoom = 1.7, sigma = 1.0;
    const res = M.reserve(rest, zoom, sigma);
    const container = n * step + 2 * res;
    let prev = null;
    for (let mouse = 0; mouse <= container; mouse += 0.5) {
        const w = M.targetScales(n, mouse, res, step, zoom, sigma).map((f) => rest * f + (step - rest));
        const start = M.layout(w, container, mouse, res, step).start;
        if (prev !== null) assert.ok(Math.abs(start - prev) < 3, `jump of ${start - prev}px at ${mouse}`);
        prev = start;
    }
});

test("hovering the left margin keeps the row at its resting start", () => {
    const w = M.targetScales(4, 5, 30, 50, 1.6, 1.0).map((f) => 44 * f + 6);
    assert.ok(Math.abs(M.layout(w, 260, 5, 30, 50).start - 30) < 1e-9);
});

console.log(`\n${passed} dock magnification tests passed`);
