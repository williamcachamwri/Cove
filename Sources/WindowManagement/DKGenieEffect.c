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

bool DKComputeGenieMesh(CGRect srcRectQuartz,
                        CGRect dstRectQuartz,
                        DKMinimizeDirection direction,
                        float progress,
                        DKWarpMesh *outMesh) {
    if (!outMesh) return false;
    memset(outMesh, 0, sizeof(*outMesh));

    double srcX = srcRectQuartz.origin.x;
    double srcY = srcRectQuartz.origin.y;
    double srcW = srcRectQuartz.size.width;
    double srcH = srcRectQuartz.size.height;

    double dstX = dstRectQuartz.origin.x;
    double dstY = dstRectQuartz.origin.y;
    double dstW = dstRectQuartz.size.width;
    double dstH = dstRectQuartz.size.height;

    if (srcW < 1.0 || srcH < 1.0 || dstW < 1.0 || dstH < 1.0) {
        return false;
    }

    double t = dk_clamp_d((double)progress, 0.0, 1.0);

    // 1. Directional geometry decomposition (0x100069408..0x100069588)
    double dx0 = 0.0;       // d17: leading-side lateral offset
    double dx1 = 0.0;       // d18: trailing-side lateral offset
    double overlap = 0.0;   // d19: overlap correction if window already crosses dock edge
    double totalSpan = 0.0; // d11: signed longitudinal travel span
    double startEdge = 0.0; // d20: starting coordinate of the far edge
    double winSize = 0.0;   // d15: signed window span along motion axis
    double destEdge = 0.0;  // d12: near dock tile boundary
    double destFar = 0.0;   // d16: far dock tile boundary

    switch (direction) {
        case DKMinimizeDirectionBottom: {
            destFar = dstY + dstH;
            double srcBottom = srcY + srcH;
            dx0 = dstX - srcX;
            dx1 = (dstX + dstW) - (srcX + srcW);
            double diff = dstY - srcBottom;
            overlap = (diff > 0.0) ? 0.0 : diff;
            totalSpan = (overlap < 0.0) ? srcH : (dstY - srcY);
            destEdge = dstY;
            startEdge = srcY;
            winSize = srcH;
            break;
        }
        case DKMinimizeDirectionTop: {
            winSize = -srcH;
            destEdge = dstY + dstH;
            startEdge = srcY + srcH;
            dx0 = dstX - srcX;
            dx1 = (dstX + dstW) - (srcX + srcW);
            double diff = destEdge - srcY;
            overlap = (diff < 0.0) ? 0.0 : diff;
            totalSpan = (overlap > 0.0) ? winSize : (destEdge - startEdge);
            destFar = dstY;
            break;
        }
        case DKMinimizeDirectionRight: {
            destFar = dstX + dstW;
            double srcRight = srcX + srcW;
            dx0 = dstY - srcY;
            dx1 = (dstY + dstH) - (srcY + srcH);
            double diff = dstX - srcRight;
            overlap = (diff > 0.0) ? 0.0 : diff;
            totalSpan = (overlap < 0.0) ? srcW : (dstX - srcX);
            destEdge = dstX;
            startEdge = srcX;
            winSize = srcW;
            break;
        }
        case DKMinimizeDirectionLeft: {
            winSize = -srcW;
            destEdge = dstX + dstW;
            startEdge = srcX + srcW;
            dx0 = dstY - srcY;
            dx1 = (dstY + dstH) - (srcY + srcH);
            double diff = destEdge - srcX;
            overlap = (diff < 0.0) ? 0.0 : diff;
            totalSpan = (overlap > 0.0) ? winSize : (destEdge - startEdge);
            destFar = dstX;
            break;
        }
    }

    // 2. Exact two-phase logarithmic schedule & acos phase overlap (0x1000695a0..0x1000696a8)
    double lateralMag = fmax(fabs(2.0 * overlap), (fabs(dx0) + fabs(dx1)) * 0.125);
    double pinchDur = (double)(int32_t)log(lateralMag * 0.5 + 1.0) * 50.0;

    double travelMag = fabs(totalSpan);
    if (travelMag < 1.0) travelMag = 1.0;
    double slideDur = (double)(int32_t)log(travelMag * 0.5 + 1.0) * 50.0;
    if (slideDur < 1.0) slideDur = 50.0;

    double deltaLen = fabs(totalSpan - winSize);
    double acosArg = dk_clamp_d(1.0 - 2.0 * (deltaLen / travelMag), -1.0, 1.0);
    double leadTime = slideDur * (acos(acosArg) / M_PI);

    double slideDelay = (pinchDur > leadTime) ? (pinchDur - leadTime) : 0.0;
    double pinchSpan = (pinchDur > leadTime) ? pinchDur : leadTime;
    if (pinchSpan < 1e-6) pinchSpan = 1.0;
    double totalDur = slideDur + slideDelay;

    double tau = totalDur * t;
    double uPinch = dk_clamp_d(tau, 0.0, pinchSpan) / pinchSpan;
    double uSlide = dk_clamp_d(tau - slideDelay, 0.0, slideDur) / slideDur;

    double pinchEase = 0.5 - 0.5 * cos(M_PI * uPinch);
    double slideEase = 0.5 - 0.5 * cos(M_PI * uSlide);

    double curDx0 = dx0 * pinchEase;
    double curDx1 = dx1 * pinchEase;
    double curOverlap = overlap * pinchEase;
    double slideDist = totalSpan * slideEase;

    int32_t curveLenI = (int32_t)(totalSpan + 0.5);
    if (curveLenI == 0) curveLenI = (totalSpan >= 0.0) ? 1 : -1;
    double curveLen = (double)curveLenI;

    double curveOrigin = startEdge + curOverlap;
    double sliceStart = curveOrigin + slideDist;
    double sliceEndRaw = sliceStart + winSize;

    bool positiveDir = (direction == DKMinimizeDirectionBottom || direction == DKMinimizeDirectionRight);
    double sliceEnd;
    if (slideEase <= 0.0) {
        sliceEnd = sliceEndRaw;
    } else {
        sliceEnd = positiveDir ? fmin(sliceEndRaw, destEdge) : fmax(sliceEndRaw, destEdge);
    }

    // 3. Adaptive S-curve sampling (0x100069704..0x100069828)
    DKGenieSubdivCtx ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.curveOrigin = curveOrigin;
    ctx.curveLen = curveLen;
    ctx.curDx0 = curDx0;
    ctx.curDx1 = curDx1;

    double sStart = dk_genie_s(sliceStart, curveOrigin, curveLen);
    ctx.samples[0].coord = (float)sliceStart;
    ctx.samples[0].d0 = (float)(curDx0 * sStart);
    ctx.samples[0].d1 = (float)(curDx1 * sStart);
    ctx.count = 1;

    dk_genie_subdivide(&ctx, sliceStart, sliceEnd);

    double sEnd = dk_genie_s(sliceEnd, curveOrigin, curveLen);
    ctx.samples[ctx.count].coord = (float)sliceEnd;
    ctx.samples[ctx.count].d0 = (float)(curDx0 * sEnd);
    ctx.samples[ctx.count].d1 = (float)(curDx1 * sEnd);
    ctx.count += 1;

    // Straight-sided tail entering the Dock tile once the leading edge crosses destEdge
    if (fabs(slideDist) > deltaLen && ctx.count < DK_GENIE_MAX_SAMPLES) {
        double tailCoord = positiveDir ? fmin(sliceEndRaw, destFar) : fmax(sliceEndRaw, destFar);
        ctx.samples[ctx.count].coord = (float)tailCoord;
        ctx.samples[ctx.count].d0 = (float)curDx0;
        ctx.samples[ctx.count].d1 = (float)curDx1;
        ctx.count += 1;
    }

    int n = ctx.count;
    if (n < 2 || n * 2 > DK_WARP_MAX_VERTICES) {
        return false;
    }

    // 4. Emit CGPointWarp vertex grid (0x10006986c..0x100069c70)
    if (direction == DKMinimizeDirectionBottom || direction == DKMinimizeDirectionTop) {
        bool rev = (direction == DKMinimizeDirectionTop);
        double yFirst = (double)ctx.samples[rev ? (n - 1) : 0].coord;
        double yLast  = (double)ctx.samples[rev ? 0 : (n - 1)].coord;
        double denom  = yLast - yFirst;
        double scaleY = (fabs(denom) > 1e-6) ? (srcH / denom) : 0.0;

        outMesh->meshWidth = 2;
        outMesh->meshHeight = (uint32_t)n;
        for (int i = 0; i < n; ++i) {
            const DKGenieSample *sp = &ctx.samples[rev ? (n - 1 - i) : i];
            float ly = (float)(((double)sp->coord - yFirst) * scaleY);

            DKWarpVertex *vL = &outMesh->vertices[i * 2 + 0];
            vL->localX = 0.0f;
            vL->localY = ly;
            vL->globalX = (float)(srcX + (double)sp->d0);
            vL->globalY = sp->coord;

            DKWarpVertex *vR = &outMesh->vertices[i * 2 + 1];
            vR->localX = (float)srcW;
            vR->localY = ly;
            vR->globalX = (float)(srcX + srcW + (double)sp->d1);
            vR->globalY = sp->coord;
        }
    } else {
        bool rev = (direction == DKMinimizeDirectionLeft);
        double xFirst = (double)ctx.samples[rev ? (n - 1) : 0].coord;
        double xLast  = (double)ctx.samples[rev ? 0 : (n - 1)].coord;
        double denom  = xLast - xFirst;
        double scaleX = (fabs(denom) > 1e-6) ? (srcW / denom) : 0.0;

        outMesh->meshWidth = (uint32_t)n;
        outMesh->meshHeight = 2;
        for (int i = 0; i < n; ++i) {
            const DKGenieSample *sp = &ctx.samples[rev ? (n - 1 - i) : i];
            float lx = (float)(((double)sp->coord - xFirst) * scaleX);

            // Top row (row 0)
            DKWarpVertex *vT = &outMesh->vertices[i];
            vT->localX = lx;
            vT->localY = 0.0f;
            vT->globalX = sp->coord;
            vT->globalY = (float)(srcY + (double)sp->d0);

            // Bottom row (row 1)
            DKWarpVertex *vB = &outMesh->vertices[n + i];
            vB->localX = lx;
            vB->localY = (float)srcH;
            vB->globalX = sp->coord;
            vB->globalY = (float)(srcY + srcH + (double)sp->d1);
        }
    }

    return true;
}

// Exact Dock.app Scale effect (0x100036b40): 2x2 cosine-eased linear interpolation
bool DKComputeScaleMesh(CGRect srcRectQuartz,
                        CGRect dstRectQuartz,
                        float progress,
                        DKWarpMesh *outMesh) {
    if (!outMesh) return false;
    memset(outMesh, 0, sizeof(*outMesh));

    if (srcRectQuartz.size.width < 1.0 || srcRectQuartz.size.height < 1.0) {
        return false;
    }

    double t = dk_clamp_d((double)progress, 0.0, 1.0);
    double u = 0.5 - 0.5 * cos(M_PI * t);

    float x0 = (float)(srcRectQuartz.origin.x + (dstRectQuartz.origin.x - srcRectQuartz.origin.x) * u);
    float y0 = (float)(srcRectQuartz.origin.y + (dstRectQuartz.origin.y - srcRectQuartz.origin.y) * u);
    float x1 = (float)((srcRectQuartz.origin.x + srcRectQuartz.size.width) +
                       ((dstRectQuartz.origin.x + dstRectQuartz.size.width) -
                        (srcRectQuartz.origin.x + srcRectQuartz.size.width)) * u);
    float y1 = (float)((srcRectQuartz.origin.y + srcRectQuartz.size.height) +
                       ((dstRectQuartz.origin.y + dstRectQuartz.size.height) -
                        (srcRectQuartz.origin.y + srcRectQuartz.size.height)) * u);

    float w = (float)srcRectQuartz.size.width;
    float h = (float)srcRectQuartz.size.height;

    outMesh->meshWidth = 2;
    outMesh->meshHeight = 2;
    outMesh->vertices[0] = (DKWarpVertex){ 0.0f, 0.0f, x0, y0 };
    outMesh->vertices[1] = (DKWarpVertex){ w,    0.0f, x1, y0 };
    outMesh->vertices[2] = (DKWarpVertex){ 0.0f, h,    x0, y1 };
    outMesh->vertices[3] = (DKWarpVertex){ w,    h,    x1, y1 };
    return true;
}

// Exact Dock.app WASuckAnimation (0x100036c28..0x100036ecc):
// 70.0px cell size (0x1002581c8), clamped to [1..19] cells => [2..20] vertices per axis
bool DKComputeSuckMesh(CGRect srcRectQuartz,
                       CGRect dstRectQuartz,
                       float progress,
                       DKWarpMesh *outMesh) {
    if (!outMesh) return false;
    memset(outMesh, 0, sizeof(*outMesh));

    double sx = srcRectQuartz.origin.x;
    double sy = srcRectQuartz.origin.y;
    double sw = srcRectQuartz.size.width;
    double sh = srcRectQuartz.size.height;
    if (sw < 1.0 || sh < 1.0) return false;

    double t = dk_clamp_d((double)progress, 0.0, 1.0);
    float ease = (float)(0.5 - 0.5 * cos(M_PI * t));

    int cellsX = (int)(sw / 70.0);
    if (cellsX < 1) cellsX = 1;
    if (cellsX > 19) cellsX = 19;

    int cellsY = (int)(sh / 70.0);
    if (cellsY < 1) cellsY = 1;
    if (cellsY > 19) cellsY = 19;

    float dX0 = (float)dstRectQuartz.origin.x;
    float dY0 = (float)dstRectQuartz.origin.y;
    float dX1 = (float)(dstRectQuartz.origin.x + dstRectQuartz.size.width);
    float dY1 = (float)(dstRectQuartz.origin.y + dstRectQuartz.size.height);

    float sX0 = (float)sx;
    float sY0 = (float)sy;
    float sX1 = (float)(sx + sw);
    float sY1 = (float)(sy + sh);

    // Exact max corner displacement (0x100036d50..0x100036da4)
    float dxL = dX0 - sX0;
    float dxR = dX1 - sX1;
    float dyT = dY0 - sY0;
    float dyB = dY1 - sY1;
    float maxDist = 0.0f;
    float c0 = sqrtf(dxL * dxL + dyT * dyT); if (c0 > maxDist) maxDist = c0;
    float c1 = sqrtf(dxR * dxR + dyT * dyT); if (c1 > maxDist) maxDist = c1;
    float c2 = sqrtf(dxL * dxL + dyB * dyB); if (c2 > maxDist) maxDist = c2;
    float c3 = sqrtf(dxR * dxR + dyB * dyB); if (c3 > maxDist) maxDist = c3;
    float travel = maxDist * ease;

    uint32_t mw = (uint32_t)(cellsX + 1);
    uint32_t mh = (uint32_t)(cellsY + 1);
    if (mw * mh > DK_WARP_MAX_VERTICES) return false;

    outMesh->meshWidth = mw;
    outMesh->meshHeight = mh;

    uint32_t idx = 0;
    for (int row = 0; row <= cellsY; ++row) {
        double fy = (double)row / (double)cellsY;
        float gy0 = (float)(sy + sh * fy);
        float dy = (dY0 + (dY1 - dY0) * (float)fy) - gy0;
        float ly = gy0 - sY0;

        for (int col = 0; col <= cellsX; ++col) {
            double fx = (double)col / (double)cellsX;
            float gx0 = (float)(sx + sw * fx);
            float dx = (dX0 + (dX1 - dX0) * (float)fx) - gx0;
            float lx = gx0 - sX0;

            float d2 = dx * dx + dy * dy;
            float gx = gx0;
            float gy = gy0;
            if (d2 > 0.0f) {
                float dist = sqrtf(d2);
                float rem = dist - travel;
                if (rem < 0.0f) rem = 0.0f;
                if (rem > maxDist) rem = maxDist;
                float frac = (dist - rem) / dist;
                gx = gx0 + dx * frac;
                gy = gy0 + dy * frac;
            }

            outMesh->vertices[idx++] = (DKWarpVertex){ lx, ly, gx, gy };
        }
    }
    return true;
}

bool DKMinimizeStageScreenIntersectsScope(CGRect screenQuartz,
                                          CGRect excludedRect,
                                          CGRect targetRect) {
    if (CGRectIsNull(screenQuartz) || CGRectIsEmpty(screenQuartz)) {
        return false;
    }
    bool hasExcluded = (!CGRectIsNull(excludedRect) && !CGRectIsEmpty(excludedRect));
    bool hasTarget = (!CGRectIsNull(targetRect) && !CGRectIsEmpty(targetRect));
    if (!hasExcluded && !hasTarget) {
        return true;
    }
    CGRect scope = CGRectNull;
    if (hasExcluded && hasTarget) {
        scope = CGRectUnion(excludedRect, targetRect);
    } else if (hasExcluded) {
        scope = excludedRect;
    } else {
        scope = targetRect;
    }
    CGRect inter = CGRectIntersection(screenQuartz, scope);
    return (!CGRectIsNull(inter) && !CGRectIsEmpty(inter));
}
