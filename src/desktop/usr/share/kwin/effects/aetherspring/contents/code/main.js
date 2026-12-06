/*
    AetherSpring — spring-style window open/close for KWin (Plasma 6).
    Based on KWin's built-in Scale effect (GPL-2.0-or-later, Vlad Zahorodnii).

    Physics note: KWin's scripted-effect API only accepts QEasingCurve presets,
    so a true mass-spring integrator isn't possible from JavaScript. OutBack is
    the closest preset: it overshoots once (~10% of the animated *delta*) and
    settles, which is what an underdamped spring with damping ratio ~0.7 does.
    With InScale 0.92 that is <1% visible overshoot — a "settle", not a bounce.
    Opacity uses its own, shorter, non-overshooting curve so the window is
    fully opaque before the scale finishes (avoids a "ghosty" landing).

    SPDX-License-Identifier: GPL-2.0-or-later
*/
"use strict";

class AetherSpringEffect {
    constructor() {
        effect.configChanged.connect(this.loadConfig.bind(this));
        effect.animationEnded.connect(this.cleanupForcedRoles.bind(this));
        effects.windowAdded.connect(this.slotWindowAdded.bind(this));
        effects.windowClosed.connect(this.slotWindowClosed.bind(this));
        effects.windowDataChanged.connect(this.slotWindowDataChanged.bind(this));
        this.loadConfig();
    }

    loadConfig() {
        // animationTime() applies the global "animation speed" slider, so the
        // battery tiers (which lower AnimationDurationFactor) speed these up too.
        this.openDuration = animationTime(effect.readConfig("OpenDuration", 300));
        this.fadeDuration = animationTime(effect.readConfig("FadeDuration", 160));
        this.closeDuration = animationTime(effect.readConfig("CloseDuration", 170));
        this.inScale = effect.readConfig("InScale", 0.92);
        this.outScale = effect.readConfig("OutScale", 0.95);
    }

    setupForcedRoles(window) {
        // Keep blur/glass behind the window while it animates (KWin skips it otherwise).
        window.setData(Effect.WindowForceBlurRole, true);
    }

    cleanupForcedRoles(window) {
        window.setData(Effect.WindowForceBlurRole, null);
    }

    slotWindowAdded(window) {
        if (effects.hasActiveFullScreenEffect) {
            return;
        }
        if (effect.isGrabbed(window, Effect.WindowAddedGrabRole)) {
            return;
        }
        if (!window.canBeAnimatedByToplevelOpenCloseEffect || !window.visible) {
            return;
        }
        this.setupForcedRoles(window);
        window.springInAnimation = animate({
            window: window,
            duration: this.openDuration,
            animations: [
                { type: Effect.Scale, from: this.inScale, curve: QEasingCurve.OutBack },
                { type: Effect.Opacity, from: 0, curve: QEasingCurve.OutCubic, duration: this.fadeDuration }
            ]
        });
    }

    slotWindowClosed(window) {
        if (effects.hasActiveFullScreenEffect) {
            return;
        }
        if (effect.isGrabbed(window, Effect.WindowClosedGrabRole)) {
            return;
        }
        if (!window.canBeAnimatedByToplevelOpenCloseEffect || !window.visible || window.skipsCloseAnimation) {
            return;
        }
        if (window.springInAnimation) {
            cancel(window.springInAnimation);
            delete window.springInAnimation;
        }
        this.setupForcedRoles(window);
        window.springOutAnimation = animate({
            window: window,
            duration: this.closeDuration,
            curve: QEasingCurve.InCubic,
            animations: [
                { type: Effect.Scale, to: this.outScale },
                { type: Effect.Opacity, to: 0 }
            ]
        });
    }

    slotWindowDataChanged(window, role) {
        if (role == Effect.WindowAddedGrabRole) {
            if (window.springInAnimation && effect.isGrabbed(window, role)) {
                cancel(window.springInAnimation);
                delete window.springInAnimation;
                this.cleanupForcedRoles(window);
            }
        } else if (role == Effect.WindowClosedGrabRole) {
            if (window.springOutAnimation && effect.isGrabbed(window, role)) {
                cancel(window.springOutAnimation);
                delete window.springOutAnimation;
                this.cleanupForcedRoles(window);
            }
        }
    }
}

new AetherSpringEffect();
