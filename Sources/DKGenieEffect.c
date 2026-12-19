#include "DKGenieEffect.h"
#include <math.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

static inline double dk_clamp_d(double v, double lo, double hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

// Exact Dock.app 0x10026603c + 0x100090504..0x100090570:
//   Base durations: Genie=500ms, Scale=200ms, Suck=400ms
//   Shift held (and NOT Command and NOT Option) => duration *= 10.0
//   Control held => duration *= 2.0
double DKResolveMinimizeDurationForEffectMs(DKMinimizeEffect effect,
                                            bool shiftHeld,
                                            bool controlHeld,
                                            bool optionHeld,
                                            bool commandHeld) {
    double dur = DK_MINIMIZE_EFFECT_DURATION_MS;
    if (effect == DKMinimizeEffectScale) {
        dur = DK_SCALE_EFFECT_DURATION_MS;
    } else if (effect == DKMinimizeEffectSuck) {
        dur = DK_SUCK_EFFECT_DURATION_MS;
    }
    if (shiftHeld && !commandHeld && !optionHeld) {
        dur *= DK_GENIE_SHIFT_SLOWMO_FACTOR;
    }
    if (controlHeld) {
        dur *= DK_GENIE_CTRL_SLOWMO_FACTOR;
    }
    return dur;
}

double DKResolveMinimizeDurationMs(bool shiftHeld, bool controlHeld, bool optionHeld, bool commandHeld) {
    return DKResolveMinimizeDurationForEffectMs(DKMinimizeEffectGenie, shiftHeld, controlHeld, optionHeld, commandHeld);
}

// Exact Dock.app 0x100091f98..0x100091ff0:
//   Bottom dock: if src.y <= dst.y => Bottom (2), else Top (1)
//   Left dock:   Left (4)
//   Right dock:  Right (3)
DKMinimizeDirection DKMinimizeDirectionForDockOrientation(DKOrientation orientation,
                                                          CGRect srcRectQuartz,
                                                          CGRect dstRectQuartz) {
    if (orientation == DKOrientationLeft) {
        return DKMinimizeDirectionLeft;
    }
    if (orientation == DKOrientationRight) {
        return DKMinimizeDirectionRight;
    }
    return (srcRectQuartz.origin.y <= dstRectQuartz.origin.y)
        ? DKMinimizeDirectionBottom
        : DKMinimizeDirectionTop;
}

