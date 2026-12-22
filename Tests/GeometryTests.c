#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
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

    // Verify 0x1000ea2b4 corner radius breakpoints (macOS 26+ ModernFloorLayer)
    assertNear(DKModernFloorCornerRadius(130.0f), 48.0, 1e-5, "cr >127");
    assertNear(DKModernFloorCornerRadius(70.0f), 28.0, 1e-5, "cr >63");
    assertNear(DKModernFloorCornerRadius(54.0f), 22.0, 1e-5, "cr >47");
    assertNear(DKModernFloorCornerRadius(36.0f), 15.0, 1e-5, "cr >31");
    assertNear(DKModernFloorCornerRadius(24.0f), 12.0, 1e-5, "cr <=31");

    // Verify Dock 14.6 (0x10017333c) & 15.8 (0x1002707e0) classic FloorLayer corner radius: round(tileSize * 5/16)
    assertNear(DKLegacyFloorCornerRadius(128.0f), 40.0, 1e-5, "legacy cr 128");
    assertNear(DKLegacyFloorCornerRadius(96.0f),  30.0, 1e-5, "legacy cr 96");
    assertNear(DKLegacyFloorCornerRadius(64.0f),  20.0, 1e-5, "legacy cr 64");
    assertNear(DKLegacyFloorCornerRadius(48.0f),  15.0, 1e-5, "legacy cr 48");
    assertNear(DKLegacyFloorCornerRadius(16.0f),   5.0, 1e-5, "legacy cr 16");
    assertNear(DKLegacyFloorCornerRadius(8.0f),    4.0, 1e-5, "legacy cr min clamp");

    // Verify DKLayoutSolve selects modern vs legacy corner radius and shrinks on crowded Docks
    DKTileLayoutInput row[40];
    memset(row, 0, sizeof(row));
    for (int i = 0; i < 40; ++i) {
        row[i].scale = 1.0f;
        row[i].squeeze = 1.0f;
        row[i].positionUnit = (float)i;
    }
    DKLayoutParams lp = {
        .orientation = DKOrientationBottom,
        .screenX = 0.0f, .screenY = 0.0f, .screenWidth = 1512.0f, .screenHeight = 982.0f,
        .desiredTileSize = 128.0f, .actualLargeSize = 128.0f,
        .magnificationOn = false, .fishNow = 0.0f,
        .cursorPrimary = 756.0f, .cursorValid = false,
        .autoHideNow = 0.0f, .modernGlass = false, .isRTL = false,
    };
    DKLayoutResult rLegacyLg;
    DKLayoutSolve(&lp, row, 6, NULL, &rLegacyLg);
    assertNear(rLegacyLg.tileSize, 134.0, 1e-3, "legacy 128 effective tileSize");
    assertNear(rLegacyLg.floorCornerRadius, 42.0, 1e-3, "legacy 128 unclipped cornerRadius");

    lp.desiredTileSize = 64.0f;
    DKLayoutResult rLegacyMed;
    DKLayoutSolve(&lp, row, 6, NULL, &rLegacyMed);
    assertNear(rLegacyMed.tileSize, 68.0, 1e-3, "legacy 64 effective tileSize");
    assertNear(rLegacyMed.floorCornerRadius, 21.0, 1e-3, "legacy 64 cornerRadius");

    // Crowded Dock shrinks tileSize below 32pt and proportionally shrinks legacy floorCornerRadius
    lp.screenWidth = 1280.0f;
    DKLayoutResult rLegacyCrowded;
    DKLayoutSolve(&lp, row, 40, NULL, &rLegacyCrowded);
    assert(rLegacyCrowded.tileSize < 32.0f);
    assertNear(rLegacyCrowded.floorCornerRadius, DKLegacyFloorCornerRadius(rLegacyCrowded.tileSize), 1e-3,
               "legacy crowded cornerRadius tracks clamped tileSize");
    assert(rLegacyCrowded.floorCornerRadius < rLegacyMed.floorCornerRadius);

    lp.modernGlass = true;
    lp.desiredTileSize = 54.0f;
    DKLayoutResult rModern;
    DKLayoutSolve(&lp, row, 6, NULL, &rModern);
    assertNear(rModern.floorCornerRadius, 22.0, 1e-3, "modern 54 cornerRadius");
}

static void testExactFisheyeWarpAndZeroGap(void) {
    // 10 tiles (including 1 separator 0.45) on 1512x982 screen
    DKTileLayoutInput tiles[10];
    memset(tiles, 0, sizeof(tiles));
    float unit = 0.0f;
    for (int i = 0; i < 10; ++i) {
        tiles[i].scale = (i == 7) ? DK_SEPARATOR_SCALE : 1.0f;
        tiles[i].squeeze = 1.0f;
        tiles[i].positionUnit = unit;
        tiles[i].bounceHeight = 0.0f;
        tiles[i].notifyBounce = false;
        tiles[i].fixedCrossSize = false;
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

static void testBouncePhysics(void) {
    // Launch bounce (0x10002dbc0): 0 at t=0, 1 at t=350ms, 0 at t=700ms
    assertNear(DKBounceEvaluateLaunch(0.0, 350.0f), 0.0, 1e-4, "launch t=0");
    assertNear(DKBounceEvaluateLaunch(350.0, 350.0f), 1.0, 1e-4, "launch t=350 peak");
    assertNear(DKBounceEvaluateLaunch(700.0, 350.0f), 0.0, 1e-4, "launch t=700 land");
    assertNear(DKBounceEvaluateLaunch(1050.0, 350.0f), 1.0, 1e-4, "launch t=1050 peak2");

    // Attention 3-bounce damped decay (0x10002dc3c): peaks at 250ms (1.0), 500+163=663ms (0.5), 826+106=932ms (0.25)
    bool rest = false;
    assertNear(DKBounceEvaluateAttention(250.0, 2000.0, &rest), 1.0, 1e-3, "attn bounce 1 peak");
    assert(!rest);
    assertNear(DKBounceEvaluateAttention(500.0 + 163.0, 2000.0, &rest), 0.5, 1e-3, "attn bounce 2 peak");
    assert(!rest);
    assertNear(DKBounceEvaluateAttention(500.0 + 326.0 + 106.0, 2000.0, &rest), 0.25, 1e-3, "attn bounce 3 peak");
    assert(!rest);
    assertNear(DKBounceEvaluateAttention(1500.0, 2000.0, &rest), 0.0, 1e-4, "attn rest");
    assert(rest);

    // Bounce amplitude (0x100012138): launch vs notify peeking over autohide
    assertNear(DKBounceLiftPoints(1.0f, 58.0f, false, 0.0f, 0.0f), 16.0, 1e-4, "launch lift 58pt");
    assertNear(DKBounceLiftPoints(1.0f, 58.0f, false, 1.0f, 84.0f), 0.0, 1e-4, "launch lift hidden");
    assertNear(DKBounceLiftPoints(1.0f, 58.0f, true, 1.0f, 84.0f), 84.0, 1e-4, "notify lift peeks over autohide");
}

static void testStacksProgressIndicator(void) {
    // Fan R=3000 arc (0x100072230)
    DKFanItemLayout fan[10];
    size_t n = DKStackFanComputeLayout(6, 700.0, 56.0, 12.0, true, fan, 10);
    assert(n == 6);
    assert(fan[0].centerY < fan[5].centerY);
    assert(fan[5].centerX > fan[0].centerX); // curves right along R=3000 circle
    assert(fan[5].angleRad < fan[0].angleRad); // progressive negative tilt

    // Grid layout (0x10001b4d4)
    DKGridLayoutMetrics g = DKStackGridComputeLayout(12, 800.0, 600.0, -1);
    assert(g.columns >= 4 && g.rows >= 3);
    assertNear(g.cellSize - g.iconSize, 28.0, 1e-4, "grid padding 28pt");

    // Indicator threshold 33pt (0x10000ab48)
    assert(DKIndicatorTierForSize(33.0f) == DKIndicatorTierNormal);
    assert(DKIndicatorTierForSize(32.9f) == DKIndicatorTierCompact);

    // Progress fill width (0x100048c7c)
    bool vis = true;
    assertNear(DKProgressFillWidth(-2.0f, 40.0f, 6.0f, &vis), 0.0, 1e-4, "progress sentinel -2");
    assert(!vis);
    assertNear(DKProgressFillWidth(0.5f, 40.0f, 6.0f, &vis), 20.0, 1e-4, "progress 50%");
    assert(vis);
    assertNear(DKProgressFillWidth(0.05f, 40.0f, 6.0f, &vis), 5.0, 1e-4, "progress min height-1");
    assert(vis);

    // Timing formulas
    assertNear(DKFisheyeDurationMs(100.0f, 54.0f, 0.0f, true), 270.0, 1e-4, "fisheye drag 270ms");
    double fDur = DKFisheyeDurationMs(100.0f, 54.0f, 0.0f, false);
    assert(fDur > 80.0 && fDur < 200.0);
    double ahDur = DKAutoHideDurationMs(0.0f, 80.0f, 60.0f);
    assert(ahDur >= 240.0 && ahDur <= 360.0);
    // Verify rigid fixedCrossSize Mini Player never stretches on hover & has 0.0px seams with neighbors
    DKTileLayoutInput mpInputs[5] = {
        { .scale = 1.0f,  .squeeze = 1.0f, .positionUnit = 0.0f,  .fixedCrossSize = false },
        { .scale = 1.0f,  .squeeze = 1.0f, .positionUnit = 1.0f,  .fixedCrossSize = false },
        { .scale = DK_MINI_PLAYER_SCALE_H, .squeeze = 1.0f, .positionUnit = 2.0f,  .fixedCrossSize = true  },
        { .scale = 0.45f, .squeeze = 1.0f, .positionUnit = 2.0f + DK_MINI_PLAYER_SCALE_H, .fixedCrossSize = false },
        { .scale = 1.0f,  .squeeze = 1.0f, .positionUnit = 2.45f + DK_MINI_PLAYER_SCALE_H, .fixedCrossSize = false },
    };
    DKTileLayoutOutput mpOuts[5];
    DKLayoutResult mpRes;
    DKLayoutParams mpParams = {
        .orientation = DKOrientationBottom,
        .screenX = 0.0f, .screenY = 0.0f, .screenWidth = 1680.0f, .screenHeight = 1050.0f,
        .desiredTileSize = 44.0f, .actualLargeSize = 74.0f,
        .magnificationOn = true, .fishNow = 1.0f,
        .cursorPrimary = 840.0f, .cursorValid = true,
        .autoHideNow = 0.0f, .modernGlass = true, .isRTL = false,
    };
    DKLayoutSolve(&mpParams, mpInputs, 5, mpOuts, &mpRes);
    float expectedRigidW = DK_MINI_PLAYER_SCALE_H * mpRes.tileSize;
    assertNear(DKFloatRectWidth(mpOuts[2].frame), expectedRigidW, 0.05, "rigid Mini Player never stretches under magnification");
    assertNear(DKFloatRectHeight(mpOuts[2].frame), mpRes.tileSize, 0.05, "rigid Mini Player keeps base tileSize height");
    assertNear(mpOuts[1].frame.x1, mpOuts[2].frame.x0, 0.05, "zero-gap left seam before Mini Player");
    assertNear(mpOuts[2].frame.x1, mpOuts[3].frame.x0, 0.05, "zero-gap right seam after Mini Player");

    // Verify TWO simultaneous rigid slots (Messages pill + Mini Player) NEVER stretch under peak magnification
    DKTileLayoutInput dualInputs[7] = {
        { .scale = 1.0f,  .squeeze = 1.0f, .positionUnit = 0.0f,  .fixedCrossSize = false },
        { .scale = 2.10f, .squeeze = 1.0f, .positionUnit = 1.0f,  .fixedCrossSize = true  }, // Messages pill
        { .scale = 1.0f,  .squeeze = 1.0f, .positionUnit = 3.10f, .fixedCrossSize = false },
        { .scale = 1.0f,  .squeeze = 1.0f, .positionUnit = 4.10f, .fixedCrossSize = false },
        { .scale = DK_MINI_PLAYER_SCALE_H, .squeeze = 1.0f, .positionUnit = 5.10f, .fixedCrossSize = true }, // Mini Player
        { .scale = 0.45f, .squeeze = 1.0f, .positionUnit = 5.10f + DK_MINI_PLAYER_SCALE_H, .fixedCrossSize = false },
        { .scale = 1.0f,  .squeeze = 1.0f, .positionUnit = 5.55f + DK_MINI_PLAYER_SCALE_H, .fixedCrossSize = false },
    };
    DKTileLayoutOutput dualOuts[7];
    DKLayoutResult dualRes;
    DKLayoutSolve(&mpParams, dualInputs, 7, dualOuts, &dualRes);
    assertNear(DKFloatRectWidth(dualOuts[1].frame), 2.10f * dualRes.tileSize, 0.05, "dual rigid Messages pill locked");
    assertNear(DKFloatRectWidth(dualOuts[4].frame), DK_MINI_PLAYER_SCALE_H * dualRes.tileSize, 0.05, "dual rigid Mini Player locked");
    for (int i = 0; i < 6; ++i) {
        assertNear(dualOuts[i].frame.x1, dualOuts[i + 1].frame.x0, 0.05, "dual rigid seamless neighbors");
    }
}

static void testExactGenieScaleAndSuckMeshes(void) {
    // Exact duration & modifier multipliers (0x100090504..0x100090570)
    assertNear(DKResolveMinimizeDurationMs(false, false, false, false), 500.0, 1e-4, "base minimize dur 500ms");
    assertNear(DKResolveMinimizeDurationMs(true,  false, false, false), 5000.0, 1e-4, "Shift slow-mo 10x");
    assertNear(DKResolveMinimizeDurationMs(false, true,  false, false), 1000.0, 1e-4, "Control slow-mo 2x");
    assertNear(DKResolveMinimizeDurationMs(true,  true,  false, false), 10000.0, 1e-4, "Shift+Ctrl slow-mo 20x");
    assertNear(DKResolveMinimizeDurationMs(true,  false, false, true),  500.0, 1e-4, "Cmd+Shift stays 500ms");

    // Exact per-effect duration table (0x10026603c: Genie=500ms, Scale=200ms, Suck=400ms)
    assertNear(DKResolveMinimizeDurationForEffectMs(DKMinimizeEffectGenie, false, false, false, false), 500.0, 1e-4, "Genie 500ms");
    assertNear(DKResolveMinimizeDurationForEffectMs(DKMinimizeEffectScale, false, false, false, false), 200.0, 1e-4, "Scale 200ms");
    assertNear(DKResolveMinimizeDurationForEffectMs(DKMinimizeEffectSuck,  false, false, false, false), 400.0, 1e-4, "Suck 400ms");
    assertNear(DKResolveMinimizeDurationForEffectMs(DKMinimizeEffectScale, true,  false, false, false), 2000.0, 1e-4, "Scale+Shift 2000ms");
    assertNear(DKResolveMinimizeDurationForEffectMs(DKMinimizeEffectSuck,  false, true,  false, false), 800.0, 1e-4, "Suck+Ctrl 800ms");

    // Direction resolution (0x100091f98..0x100091ff0)
    CGRect srcB = CGRectMake(200, 120, 900, 600);
    CGRect dstB = CGRectMake(1150, 880, 56, 56);
    assert(DKMinimizeDirectionForDockOrientation(DKOrientationBottom, srcB, dstB) == DKMinimizeDirectionBottom);
    assert(DKMinimizeDirectionForDockOrientation(DKOrientationLeft, srcB, CGRectMake(12, 650, 56, 56)) == DKMinimizeDirectionLeft);
    assert(DKMinimizeDirectionForDockOrientation(DKOrientationRight, srcB, CGRectMake(1440, 650, 56, 56)) == DKMinimizeDirectionRight);

    // Bottom Genie: exact boundary fidelity at t=0 and t=1, funnel pinch at t=0.25/0.50/0.75
    DKWarpMesh m;
    assert(DKComputeGenieMesh(srcB, dstB, DKMinimizeDirectionBottom, 0.0f, &m));
    assert(m.meshWidth == 2 && m.meshHeight >= 2);
    assertNear(m.vertices[0].globalX, 200.0, 0.05, "genie bottom t=0 top-left X");
    assertNear(m.vertices[0].globalY, 120.0, 0.05, "genie bottom t=0 top-left Y");
    assertNear(m.vertices[1].globalX, 1100.0, 0.05, "genie bottom t=0 top-right X");
    assertNear(m.vertices[(m.meshHeight - 1) * 2 + 0].globalY, 720.0, 0.05, "genie bottom t=0 bottom Y");

    // Mid-pinch (t=0.25): top stays anchored while bottom pinches inward forming classic Genie funnel!
    assert(DKComputeGenieMesh(srcB, dstB, DKMinimizeDirectionBottom, 0.25f, &m));
    assert(m.meshHeight >= 8);
    float topW25 = m.vertices[1].globalX - m.vertices[0].globalX;
    float botW25 = m.vertices[(m.meshHeight - 1) * 2 + 1].globalX - m.vertices[(m.meshHeight - 1) * 2 + 0].globalX;
    assertNear(topW25, 900.0, 1.0, "genie bottom t=0.25 top anchored");
    assert(botW25 < topW25 * 0.75f);

    // End (t=1.0): lands pixel-exact inside destination Dock tile
    assert(DKComputeGenieMesh(srcB, dstB, DKMinimizeDirectionBottom, 1.0f, &m));
    assertNear(m.vertices[0].globalX, 1150.0, 0.1, "genie bottom t=1 top-left X");
    assertNear(m.vertices[0].globalY, 880.0, 0.1, "genie bottom t=1 top-left Y");
    assertNear(m.vertices[1].globalX, 1206.0, 0.1, "genie bottom t=1 top-right X");
    assertNear(m.vertices[(m.meshHeight - 1) * 2 + 1].globalY, 936.0, 0.1, "genie bottom t=1 bottom Y");

    // Left & Right Genie exact endpoints
    CGRect dstL = CGRectMake(12, 650, 56, 56);
    assert(DKComputeGenieMesh(srcB, dstL, DKMinimizeDirectionLeft, 1.0f, &m));
    assert(m.meshHeight == 2 && m.meshWidth >= 2);
    assertNear(m.vertices[0].globalX, 12.0, 0.1, "genie left t=1 X0");
    assertNear(m.vertices[m.meshWidth - 1].globalX, 68.0, 0.1, "genie left t=1 X1");

    CGRect dstR = CGRectMake(1440, 650, 56, 56);
    assert(DKComputeGenieMesh(srcB, dstR, DKMinimizeDirectionRight, 1.0f, &m));
    assert(m.meshHeight == 2 && m.meshWidth >= 2);
    assertNear(m.vertices[0].globalX, 1440.0, 0.1, "genie right t=1 X0");
    assertNear(m.vertices[m.meshWidth - 1].globalX, 1496.0, 0.1, "genie right t=1 X1");

    // Overlapping window (bottom crosses below dock edge) remains finite and bounded
    CGRect overlapSrc = CGRectMake(200, 400, 800, 520);
    assert(DKComputeGenieMesh(overlapSrc, dstB, DKMinimizeDirectionBottom, 0.5f, &m));
    for (uint32_t i = 0; i < m.meshWidth * m.meshHeight; ++i) {
        assert(isfinite(m.vertices[i].globalX) && isfinite(m.vertices[i].globalY));
    }

    // Scale & Suck meshes
    assert(DKComputeScaleMesh(srcB, dstB, 1.0f, &m));
    assert(m.meshWidth == 2 && m.meshHeight == 2);
    assertNear(m.vertices[0].globalX, 1150.0, 0.05, "scale t=1 x0");
    assertNear(m.vertices[3].globalY, 936.0, 0.05, "scale t=1 y1");

    assert(DKComputeSuckMesh(srcB, dstB, 0.5f, &m));
    assert(m.meshWidth >= 2 && m.meshWidth <= 20 && m.meshHeight >= 2 && m.meshHeight <= 20);
    assert(DKComputeSuckMesh(srcB, dstB, 1.0f, &m));
    assertNear(m.vertices[0].globalX, 1150.0, 0.1, "suck t=1 x0");
    assertNear(m.vertices[m.meshWidth * m.meshHeight - 1].globalY, 936.0, 0.1, "suck t=1 y1");
}

static void testSubsteppedSpringParity(void) {
    // Verify identical spring convergence (< 1e-3 delta) across 120Hz (dt=1/120),
    // 60Hz (dt=1/60), and simulated 85ms hitch frames (dt=0.085s).
    const double stiffness = 260.0;
    const double damping = 28.0;
    const double target = 1.0;

    // 0.340s = 40.8 frames @120Hz -> use 0.510s = 6 * 0.085s, compare at 0.510s (exact integer multiple of 0.085s,
    // 30.6 -> use 1.02s = 12 * 0.085s = 61.2 -> use exact common multiple: 0.51s with exact final remainder OR
    // 1.70s = 20 * 0.085s = 102 * (1/60)s = 204 * (1/120)s! Wait: 0.85s = 10 * 0.085s = 51 * (1/60)s = 102 * (1/120)s!)
    // Even better: check BOTH mid-flight (0.17s = 2*0.085s, 10.2 frames@60Hz -> wait: 0.85s / 5 = 0.17s;
    // at 0.255s: 3*0.085s, at 0.85s: exact 102*1/120 == 51*1/60 == 10*0.085; AND 0.25s: 30*1/120 == 15*1/60 == 2*0.085 + 0.080!)
    double checkDurations[] = { 0.17, 0.34, 0.85 };
    for (size_t c = 0; c < sizeof(checkDurations) / sizeof(checkDurations[0]); ++c) {
        double totalT = checkDurations[c];
        DKSpringState s120 = { .pos = 0.0, .vel = 0.0 };
        DKSpringState s60 = { .pos = 0.0, .vel = 0.0 };
        DKSpringState sHitch = { .pos = 0.0, .vel = 0.0 };

        double t120 = 0.0;
        while (t120 + 1e-9 < totalT) {
            double dt = fmin(1.0 / 120.0, totalT - t120);
            DKSpringStepSubstepped(&s120, target, stiffness, damping, dt, true);
            t120 += dt;
        }
        double t60 = 0.0;
        while (t60 + 1e-9 < totalT) {
            double dt = fmin(1.0 / 60.0, totalT - t60);
            DKSpringStepSubstepped(&s60, target, stiffness, damping, dt, true);
            t60 += dt;
        }
        double tH = 0.0;
        while (tH + 1e-9 < totalT) {
            double dt = fmin(0.085, totalT - tH);
            DKSpringStepSubstepped(&sHitch, target, stiffness, damping, dt, true);
            tH += dt;
        }
        assertNear(s120.pos, s60.pos, 1e-3, "substepped spring 120Hz vs 60Hz parity");
        assertNear(s120.pos, sHitch.pos, 1e-3, "substepped spring 120Hz vs 85ms hitch parity");
    }

    // Verify full settling to target = 1.0 under all cadences
    DKSpringState settled = { .pos = 0.0, .vel = 0.0 };
    bool done = false;
    for (int i = 0; i < 40; ++i) {
        done = DKSpringStepSubstepped(&settled, target, stiffness, damping, 0.085, true);
    }
    assert(done);
    assertNear(settled.pos, 1.0, 1e-5, "substepped spring settles to target");
}

static void testMinimizeStageDisplayScoping(void) {
    CGRect primary   = CGRectMake(0.0, 0.0, 1920.0, 1080.0);
    CGRect secondary = CGRectMake(1920.0, 0.0, 1920.0, 1080.0);

    // Primary-only window (x = 200..1100) minimizing into primary-monitor Dock (x = 400..1500)
    CGRect winPrimary = CGRectMake(200.0, 120.0, 900.0, 600.0);
    CGRect dockPrimary = CGRectMake(400.0, 1020.0, 1100.0, 60.0);
    assert(DKMinimizeStageScreenIntersectsScope(primary, winPrimary, dockPrimary) == true);
    assert(DKMinimizeStageScreenIntersectsScope(secondary, winPrimary, dockPrimary) == false);

    // Window straddling primary & secondary displays must include BOTH monitors
    CGRect straddleWin = CGRectMake(1600.0, 120.0, 700.0, 500.0);
    assert(DKMinimizeStageScreenIntersectsScope(primary, straddleWin, dockPrimary) == true);
    assert(DKMinimizeStageScreenIntersectsScope(secondary, straddleWin, dockPrimary) == true);

    // Secondary-only window minimizing to primary Dock includes both via union funnel bounding box
    CGRect winSecondary = CGRectMake(2100.0, 140.0, 800.0, 500.0);
    assert(DKMinimizeStageScreenIntersectsScope(primary, winSecondary, dockPrimary) == true);
    assert(DKMinimizeStageScreenIntersectsScope(secondary, winSecondary, dockPrimary) == true);
}

int main(void) {
    testAnimatedProperty();
    testExactInsetsAndCornerRadius();
    testExactFisheyeWarpAndZeroGap();
    testBouncePhysics();
    testStacksProgressIndicator();
    testExactGenieScaleAndSuckMeshes();
    testSubsteppedSpringParity();
    testMinimizeStageDisplayScoping();
    printf("GeometryTests: ALL PASSED\n");
    return 0;
}
