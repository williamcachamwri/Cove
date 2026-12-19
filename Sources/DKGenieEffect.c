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

// Adaptive cosine-curve subdivision matching Dock.app @ 0x100069ce0 verbatim.
// Stores triplets (coord, leftOffset, rightOffset) into samples[].
// Exact constants from __TEXT,__const:
//   minSpan   = 8.0   (0x100069dd8)
//   maxSpan   = 128.0 (0x100069dbc: 0x4060000000000000)
//   tolerance = 0.6   (0x1002581d0)
//   maxCalls  = 64    (0x100069d60: cmp w8, #0x40)
typedef struct {
    float coord;
    float d0;
    float d1;
} DKGenieSample;

enum { DK_GENIE_MAX_SAMPLES = 256 };

typedef struct {
    DKGenieSample samples[DK_GENIE_MAX_SAMPLES];
    int count;
    int callCount;
    double curveOrigin;
    double curveLen;
    double curDx0;
    double curDx1;
} DKGenieSubdivCtx;

static inline double dk_genie_s(double y, double curveOrigin, double curveLen) {
    return 0.5 - 0.5 * cos(M_PI * (y - curveOrigin) / curveLen);
}

static void dk_genie_subdivide(DKGenieSubdivCtx *ctx, double y0, double y1) {
    ctx->callCount += 1;
    if (ctx->callCount > 64 || ctx->count >= DK_GENIE_MAX_SAMPLES - 2) {
        return;
    }

    double span = fabs(y1 - y0);
    if (span < 8.0) {
        return;
    }

    double ym = 0.5 * (y0 + y1);
    double s0 = dk_genie_s(y0, ctx->curveOrigin, ctx->curveLen);
    double s1 = dk_genie_s(y1, ctx->curveOrigin, ctx->curveLen);
    double sm = dk_genie_s(ym, ctx->curveOrigin, ctx->curveLen);

    float l0 = (float)(ctx->curDx0 * s0);
    float r0 = (float)(ctx->curDx1 * s0);
    float l1 = (float)(ctx->curDx0 * s1);
    float r1 = (float)(ctx->curDx1 * s1);
    float lm = (float)(ctx->curDx0 * sm);
    float rm = (float)(ctx->curDx1 * sm);

    if (span < 128.0) {
        double errL = fabs((double)lm - 0.5 * ((double)l0 + (double)l1));
        double errR = fabs((double)rm - 0.5 * ((double)r0 + (double)r1));
        if (errL < 0.6 && errR < 0.6) {
            return;
        }
    }

    dk_genie_subdivide(ctx, y0, ym);
    if (ctx->count < DK_GENIE_MAX_SAMPLES - 2) {
        ctx->samples[ctx->count].coord = (float)ym;
        ctx->samples[ctx->count].d0 = lm;
        ctx->samples[ctx->count].d1 = rm;
        ctx->count += 1;
    }
    dk_genie_subdivide(ctx, ym, y1);
}

