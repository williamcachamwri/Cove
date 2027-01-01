#pragma once

#import <Foundation/Foundation.h>

// Exact arm64 macOS 14-27 MultitouchSupport.framework MTTouch ABI (96 bytes, verified from MTGetPathFrame)
typedef struct {
    float x;
    float y;
} ZAMTPoint;

typedef struct {
    ZAMTPoint pos;
    ZAMTPoint vel;
} ZAMTVector;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier;
    int32_t state;
    int32_t fingerID;
    int32_t handID;
    ZAMTVector normalized;
    float size;
    int32_t field9;
    float angle;
    float majorAxis;
    float minorAxis;
    ZAMTVector absoluteVector;
    int32_t field14;
    int32_t field15;
    float density;
} ZAMTTouch;

_Static_assert(sizeof(ZAMTTouch) == 96, "ZAMTTouch must match MultitouchSupport 96-byte ABI");

typedef void *ZAMTDeviceRef;
typedef int (*ZAMTContactCallbackFn)(ZAMTDeviceRef device, ZAMTTouch *touches, int numTouches, double timestamp, int frame, void *refcon);

typedef CFArrayRef (*MTDeviceCreateListFn)(void);
typedef OSStatus (*MTDeviceStartFn)(ZAMTDeviceRef dev, int mode);
typedef OSStatus (*MTDeviceStopFn)(ZAMTDeviceRef dev);
typedef void (*MTRegisterContactFrameCallbackWithRefconFn)(ZAMTDeviceRef dev, ZAMTContactCallbackFn cb, void *refcon);
typedef void (*MTUnregisterContactFrameCallbackFn)(ZAMTDeviceRef dev, ZAMTContactCallbackFn cb);
typedef int (*MTDeviceGetSensorSurfaceDimensionsFn)(ZAMTDeviceRef dev, int *width, int *height);

// Runtime bindings for MultitouchSupport. No private framework is linked at build time.
typedef struct {
    MTDeviceCreateListFn createList;
    MTDeviceStartFn start;
    MTDeviceStopFn stop;
    MTRegisterContactFrameCallbackWithRefconFn registerCallback;
    MTUnregisterContactFrameCallbackFn unregisterCallback;
    MTDeviceGetSensorSurfaceDimensionsFn getDimensions;
} ZAMultitouchAPI;
