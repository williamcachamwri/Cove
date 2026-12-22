#ifndef DK_ANIMATED_PROPERTY_H
#define DK_ANIMATED_PROPERTY_H

#include "DKTypes.h"
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// Exact 1:1 port of DockFloatAnimatedProperty (0x10004e86c)
// and DockFloatRectAnimatedProperty (0x10004e99c / 0x10004e9fc).
// Easing curve:
//   curve == DKAnimCurveCosine -> t = 0.5 - 0.5 * cos(M_PI * elapsed / duration)
//   curve == DKAnimCurveLinear -> t = elapsed / duration
typedef enum DKAnimCurve {
    DKAnimCurveLinear = 0,
    DKAnimCurveCosine = 1,
} DKAnimCurve;

typedef struct DKFloatAnim {
    float from;
    float now;
    float to;
    double startMs;
    double durationMs;
    DKAnimCurve curve;
    bool active;
} DKFloatAnim;

typedef struct DKFloatRectAnim {
    DKFloatRect from;
    DKFloatRect now;
    DKFloatRect to;
    double startMs;
    double durationMs;
    DKAnimCurve curve;
    bool active;
} DKFloatRectAnim;

void DKFloatAnimInit(DKFloatAnim *anim, float value, DKAnimCurve curve);
void DKFloatAnimSetImmediate(DKFloatAnim *anim, float value);
void DKFloatAnimAnimateTo(DKFloatAnim *anim, float target, double nowMs, double durationMs);
// Updates anim->now at nowMs; returns true when animation finished (elapsed >= duration).
bool DKFloatAnimUpdate(DKFloatAnim *anim, double nowMs);

void DKFloatRectAnimInit(DKFloatRectAnim *anim, DKFloatRect value, DKAnimCurve curve);
void DKFloatRectAnimSetImmediate(DKFloatRectAnim *anim, DKFloatRect value);
void DKFloatRectAnimAnimateTo(DKFloatRectAnim *anim, DKFloatRect target, double nowMs, double durationMs);
// Updates anim->now at nowMs; returns true when animation finished.
bool DKFloatRectAnimUpdate(DKFloatRectAnim *anim, double nowMs);

// Pure easing helper matching 0x10004ea54..0x10004ea7c
double DKEaseProgress(double elapsedMs, double durationMs, DKAnimCurve curve);

// Frame-rate-independent sub-stepped 2nd-order spring integrator (clamped [0.0005, 0.12]s,
// subdivided at >= 120Hz via ceil(dt / (1/120)) with midpoint integration so 60Hz, 120Hz,
// and occasional hitch frames produce identical physical settling trajectories).
typedef struct DKSpringState {
    double pos;
    double vel;
} DKSpringState;

bool DKSpringStepSubstepped(DKSpringState *state,
                            double target,
                            double stiffness,
                            double damping,
                            double rawDt,
                            bool clampUnitRange);

#ifdef __cplusplus
}
#endif

#endif // DK_ANIMATED_PROPERTY_H
