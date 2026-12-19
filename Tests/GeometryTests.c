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


int main(void) {
    testAnimatedProperty();
    printf("GeometryTests: ALL PASSED\n");
    return 0;
}
