#include "DKAnimatedProperty.h"
#include <math.h>

double DKEaseProgress(double elapsedMs, double durationMs, DKAnimCurve curve) {
    if (durationMs <= 0.0) {
        return 1.0;
    }
    double clamped = elapsedMs;
    if (clamped < 0.0) {
        clamped = 0.0;
    } else if (clamped > durationMs) {
        clamped = durationMs;
    }
    if (curve == DKAnimCurveCosine) {
        // Exact formula from -[DockFloatRectAnimatedProperty updateNowWithoutDurationCheckForCurrentTime:] @ 0x10004ea54
        return 0.5 - 0.5 * cos(M_PI * clamped / durationMs);
    }
    return clamped / durationMs;
}

void DKFloatAnimInit(DKFloatAnim *anim, float value, DKAnimCurve curve) {
    anim->from = value;
    anim->now = value;
    anim->to = value;
    anim->startMs = 0.0;
    anim->durationMs = 0.0;
    anim->curve = curve;
    anim->active = false;
}

void DKFloatAnimSetImmediate(DKFloatAnim *anim, float value) {
    anim->from = value;
    anim->now = value;
    anim->to = value;
    anim->durationMs = 0.0;
    anim->active = false;
}

void DKFloatAnimAnimateTo(DKFloatAnim *anim, float target, double nowMs, double durationMs) {
    if (durationMs <= 0.0 || fabsf(target - anim->now) < 1e-5f) {
        DKFloatAnimSetImmediate(anim, target);
        return;
    }
    anim->from = anim->now;
    anim->to = target;
    anim->startMs = nowMs;
    anim->durationMs = durationMs;
    anim->active = true;
}

bool DKFloatAnimUpdate(DKFloatAnim *anim, double nowMs) {
    if (!anim->active) {
        return true;
    }
    if (anim->durationMs <= 0.0) {
        anim->now = anim->to;
        anim->active = false;
        return true;
    }
    double elapsed = nowMs - anim->startMs;
    if (elapsed < 0.0) {
        elapsed = 0.0;
    }
    bool done = (elapsed >= anim->durationMs);
    if (done) {
        elapsed = anim->durationMs;
    }
    double t = DKEaseProgress(elapsed, anim->durationMs, anim->curve);
    // Exact fmadd from -[DockFloatAnimatedProperty interpolate:] @ 0x10004e86c
    anim->now = (float)((double)anim->from + (double)(anim->to - anim->from) * t);
    if (done) {
        anim->now = anim->to;
        anim->active = false;
    }
    return done;
}

void DKFloatRectAnimInit(DKFloatRectAnim *anim, DKFloatRect value, DKAnimCurve curve) {
    anim->from = value;
    anim->now = value;
    anim->to = value;
    anim->startMs = 0.0;
    anim->durationMs = 0.0;
    anim->curve = curve;
    anim->active = false;
}

void DKFloatRectAnimSetImmediate(DKFloatRectAnim *anim, DKFloatRect value) {
    anim->from = value;
    anim->now = value;
    anim->to = value;
    anim->durationMs = 0.0;
    anim->active = false;
}

void DKFloatRectAnimAnimateTo(DKFloatRectAnim *anim, DKFloatRect target, double nowMs, double durationMs) {
    if (durationMs <= 0.0) {
        DKFloatRectAnimSetImmediate(anim, target);
        return;
    }
    anim->from = anim->now;
    anim->to = target;
    anim->startMs = nowMs;
    anim->durationMs = durationMs;
    anim->active = true;
}

bool DKFloatRectAnimUpdate(DKFloatRectAnim *anim, double nowMs) {
    if (!anim->active) {
        return true;
    }
    if (anim->durationMs <= 0.0) {
        anim->now = anim->to;
        anim->active = false;
        return true;
    }
    double elapsed = nowMs - anim->startMs;
    if (elapsed < 0.0) {
        elapsed = 0.0;
    }
    bool done = (elapsed >= anim->durationMs);
    if (done) {
        elapsed = anim->durationMs;
    }
    float t = (float)DKEaseProgress(elapsed, anim->durationMs, anim->curve);
    // Exact 4-lane linear blend from -[DockFloatRectAnimatedProperty interpolate:] @ 0x10004e99c
    anim->now.x0 = anim->from.x0 + (anim->to.x0 - anim->from.x0) * t;
    anim->now.y0 = anim->from.y0 + (anim->to.y0 - anim->from.y0) * t;
    anim->now.x1 = anim->from.x1 + (anim->to.x1 - anim->from.x1) * t;
    anim->now.y1 = anim->from.y1 + (anim->to.y1 - anim->from.y1) * t;
    if (done) {
        anim->now = anim->to;
        anim->active = false;
    }
    return done;
}
