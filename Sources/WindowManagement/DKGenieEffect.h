#ifndef DK_GENIE_EFFECT_H
#define DK_GENIE_EFFECT_H

#include <CoreGraphics/CoreGraphics.h>
#include <stdbool.h>
#include <stdint.h>
#include "DKTypes.h"

#ifdef __cplusplus
extern "C" {
#endif

// Exact direction enum from Dock.app -[DockBar _handleMinimizeWindow:animate:duration:] (0x100091f98)
// and WAGenieAnimation::perform (0x100069408..0x100069588):
//   1 = Top (minimize upward, -Y in Quartz Y-down coords)
//   2 = Bottom (minimize downward, +Y in Quartz Y-down coords)
//   3 = Right (minimize rightward, +X)
//   4 = Left (minimize leftward, -X)
typedef enum : int32_t {
    DKMinimizeDirectionTop    = 1,
    DKMinimizeDirectionBottom = 2,
    DKMinimizeDirectionRight  = 3,
    DKMinimizeDirectionLeft   = 4,
} DKMinimizeDirection;

// Exact 16-byte CGPointWarp layout submitted to _SLSTransactionSetWindowWarp / _CGSSetWindowWarp
// (0x1000698c8..0x100069c80)
typedef struct {
    float localX;   // Window-local source X in [0, srcRect.size.width]
    float localY;   // Window-local source Y in [0, srcRect.size.height]
    float globalX;  // Screen global X (Quartz top-left Y-down coordinates)
    float globalY;  // Screen global Y (Quartz top-left Y-down coordinates)
} DKWarpVertex;

// Max vertices: WAGenieAnimation produces at most 2 * 67 = 134 vertices;
// WASuckAnimation produces at most 20 * 20 = 400 vertices.
#define DK_WARP_MAX_VERTICES 512

typedef struct {
    uint32_t meshWidth;   // Number of columns (2 for Bottom/Top Genie; N for Left/Right Genie; <=20 for Suck)
    uint32_t meshHeight;  // Number of rows (N for Bottom/Top Genie; 2 for Left/Right Genie; <=20 for Suck)
    DKWarpVertex vertices[DK_WARP_MAX_VERTICES];
} DKWarpMesh;

// Exact Dock.app per-effect duration table @ 0x10026603c (Genie=500ms, Scale=200ms, Suck=400ms)
#define DK_MINIMIZE_EFFECT_DURATION_MS 500.0
#define DK_SCALE_EFFECT_DURATION_MS    200.0
#define DK_SUCK_EFFECT_DURATION_MS     400.0
#define DK_GENIE_SHIFT_SLOWMO_FACTOR   10.0
#define DK_GENIE_CTRL_SLOWMO_FACTOR    2.0

// Exact Dock.app handleDockEventMinimizeWindow:context: (0x100090504..0x100090570)
// Computes animation duration in milliseconds respecting Shift (10x) & Control (2x) modifiers.
double DKResolveMinimizeDurationMs(bool shiftHeld, bool controlHeld, bool optionHeld, bool commandHeld);
double DKResolveMinimizeDurationForEffectMs(DKMinimizeEffect effect,
                                            bool shiftHeld,
                                            bool controlHeld,
                                            bool optionHeld,
                                            bool commandHeld);

// Exact Dock.app _handleMinimizeWindow:animate:duration: (0x100091f98..0x100091ff0)
DKMinimizeDirection DKMinimizeDirectionForDockOrientation(DKOrientation orientation,
                                                          CGRect srcRectQuartz,
                                                          CGRect dstRectQuartz);

// Bit-for-bit port of Dock.app WAGenieAnimation::perform (0x10006933c) +
// adaptive cosine-curve subdivider (0x100069ce0).
// Coordinates are Quartz top-left Y-down global screen points.
// progress: 0.0 = original full window, 1.0 = fully minimized inside dstRect.
// Returns true if outMesh contains a valid mesh (meshWidth >= 2 && meshHeight >= 2).
bool DKComputeGenieMesh(CGRect srcRectQuartz,
                        CGRect dstRectQuartz,
                        DKMinimizeDirection direction,
                        float progress,
                        DKWarpMesh *outMesh);

// Bit-for-bit port of Dock.app Scale effect (0x100036b40, 2x2 cosine-eased linear quad).
bool DKComputeScaleMesh(CGRect srcRectQuartz,
                        CGRect dstRectQuartz,
                        float progress,
                        DKWarpMesh *outMesh);

// Bit-for-bit port of Dock.app WASuckAnimation (0x100036c28, 70px grid <= 20x20 radial pull).
bool DKComputeSuckMesh(CGRect srcRectQuartz,
                       CGRect dstRectQuartz,
                       float progress,
                       DKWarpMesh *outMesh);

// Display-scoping geometry helper for DKMinimizeStage: returns true ONLY when `screenQuartz`
// intersects the union of `excludedRect` (minimizing/restoring window) and `targetRect` (Dock/tile).
// Uninvolved secondary monitors return false so they experience zero capture and zero frame freeze.
bool DKMinimizeStageScreenIntersectsScope(CGRect screenQuartz,
                                          CGRect excludedRect,
                                          CGRect targetRect);

#ifdef __cplusplus
}
#endif

#endif // DK_GENIE_EFFECT_H
