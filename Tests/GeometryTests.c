#include <assert.h>
#include <math.h>
#include <stdio.h>
#include "DKTypes.h"
#include "DKAnimatedProperty.h"
#include "DKGeometry.h"
#include "DKGenieEffect.h"

static void assertNear(double a, double b, double eps, const char *label) {
    if (fabs(a - b) > eps) {
        fprintf(stderr, "FAIL [%s]: got %.6f expected %.6f (eps %.6f)\n", label, a, b, eps);
        assert(0);
    }
}

static void testAnimatedProperty(void) {
    DKFloatAnim a;
    DKFloatAnimInit(&a, 0.0f, DKAnimCurveCosine);
    DKFloatAnimAnimateTo(&a, 100.0f, 1000.0, 200.0);
    assert(a.active);
    assert(!DKFloatAnimUpdate(&a, 1000.0));
    assertNear(a.now, 0.0, 1e-4, "cosine t=0");
    assert(!DKFloatAnimUpdate(&a, 1100.0));
    // At t=0.5: 0.5 - 0.5 * cos(pi/2) = 0.5
    assertNear(a.now, 50.0, 1e-3, "cosine t=0.5");
    assert(!DKFloatAnimUpdate(&a, 1050.0));
    // At t=0.25: 0.5 - 0.5 * cos(pi/4) = 0.1464466
    assertNear(a.now, 14.64466, 1e-3, "cosine t=0.25");
    assert(DKFloatAnimUpdate(&a, 1200.0));
    assertNear(a.now, 100.0, 1e-4, "cosine t=1");
    assert(!a.active);

    DKFloatRectAnim ra;
    DKFloatRectAnimInit(&ra, (DKFloatRect){0, 0, 50, 50}, DKAnimCurveLinear);
    DKFloatRectAnimAnimateTo(&ra, (DKFloatRect){100, 20, 250, 120}, 0.0, 100.0);
    assert(!DKFloatRectAnimUpdate(&ra, 50.0));
    assertNear(ra.now.x0, 50.0, 1e-3, "rect x0");
    assertNear(ra.now.y0, 10.0, 1e-3, "rect y0");
    assertNear(ra.now.x1, 150.0, 1e-3, "rect x1");
    assertNear(ra.now.y1, 85.0, 1e-3, "rect y1");
    assert(DKFloatRectAnimUpdate(&ra, 100.0));
    assertNear(ra.now.x1, 250.0, 1e-4, "rect end x1");
}

static void testExactInsetsAndCornerRadius(void) {
    // Verify 0x100078598 modern Liquid Glass breakpoints
    DKFloorInsets hi = DKComputeInsetsAndTileSize(128.0f, true);
    assertNear(hi.tileInset, 3.0, 1e-5, "inset >127");
    assertNear(hi.distanceBottom, 10.0, 1e-5, "bottom >127");
    assertNear(hi.distanceSides, 9.0, 1e-5, "sides >127");
    assertNear(hi.distanceTop, 6.0, 1e-5, "top >127");
    assertNear(hi.effectiveTileSize, 134.0, 1e-5, "eff >127");

    DKFloorInsets mid = DKComputeInsetsAndTileSize(54.0f, true);
    assertNear(mid.tileInset, 2.0, 1e-5, "inset 54");
    assertNear(mid.distanceBottom, 10.0, 1e-5, "bottom 54");
    assertNear(mid.distanceSides, 8.0, 1e-5, "sides 54");
    assertNear(mid.distanceTop, 6.0, 1e-5, "top 54");
    assertNear(mid.effectiveTileSize, 58.0, 1e-5, "eff 54");

    DKFloorInsets sm = DKComputeInsetsAndTileSize(36.0f, true);
    assertNear(sm.tileInset, 1.0, 1e-5, "inset 36");
    assertNear(sm.distanceBottom, 7.0, 1e-5, "bottom 36");
    assertNear(sm.distanceSides, 3.0, 1e-5, "sides 36");
    assertNear(sm.distanceTop, 5.0, 1e-5, "top 36");

    // Verify 0x1000ea2b4 corner radius breakpoints
    assertNear(DKModernFloorCornerRadius(130.0f), 48.0, 1e-5, "cr >127");
    assertNear(DKModernFloorCornerRadius(70.0f), 28.0, 1e-5, "cr >63");
    assertNear(DKModernFloorCornerRadius(54.0f), 22.0, 1e-5, "cr >47");
    assertNear(DKModernFloorCornerRadius(36.0f), 15.0, 1e-5, "cr >31");
    assertNear(DKModernFloorCornerRadius(24.0f), 12.0, 1e-5, "cr <=31");
}


int main(void) {
    testAnimatedProperty();
    testExactInsetsAndCornerRadius();
    printf("GeometryTests: ALL PASSED\n");
    return 0;
}
