#version 330 core
// SPDX-License-Identifier: GPL-3.0-or-later
//
// AetherOS — reference model of the Liquid Glass composite pass.
//
// NOT loaded at runtime: KWin runs the pinned kwin-effects-glass shaders
// (src/shaders/glass.glsl, snells-glass.glsl, rim.glsl upstream). This file is a
// compact, commented version of the same optics so the approach can be reviewed,
// tuned in a shader playground, and checked by tests/lint.sh (glslangValidator).
//
// Pipeline position (per damaged glass region, per frame):
//   1. backdrop copy  → 2. dual-Kawase blur (down/up-sample)  → 3. THIS PASS  → 4. window content on top
// In the "frost" tier step 1+2 are replaced by a cached, pre-blurred wallpaper.

uniform sampler2D uBackdrop;   // blurred copy of what is behind the surface, plus a margin
uniform vec4  uBackdropRect;   // where the surface sits inside uBackdrop: xy = offset, zw = size (UV units)
uniform vec2  uSize;           // surface size in px
uniform float uRadius;         // corner radius in px                       (DockCornerRadius, …)
uniform float uBevel;          // width of the refracting edge band in px   (RefractionEdgeSize × 10)
uniform float uIor;            // index of refraction, 1 = flat, ~1.4 glass (1 + RefractionStrength / 20)
uniform float uMagnitude;      // displacement in px at the steepest slope  (RefractionOffsetStrength)
uniform float uDispersion;     // 0..1 red/blue split along the bend        (RefractionRGBFringing / 20)
uniform vec2  uLightDir;       // unit 2D direction towards the light, e.g. normalize(vec2(-1, 1))
uniform float uRimWidth;       // px
uniform float uSpecular;       // rim highlight strength                    (RimSpecularScale / 10)
uniform float uSaturation;     // vibrancy, 1 = unchanged                   (Saturation)
uniform vec4  uTint;           // rgb tint, a = mix amount                  (TintColor)
uniform float uNoise;          // dither amplitude to hide 8-bit banding    (NoiseStrength)

in vec2 vUv;                   // 0..1 across the surface
out vec4 fragColor;

// Signed distance from p (relative to the centre) to a rounded rectangle; < 0 inside.
float sdRoundRect(vec2 p, vec2 halfSize, float r) {
    vec2 q = abs(p) - (halfSize - vec2(r));
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float shapeDist(vec2 p) {
    return sdRoundRect(p, 0.5 * uSize, uRadius);
}

vec3 vibrancy(vec3 c, float s) {
    float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
    return mix(vec3(luma), c, s);
}

float hash(vec2 p) {
    return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void main() {
    vec2 p = (vUv - 0.5) * uSize;                 // px, origin at the centre
    float d = shapeDist(p);
    float coverage = clamp(0.5 - d, 0.0, 1.0);    // ~1 px anti-aliased silhouette
    if (coverage <= 0.0) {
        discard;
    }

    // --- lens profile: flat top, curving down across the bevel band -------------
    float t = clamp(-d / max(uBevel, 1.0), 0.0, 1.0);   // 0 at the rim … 1 where the top is flat
    float slope = 1.0 - t;                               // linear bevel: steepest at the rim, 0 on the flat top

    // --- surface normal from the SDF gradient (central differences) --------------
    const float e = 0.75;
    vec2 grad = vec2(shapeDist(p + vec2(e, 0.0)) - shapeDist(p - vec2(e, 0.0)),
                     shapeDist(p + vec2(0.0, e)) - shapeDist(p - vec2(0.0, e)));
    vec2 outward = length(grad) > 1e-4 ? normalize(grad) : vec2(0.0);
    vec3 n = normalize(vec3(outward * slope, 1.0));     // +z faces the viewer

    // --- Snell's law: the view ray (0,0,-1) bends as it enters the glass ----------
    vec3 bent = refract(vec3(0.0, 0.0, -1.0), n, 1.0 / uIor);
    vec2 shiftPx = bent.xy * uMagnitude * 8.0;          // in-plane part of the bent ray → px
    vec2 base = uBackdropRect.xy + vUv * uBackdropRect.zw;   // margin lets edges pull in outside pixels
    vec2 toUv = uBackdropRect.zw / uSize;

    // --- dispersion: shorter wavelengths bend more ------------------------------
    float k = 0.3 * clamp(uDispersion, 0.0, 1.0);
    vec3 col;
    col.r = texture(uBackdrop, clamp(base + shiftPx * (1.0 - k) * toUv, 0.0, 1.0)).r;
    col.g = texture(uBackdrop, clamp(base + shiftPx * toUv, 0.0, 1.0)).g;
    col.b = texture(uBackdrop, clamp(base + shiftPx * (1.0 + k) * toUv, 0.0, 1.0)).b;

    // --- material: vibrancy + tint ----------------------------------------------
    col = vibrancy(col, uSaturation);
    col = mix(col, uTint.rgb, uTint.a);

    // --- lighting: specular rim where the edge faces the light, Fresnel on slopes --
    float rim = 1.0 - smoothstep(0.0, max(uRimWidth, 1.0), -d);
    float facing = max(dot(outward, uLightDir), 0.0);
    float specular = uSpecular * rim * pow(facing, 6.0);
    float fresnel = pow(1.0 - n.z, 3.0) * 0.6;
    col += vec3(specular + fresnel);

    // --- dither, premultiplied output -------------------------------------------
    col += (hash(gl_FragCoord.xy) - 0.5) * (uNoise / 255.0);
    fragColor = vec4(clamp(col, 0.0, 1.0) * coverage, coverage);
}
