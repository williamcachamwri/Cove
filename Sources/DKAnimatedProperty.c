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
