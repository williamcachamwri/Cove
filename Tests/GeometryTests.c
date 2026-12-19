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

static void testExactFisheyeWarpAndZeroGap(void) {
    // 10 tiles (including 1 separator 0.45) on 1512x982 screen
    DKTileLayoutInput tiles[10];
    float unit = 0.0f;
    for (int i = 0; i < 10; ++i) {
        tiles[i].scale = (i == 7) ? DK_SEPARATOR_SCALE : 1.0f;
        tiles[i].squeeze = 1.0f;
        tiles[i].positionUnit = unit;
        tiles[i].bounceHeight = 0.0f;
        tiles[i].notifyBounce = false;
        unit += tiles[i].scale;
    }

    DKLayoutParams p = {
        .orientation = DKOrientationBottom,
        .screenX = 0, .screenY = 0, .screenWidth = 1512, .screenHeight = 982,
        .desiredTileSize = 54.0f,
        .actualLargeSize = 100.0f,
        .magnificationOn = true,
        .fishNow = 1.0f,
        .cursorPrimary = 756.0f,
        .cursorValid = true,
        .autoHideNow = 0.0f,
        .modernGlass = true,
        .isRTL = false,
    };

    // Place cursor directly over center of tile 4
    DKTileLayoutOutput outUnmag[10];
    DKLayoutResult resUnmag;
    p.fishNow = 0.0f;
    DKLayoutSolve(&p, tiles, 10, outUnmag, &resUnmag);
    float tile4Center = 0.5f * (outUnmag[4].frame.x0 + outUnmag[4].frame.x1);

    // Solve magnified at tile 4 center
    p.fishNow = 1.0f;
    p.cursorPrimary = tile4Center;
    DKTileLayoutOutput outMag[10];
    DKLayoutResult resMag;
    DKLayoutSolve(&p, tiles, 10, outMag, &resMag);

    // Tile directly under cursor must have EXACT width == largeSize (100 + 2*2 = 104pt)!
    assertNear(DKFloatRectWidth(outMag[4].frame), resMag.largeSize, 1e-3, "centered tile exact largeSize");
    // Adjacent tiles must touch with ZERO overlap and ZERO gap!
    for (int i = 0; i < 9; ++i) {
        assertNear(outMag[i].frame.x1, outMag[i + 1].frame.x0, 1e-3, "adjacent tiles seamless");
    }
    // Floor must strictly enclose all tiles with distanceSides padding
    assertNear(resMag.floorFrame.x0, outMag[0].frame.x0 - resMag.insets.distanceSides, 1e-2, "floor left");
    assertNear(resMag.floorFrame.x1, outMag[9].frame.x1 + resMag.insets.distanceSides, 1e-2, "floor right");

    // Inverse warp round-trip
    float un = DKUnwarpCoord(DKWarpCoord(tile4Center + 40.0f, resMag.fishCenter, resMag.fishSize, resMag.realScale),
                             resMag.fishCenter, resMag.fishSize, resMag.realScale);
    assertNear(un, tile4Center + 40.0f, 1e-2, "unwarp roundtrip");
}


int main(void) {
    testAnimatedProperty();
    testExactInsetsAndCornerRadius();
    testExactFisheyeWarpAndZeroGap();
    printf("GeometryTests: ALL PASSED\n");
    return 0;
}
