#import "DKGenieOverlayController.h"
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <math.h>
#import <simd/simd.h>

typedef uint32_t DKSLSConnectionID;
typedef DKSLSConnectionID (*DKSLSMainConnectionIDFn)(void);
typedef CFArrayRef _Nullable (*DKSLSHWCaptureWindowListFn)(DKSLSConnectionID cid,
                                                           const uint32_t *wids,
                                                           int count,
                                                           uint32_t options);

typedef struct {
    simd_float2 position;
    simd_float2 uv;
    simd_float2 winSize;
    float alpha;
    float isShadow;
} DKGenieGPUVertex;

static NSString *const kDKGenieMetalShaderSource =
    @"#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "struct VertexIn {\n"
     "    float2 position;\n"
     "    float2 uv;\n"
     "    float2 winSize;\n"
     "    float alpha;\n"
     "    float isShadow;\n"
     "};\n"
     "struct VertexOut {\n"
     "    float4 position [[position]];\n"
     "    float2 uv;\n"
     "    float2 winSize;\n"
     "    float alpha;\n"
     "    float isShadow;\n"
     "};\n"
     "vertex VertexOut dk_genie_vertex(const device VertexIn *verts [[buffer(0)]],\n"
     "                                 uint vid [[vertex_id]]) {\n"
     "    VertexOut out;\n"
     "    out.position = float4(verts[vid].position, 0.0, 1.0);\n"
     "    out.uv = verts[vid].uv;\n"
     "    out.winSize = verts[vid].winSize;\n"
     "    out.alpha = verts[vid].alpha;\n"
     "    out.isShadow = verts[vid].isShadow;\n"
     "    return out;\n"
     "}\n"
     "// Signed distance to a rounded window rectangle in pixel space\n"
     "static inline float dk_rrect_sdf(float2 p, float2 halfSize, float radius) {\n"
     "    float2 q = abs(p) - (halfSize - float2(radius));\n"
     "    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;\n"
     "}\n"
     "fragment float4 dk_genie_fragment(VertexOut in [[stage_in]],\n"
     "                                  texture2d<float> tex [[texture(0)]],\n"
     "                                  sampler samp [[sampler(0)]]) {\n"
     "    float2 halfSz = max(in.winSize * 0.5, float2(1.0));\n"
     "    float2 p = (in.uv - 0.5) * in.winSize;\n"
     "    if (in.isShadow > 0.5) {\n"
     "        // Soft macOS 27 elevation shadow hugging the warped rounded window\n"
     "        float shadowRadius = min(14.0, min(halfSz.x, halfSz.y) * 0.25);\n"
     "        float sd = dk_rrect_sdf(p, halfSz, shadowRadius);\n"
     "        float blur = 26.0;\n"
     "        float mask = 1.0 - smoothstep(-5.0, blur, sd);\n"
     "        float a = mask * mask * in.alpha;\n"
     "        return float4(0.0, 0.0, 0.0, a);\n"
     "    }\n"
     "    // Preserve native captured window corner alpha while gently anti-aliasing fallback edges\n"
     "    float edgeRadius = min(10.0, min(halfSz.x, halfSz.y) * 0.22);\n"
     "    float d = dk_rrect_sdf(p, halfSz, edgeRadius);\n"
     "    float aa = 1.0 - smoothstep(-0.75, 0.85, d);\n"
     "    if (aa <= 0.001) return float4(0.0);\n"
     "    float4 c = tex.sample(samp, clamp(in.uv, 0.0, 1.0));\n"
     "    return c * (in.alpha * aa);\n"
     "}\n";

@implementation DKGenieAnimationSpec
@end

@interface DKGenieActiveAnim : NSObject
@property (nonatomic, strong) id<MTLTexture> texture;
@property (nonatomic, assign) CGRect srcRectQuartz;
@property (nonatomic, copy) CGRect (^dstRectProvider)(void);
@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, assign) DKMinimizeEffect effect;
@property (nonatomic, assign) BOOL minimizing;
@property (nonatomic, assign) BOOL fadeOutAtEnd;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) double startTimeSec;
@property (nonatomic, assign) double durationSec;
@property (nonatomic, assign) BOOL firstFrameFired;
@property (nonatomic, assign) BOOL completionFired;
@property (nonatomic, assign) double finishedAtSec;
@property (nonatomic, copy, nullable) void (^onFirstFrame)(void);
@property (nonatomic, copy, nullable) void (^onProgress)(float progress);
@property (nonatomic, copy, nullable) void (^completion)(void);
@end

@implementation DKGenieActiveAnim
@end

@interface DKGenieOverlayController ()
@property (nonatomic, strong, nullable) id<MTLDevice> device;
@property (nonatomic, strong, nullable) id<MTLCommandQueue> commandQueue;
@property (nonatomic, strong, nullable) id<MTLRenderPipelineState> pipelineState;
@property (nonatomic, strong, nullable) id<MTLSamplerState> samplerState;
@property (nonatomic, strong, nullable) NSMutableArray<id<MTLBuffer>> *vertexRing;
@property (nonatomic, assign) NSUInteger vertexRingIndex;

@property (nonatomic, strong, nullable) NSWindow *overlayWindow;
@property (nonatomic, strong, nullable) CAMetalLayer *metalLayer;
@property (nonatomic, assign) CGRect overlayQuartzRect;
@property (nonatomic, assign) CGFloat overlayScale;

@property (nonatomic, strong) NSMutableArray<DKGenieActiveAnim *> *activeAnims;
@property (nonatomic, strong, nullable) CADisplayLink *displayLink;
@property (nonatomic, strong, nullable) NSTimer *fallbackTimer;
@end

@implementation DKGenieOverlayController

+ (CGFloat)primaryScreenHeight {
    NSScreen *primary = NSScreen.screens.firstObject ?: NSScreen.mainScreen;
    return primary ? primary.frame.size.height : 1080.0;
}

+ (CGRect)quartzRectFromAppKitRect:(NSRect)appKitRect {
    CGFloat ph = [self primaryScreenHeight];
    return CGRectMake(appKitRect.origin.x,
                      ph - (appKitRect.origin.y + appKitRect.size.height),
                      appKitRect.size.width,
                      appKitRect.size.height);
}

+ (NSRect)appKitRectFromQuartzRect:(CGRect)quartzRect {
    CGFloat ph = [self primaryScreenHeight];
    return NSMakeRect(quartzRect.origin.x,
                      ph - (quartzRect.origin.y + quartzRect.size.height),
                      quartzRect.size.width,
                      quartzRect.size.height);
}

+ (nullable CGImageRef)copyWindowSnapshotForWindowID:(CGWindowID)windowID {
    if (windowID == kCGNullWindowID) return NULL;

    static DKSLSMainConnectionIDFn sMainConn = NULL;
    static DKSLSHWCaptureWindowListFn sHWCapture = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (sl) {
            sMainConn = (DKSLSMainConnectionIDFn)dlsym(sl, "SLSMainConnectionID");
            sHWCapture = (DKSLSHWCaptureWindowListFn)dlsym(sl, "SLSHWCaptureWindowList");
        }
    });

    // Frameless 2x Retina hardware capture (~16ms, 0px offset drift against kCGWindowBounds)
    if (sMainConn && sHWCapture) {
        uint32_t wids[1] = { (uint32_t)windowID };
        CFArrayRef imgs = sHWCapture(sMainConn(), wids, 1, 0x008);
        if (imgs) {
            CGImageRef out = NULL;
            if (CFArrayGetCount(imgs) > 0) {
                CGImageRef first = (CGImageRef)CFArrayGetValueAtIndex(imgs, 0);
                if (first && CGImageGetWidth(first) > 0 && CGImageGetHeight(first) > 0) {
                    out = CGImageRetain(first);
                }
            }
            CFRelease(imgs);
            if (out) return out;
        }
    }

    typedef CGImageRef (*CGWinCreateImgFn)(CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption);
    static CGWinCreateImgFn sCGCreateImg = NULL;
    static dispatch_once_t cgOnce;
    dispatch_once(&cgOnce, ^{
        sCGCreateImg = (CGWinCreateImgFn)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    });
    if (sCGCreateImg) {
        CGImageRef img = sCGCreateImg(CGRectNull,
                                      kCGWindowListOptionIncludingWindow,
                                      windowID,
                                      kCGWindowImageBoundsIgnoreFraming | kCGWindowImageBestResolution);
        if (img && CGImageGetWidth(img) > 0 && CGImageGetHeight(img) > 0) {
            return img;
        }
        if (img) CGImageRelease(img);
    }
    return NULL;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _activeAnims = [NSMutableArray array];
        [self setupMetal];
    }
    return self;
}

- (void)dealloc {
    [self cancelAll];
}

- (void)setupMetal {
    self.device = MTLCreateSystemDefaultDevice();
    if (!self.device) return;

    self.commandQueue = [self.device newCommandQueue];
    NSError *err = nil;
    id<MTLLibrary> lib = [self.device newLibraryWithSource:kDKGenieMetalShaderSource options:nil error:&err];
    if (!lib) return;

    id<MTLFunction> vfn = [lib newFunctionWithName:@"dk_genie_vertex"];
    id<MTLFunction> ffn = [lib newFunctionWithName:@"dk_genie_fragment"];
    if (!vfn || !ffn) return;

    MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
    desc.vertexFunction = vfn;
    desc.fragmentFunction = ffn;
    desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    desc.colorAttachments[0].blendingEnabled = YES;
    desc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
    desc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
    desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
    desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
    desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;

    self.pipelineState = [self.device newRenderPipelineStateWithDescriptor:desc error:&err];

    MTLSamplerDescriptor *sd = [[MTLSamplerDescriptor alloc] init];
    sd.minFilter = MTLSamplerMinMagFilterLinear;
    sd.magFilter = MTLSamplerMinMagFilterLinear;
    sd.mipFilter = MTLSamplerMipFilterLinear;
    sd.sAddressMode = MTLSamplerAddressModeClampToEdge;
    sd.tAddressMode = MTLSamplerAddressModeClampToEdge;
    sd.maxAnisotropy = 8;
    self.samplerState = [self.device newSamplerStateWithDescriptor:sd];

    // Triple-buffered shared GPU vertex ring (131072 vertices/frame -> supports 16+ simultaneous
    // full-resolution 2-pass Genie animations without clipping, and grows dynamically if needed).
    NSUInteger bufBytes = 131072 * sizeof(DKGenieGPUVertex);
    NSMutableArray<id<MTLBuffer>> *ring = [NSMutableArray arrayWithCapacity:3];
    for (int i = 0; i < 3; ++i) {
        id<MTLBuffer> b = [self.device newBufferWithLength:bufBytes options:MTLResourceStorageModeShared];
        if (b) [ring addObject:b];
    }
    self.vertexRing = ring;
}

- (nullable id<MTLTexture>)prepareTextureFromCGImage:(CGImageRef)image {
    return [self textureFromCGImage:image];
}

- (nullable id<MTLTexture>)textureFromCGImage:(CGImageRef)image {
    if (!self.device || !image) return nil;
    size_t srcW = CGImageGetWidth(image);
    size_t srcH = CGImageGetHeight(image);
    if (srcW == 0 || srcH == 0) return nil;

    size_t maxDim = 4096;
    size_t w = srcW;
    size_t h = srcH;
    if (w > maxDim || h > maxDim) {
        double ratio = (double)maxDim / (double)(w > h ? w : h);
        w = (size_t)MAX(1.0, floor((double)w * ratio));
        h = (size_t)MAX(1.0, floor((double)h * ratio));
    }

    NSUInteger mipLevels = (NSUInteger)floor(log2((double)(w > h ? w : h))) + 1;
    if (mipLevels < 1) mipLevels = 1;

    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:w
                                                                                 height:h
                                                                              mipmapped:(mipLevels > 1)];
    td.mipmapLevelCount = mipLevels;
    td.usage = MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModeShared;

    // Zero-redraw fast path when SLSHWCaptureWindowList already produced native 32bpp premultiplied BGRA8.
    CGBitmapInfo bi = CGImageGetBitmapInfo(image);
    BOOL exactBGRA = (w == srcW && h == srcH &&
                      CGImageGetBitsPerComponent(image) == 8 &&
                      CGImageGetBitsPerPixel(image) == 32 &&
                      (bi & kCGBitmapByteOrderMask) == kCGBitmapByteOrder32Little &&
                      (bi & kCGBitmapAlphaInfoMask) == kCGImageAlphaPremultipliedFirst);
    if (exactBGRA) {
        CGDataProviderRef prov = CGImageGetDataProvider(image);
        CFDataRef raw = prov ? CGDataProviderCopyData(prov) : NULL;
        size_t bpr = CGImageGetBytesPerRow(image);
        if (raw && bpr >= w * 4 && (size_t)CFDataGetLength(raw) >= bpr * h) {
            id<MTLTexture> tex = [self.device newTextureWithDescriptor:td];
            if (tex) {
                [tex replaceRegion:MTLRegionMake2D(0, 0, w, h)
                       mipmapLevel:0
                         withBytes:CFDataGetBytePtr(raw)
                       bytesPerRow:bpr];
                if (mipLevels > 1 && self.commandQueue) {
                    id<MTLCommandBuffer> cb = [self.commandQueue commandBuffer];
                    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
                    [blit generateMipmapsForTexture:tex];
                    [blit endEncoding];
                    [cb commit];
                }
                CFRelease(raw);
                return tex;
            }
        }
        if (raw) CFRelease(raw);
    }

    size_t bytesPerRow = w * 4;
    void *pixels = calloc(h, bytesPerRow);
    if (!pixels) return nil;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, w, h, 8, bytesPerRow, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    if (!ctx) {
        free(pixels);
        return nil;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), image);
    CGContextRelease(ctx);

    id<MTLTexture> tex = [self.device newTextureWithDescriptor:td];
    if (tex) {
        [tex replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:pixels bytesPerRow:bytesPerRow];
        if (mipLevels > 1 && self.commandQueue) {
            id<MTLCommandBuffer> cb = [self.commandQueue commandBuffer];
            id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
            [blit generateMipmapsForTexture:tex];
            [blit endEncoding];
            [cb commit];
        }
    }
    free(pixels);
    return tex;
}

- (NSScreen *)screenCoveringQuartzRect:(CGRect)qRect {
    NSRect aRect = [DKGenieOverlayController appKitRectFromQuartzRect:qRect];
    NSPoint center = NSMakePoint(NSMidX(aRect), NSMidY(aRect));
    for (NSScreen *s in NSScreen.screens) {
        if (NSPointInRect(center, s.frame)) {
            return s;
        }
    }
    return NSScreen.mainScreen ?: NSScreen.screens.firstObject;
}

- (void)ensureOverlayWindowForScreen:(NSScreen *)screen {
    if (!screen || !self.device) return;
    NSRect frame = screen.frame;
    CGFloat scale = screen.backingScaleFactor > 0 ? screen.backingScaleFactor : 2.0;

    if (!self.overlayWindow) {
        NSWindow *win = [[NSWindow alloc] initWithContentRect:frame
                                                    styleMask:NSWindowStyleMaskBorderless
                                                      backing:NSBackingStoreBuffered
                                                        defer:NO];
        win.opaque = NO;
        win.backgroundColor = NSColor.clearColor;
        win.hasShadow = NO;
        win.ignoresMouseEvents = YES;
        win.releasedWhenClosed = NO;
        win.level = (NSWindowLevel)(CGWindowLevelForKey(kCGDockWindowLevelKey) + 12);
        win.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                                  NSWindowCollectionBehaviorStationary |
                                  NSWindowCollectionBehaviorFullScreenAuxiliary |
                                  NSWindowCollectionBehaviorIgnoresCycle);

        NSView *cv = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
        cv.wantsLayer = YES;
        CAMetalLayer *ml = [CAMetalLayer layer];
        ml.device = self.device;
        ml.pixelFormat = MTLPixelFormatBGRA8Unorm;
        ml.framebufferOnly = YES;
        ml.opaque = NO;
        ml.backgroundColor = CGColorGetConstantColor(kCGColorClear);
        ml.contentsScale = scale;
        ml.drawableSize = CGSizeMake(round(frame.size.width * scale), round(frame.size.height * scale));
        ml.frame = cv.bounds;
        cv.layer = ml;
        win.contentView = cv;

        self.overlayWindow = win;
        self.metalLayer = ml;
    } else if (!NSEqualRects(self.overlayWindow.frame, frame) || fabs(self.overlayScale - scale) > 0.01) {
        [self.overlayWindow setFrame:frame display:NO];
        self.overlayWindow.contentView.frame = NSMakeRect(0, 0, frame.size.width, frame.size.height);
        self.metalLayer.frame = self.overlayWindow.contentView.bounds;
        self.metalLayer.contentsScale = scale;
        self.metalLayer.drawableSize = CGSizeMake(round(frame.size.width * scale), round(frame.size.height * scale));
    }

    self.overlayQuartzRect = [DKGenieOverlayController quartzRectFromAppKitRect:frame];
    self.overlayScale = scale;
}

- (void)startDisplayLoop {
    if (self.displayLink || self.fallbackTimer) return;
    if (self.overlayWindow && [self.overlayWindow respondsToSelector:@selector(displayLinkWithTarget:selector:)]) {
        CADisplayLink *dl = [self.overlayWindow displayLinkWithTarget:self selector:@selector(renderTick)];
        [dl addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        self.displayLink = dl;
    } else {
        NSTimer *tm = [NSTimer timerWithTimeInterval:(1.0 / 120.0)
                                              target:self
                                            selector:@selector(renderTick)
                                            userInfo:nil
                                             repeats:YES];
        [NSRunLoop.mainRunLoop addTimer:tm forMode:NSRunLoopCommonModes];
        self.fallbackTimer = tm;
    }
}

- (void)stopDisplayLoop {
    if (self.displayLink) {
        [self.displayLink invalidate];
        self.displayLink = nil;
    }
    if (self.fallbackTimer) {
        [self.fallbackTimer invalidate];
        self.fallbackTimer = nil;
    }
}

- (void)playAnimationWithWindowImage:(CGImageRef)windowImage
                       srcRectQuartz:(CGRect)srcRectQuartz
                dstRectQuartzProvider:(CGRect (^)(void))dstRectProvider
                         orientation:(DKOrientation)orientation
                              effect:(DKMinimizeEffect)effect
                          minimizing:(BOOL)minimizing
                        fadeOutAtEnd:(BOOL)fadeOutAtEnd
                          durationMs:(double)durationMs
                        onFirstFrame:(nullable void (^)(void))onFirstFrame
                          onProgress:(nullable void (^)(float progress))onProgress
                          completion:(nullable void (^)(void))completion {
    if (!windowImage || !dstRectProvider) {
        if (onFirstFrame) onFirstFrame();
        if (completion) completion();
        return;
    }
    DKGenieAnimationSpec *spec = [[DKGenieAnimationSpec alloc] init];
    spec.windowImage = windowImage;
    spec.srcRectQuartz = srcRectQuartz;
    spec.dstRectProvider = dstRectProvider;
    spec.orientation = orientation;
    spec.effect = effect;
    spec.minimizing = minimizing;
    spec.fadeOutAtEnd = fadeOutAtEnd;
    spec.durationMs = durationMs;
    spec.onProgress = onProgress;
    spec.completion = completion;
    [self playBatchAnimations:@[spec] onFirstFrame:onFirstFrame];
}

- (void)playBatchAnimations:(NSArray<DKGenieAnimationSpec *> *)specs
               onFirstFrame:(nullable void (^)(void))onFirstFrame {
    if (!self.device || !self.pipelineState || specs.count == 0) {
        if (onFirstFrame) onFirstFrame();
        for (DKGenieAnimationSpec *spec in specs) {
            if (spec.completion) spec.completion();
        }
        return;
    }

    NSMutableArray<DKGenieActiveAnim *> *created = [NSMutableArray arrayWithCapacity:specs.count];
    for (DKGenieAnimationSpec *spec in specs) {
        if (!spec.dstRectProvider) {
            if (spec.completion) spec.completion();
            continue;
        }
        id<MTLTexture> tex = spec.preparedTexture ?: (spec.windowImage ? [self textureFromCGImage:spec.windowImage] : nil);
        if (!tex) {
            if (spec.completion) spec.completion();
            continue;
        }
        DKGenieActiveAnim *anim = [[DKGenieActiveAnim alloc] init];
        anim.texture = tex;
        anim.srcRectQuartz = spec.srcRectQuartz;
        anim.dstRectProvider = spec.dstRectProvider;
        anim.orientation = spec.orientation;
        anim.effect = spec.effect;
        anim.minimizing = spec.minimizing;
        anim.fadeOutAtEnd = spec.fadeOutAtEnd;
        anim.started = NO;
        anim.startTimeSec = 0.0;
        anim.durationSec = MAX(0.08, spec.durationMs / 1000.0);
        anim.onProgress = spec.onProgress;
        anim.completion = spec.completion;
        [created addObject:anim];
    }

    if (created.count == 0) {
        if (onFirstFrame) onFirstFrame();
        return;
    }

    // Attach the batch onFirstFrame callback to the first item so it fires once right after
    // the single synchronized Frame-0 command buffer covering ALL animations in the batch is scheduled.
    created.firstObject.onFirstFrame = onFirstFrame;

    NSScreen *scr = [self screenCoveringQuartzRect:created.firstObject.srcRectQuartz];
    [self ensureOverlayWindowForScreen:scr];

    [self.activeAnims addObjectsFromArray:created];
    [self.overlayWindow orderFrontRegardless];
    [self startDisplayLoop];
    // Render Frame 0 synchronously once for the entire batch so all animations launch on the exact same VSync.
    [self renderTick];
}

- (void)cancelAll {
    [self stopDisplayLoop];
    NSArray<DKGenieActiveAnim *> *remaining = [self.activeAnims copy];
    [self.activeAnims removeAllObjects];
    [self.overlayWindow orderOut:nil];
    for (DKGenieActiveAnim *a in remaining) {
        if (!a.firstFrameFired && a.onFirstFrame) {
            a.firstFrameFired = YES;
            a.onFirstFrame();
        }
        if (!a.completionFired && a.completion) {
            a.completionFired = YES;
            a.completion();
        }
    }
}

#pragma mark - Tessellation (Exact CGPointWarp -> Smooth GPU Triangles + Soft Elevation Shadow)

static inline simd_float2 DKQuartzToNDC(float gx, float gy, CGRect canvas) {
    float nx = ((gx - (float)canvas.origin.x) / (float)canvas.size.width) * 2.0f - 1.0f;
    float ny = 1.0f - ((gy - (float)canvas.origin.y) / (float)canvas.size.height) * 2.0f;
    return simd_make_float2(nx, ny);
}

static inline DKGenieGPUVertex DKMakeGPUVert(float gx, float gy, float u, float v,
                                             simd_float2 winSize, CGRect canvas,
                                             float alpha, float isShadow) {
    DKGenieGPUVertex out;
    out.position = DKQuartzToNDC(gx, gy, canvas);
    out.uv = simd_make_float2(u, v);
    out.winSize = winSize;
    out.alpha = alpha;
    out.isShadow = isShadow;
    return out;
}

// Emits triangle list for DKWarpMesh.
// When isShadow == YES, expands the warped mesh radially by shadowPad px with downward drop offset
// so the window carries Apple's authentic soft floating depth throughout the Genie bend.
+ (NSUInteger)emitTrianglesForMesh:(const DKWarpMesh *)mesh
                           srcRect:(CGRect)srcRect
                            canvas:(CGRect)canvas
                             alpha:(float)alpha
                          isShadow:(BOOL)isShadow
                         shadowPad:(float)shadowPad
                      shadowShiftY:(float)shadowShiftY
                         outBuffer:(DKGenieGPUVertex *)outVerts
                          capacity:(NSUInteger)cap {
    if (!mesh || mesh->meshWidth < 2 || mesh->meshHeight < 2) return 0;
    float srcW = (float)MAX(1.0, srcRect.size.width);
    float srcH = (float)MAX(1.0, srcRect.size.height);
    float invW = 1.0f / srcW;
    float invH = 1.0f / srcH;
    simd_float2 winSize = simd_make_float2(srcW, srcH);

    uint32_t mw = mesh->meshWidth;
    uint32_t mh = mesh->meshHeight;
    uint32_t subCols = (mw == 2 && mh > 2) ? 12 : (mw - 1);
    uint32_t subRows = (mh == 2 && mw > 2) ? 12 : (mh - 1);
    BOOL interpCols = (mw == 2 && mh > 2);
    BOOL interpRows = (mh == 2 && mw > 2);

    float uvPadX = isShadow ? (shadowPad * invW) : 0.0f;
    float uvPadY = isShadow ? (shadowPad * invH) : 0.0f;
    float shFlag = isShadow ? 1.0f : 0.0f;

    NSUInteger count = 0;

    for (uint32_t r = 0; r < subRows; ++r) {
        for (uint32_t c = 0; c < subCols; ++c) {
            if (count + 6 > cap) return count;

            DKWarpVertex q[4];
            if (interpCols) {
                const DKWarpVertex *row0L = &mesh->vertices[r * 2 + 0];
                const DKWarpVertex *row0R = &mesh->vertices[r * 2 + 1];
                const DKWarpVertex *row1L = &mesh->vertices[(r + 1) * 2 + 0];
                const DKWarpVertex *row1R = &mesh->vertices[(r + 1) * 2 + 1];
                float f0 = (float)c / (float)subCols;
                float f1 = (float)(c + 1) / (float)subCols;

                q[0] = (DKWarpVertex){
                    row0L->localX + (row0R->localX - row0L->localX) * f0,
                    row0L->localY,
                    row0L->globalX + (row0R->globalX - row0L->globalX) * f0,
                    row0L->globalY
                };
                q[1] = (DKWarpVertex){
                    row0L->localX + (row0R->localX - row0L->localX) * f1,
                    row0L->localY,
                    row0L->globalX + (row0R->globalX - row0L->globalX) * f1,
                    row0L->globalY
                };
                q[2] = (DKWarpVertex){
                    row1L->localX + (row1R->localX - row1L->localX) * f0,
                    row1L->localY,
                    row1L->globalX + (row1R->globalX - row1L->globalX) * f0,
                    row1L->globalY
                };
                q[3] = (DKWarpVertex){
                    row1L->localX + (row1R->localX - row1L->localX) * f1,
                    row1L->localY,
                    row1L->globalX + (row1R->globalX - row1L->globalX) * f1,
                    row1L->globalY
                };
            } else if (interpRows) {
                const DKWarpVertex *col0T = &mesh->vertices[c];
                const DKWarpVertex *col1T = &mesh->vertices[c + 1];
                const DKWarpVertex *col0B = &mesh->vertices[mw + c];
                const DKWarpVertex *col1B = &mesh->vertices[mw + c + 1];
                float g0 = (float)r / (float)subRows;
                float g1 = (float)(r + 1) / (float)subRows;

                q[0] = (DKWarpVertex){
                    col0T->localX,
                    col0T->localY + (col0B->localY - col0T->localY) * g0,
                    col0T->globalX,
                    col0T->globalY + (col0B->globalY - col0T->globalY) * g0
                };
                q[1] = (DKWarpVertex){
                    col1T->localX,
                    col1T->localY + (col1B->localY - col1T->localY) * g0,
                    col1T->globalX,
                    col1T->globalY + (col1B->globalY - col1T->globalY) * g0
                };
                q[2] = (DKWarpVertex){
                    col0T->localX,
                    col0T->localY + (col0B->localY - col0T->localY) * g1,
                    col0T->globalX,
                    col0T->globalY + (col0B->globalY - col0T->globalY) * g1
                };
                q[3] = (DKWarpVertex){
                    col1T->localX,
                    col1T->localY + (col1B->localY - col1T->localY) * g1,
                    col1T->globalX,
                    col1T->globalY + (col1B->globalY - col1T->globalY) * g1
                };
            } else {
                q[0] = mesh->vertices[r * mw + c];
                q[1] = mesh->vertices[r * mw + c + 1];
                q[2] = mesh->vertices[(r + 1) * mw + c];
                q[3] = mesh->vertices[(r + 1) * mw + c + 1];
            }

            float spanX = 1.0f;
            float spanY = 1.0f;
            if (isShadow) {
                float dlx = fabsf(q[1].localX - q[0].localX);
                float dly = fabsf(q[2].localY - q[0].localY);
                if (dlx > 0.5f) {
                    spanX = fminf(1.0f, fmaxf(0.12f, fabsf(q[1].globalX - q[0].globalX) / dlx));
                }
                if (dly > 0.5f) {
                    spanY = fminf(1.0f, fmaxf(0.12f, fabsf(q[2].globalY - q[0].globalY) / dly));
                }
            }

            DKGenieGPUVertex gv[4];
            for (int k = 0; k < 4; ++k) {
                float u = q[k].localX * invW;
                float v = q[k].localY * invH;
                float gx = q[k].globalX;
                float gy = q[k].globalY;
                if (isShadow) {
                    // Expand outward proportionally to local warped span so the elevation
                    // drop shadow tapers tightly along the pinched Genie funnel neck.
                    float sx = (u - 0.5f) * 2.0f;
                    float sy = (v - 0.5f) * 2.0f;
                    gx += sx * shadowPad * spanX;
                    gy += sy * shadowPad * spanY + shadowShiftY * spanY;
                    u += sx * uvPadX;
                    v += sy * uvPadY;
                }
                gv[k] = DKMakeGPUVert(gx, gy, u, v, winSize, canvas, alpha, shFlag);
            }

            outVerts[count++] = gv[0];
            outVerts[count++] = gv[1];
            outVerts[count++] = gv[2];
            outVerts[count++] = gv[1];
            outVerts[count++] = gv[3];
            outVerts[count++] = gv[2];
        }
    }
    return count;
}

- (void)renderTick {
    if (self.activeAnims.count == 0) {
        [self stopDisplayLoop];
        [self.overlayWindow orderOut:nil];
        return;
    }

    id<CAMetalDrawable> drawable = [self.metalLayer nextDrawable];
    if (!drawable) return;

    // Sample frame clock AFTER acquiring the drawable so any cold-window drawable wait never
    // causes Frame 1 to jump forward past Frame 0, and every animation in a batch shares exact t=0.
    double now = CACurrentMediaTime();
    NSMutableArray<DKGenieActiveAnim *> *toRemove = nil;
    NSMutableArray<DKGenieActiveAnim *> *newlyPresented = nil;

    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = drawable.texture;
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);

    id<MTLCommandBuffer> cb = [self.commandQueue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
    [enc setRenderPipelineState:self.pipelineState];
    [enc setFragmentSamplerState:self.samplerState atIndex:0];

    NSUInteger ringSlot = (self.vertexRing.count > 0) ? (self.vertexRingIndex % self.vertexRing.count) : 0;
    id<MTLBuffer> ringBuf = (self.vertexRing.count > 0) ? self.vertexRing[ringSlot] : nil;
    NSUInteger neededVerts = MAX((NSUInteger)131072, self.activeAnims.count * 12288);
    if (ringBuf && (ringBuf.length / sizeof(DKGenieGPUVertex)) < neededVerts && self.device) {
        id<MTLBuffer> grown = [self.device newBufferWithLength:(neededVerts * sizeof(DKGenieGPUVertex))
                                                       options:MTLResourceStorageModeShared];
        if (grown) {
            self.vertexRing[ringSlot] = grown;
            ringBuf = grown;
        }
    }
    self.vertexRingIndex = (self.vertexRingIndex + 1) % MAX((NSUInteger)1, self.vertexRing.count);
    NSUInteger ringCapVerts = ringBuf ? (ringBuf.length / sizeof(DKGenieGPUVertex)) : 0;
    DKGenieGPUVertex *ringPtr = ringBuf ? (DKGenieGPUVertex *)ringBuf.contents : NULL;
    NSUInteger ringCursor = 0;

    if (ringPtr && ringCapVerts > 0) {
        for (DKGenieActiveAnim *anim in self.activeAnims) {
            if (!anim.started) {
                anim.started = YES;
                anim.startTimeSec = now;
            }
            double raw = (now - anim.startTimeSec) / anim.durationSec;
            BOOL done = (raw >= 1.0);
            if (raw < 0.0) raw = 0.0;
            if (raw > 1.0) raw = 1.0;

            float progress = anim.minimizing ? (float)raw : (float)(1.0 - raw);
            if (anim.onProgress) {
                anim.onProgress(progress);
            }

            CGRect dstQ = anim.dstRectProvider();
            if (dstQ.size.width < 2.0 || dstQ.size.height < 2.0) {
                dstQ = CGRectMake(NSMidX(self.overlayQuartzRect) - 24.0,
                                  CGRectGetMaxY(self.overlayQuartzRect) - 56.0,
                                  48.0, 48.0);
            }

            DKMinimizeDirection dir = DKMinimizeDirectionForDockOrientation(anim.orientation, anim.srcRectQuartz, dstQ);
            DKWarpMesh mesh;
            BOOL ok = NO;
            if (anim.effect == DKMinimizeEffectScale) {
                ok = DKComputeScaleMesh(anim.srcRectQuartz, dstQ, progress, &mesh);
            } else if (anim.effect == DKMinimizeEffectSuck) {
                ok = DKComputeSuckMesh(anim.srcRectQuartz, dstQ, progress, &mesh);
            } else {
                ok = DKComputeGenieMesh(anim.srcRectQuartz, dstQ, dir, progress, &mesh);
            }

            if (ok && ringCursor < ringCapVerts) {
                // Pass 1: Soft floating macOS elevation drop shadow (fades gently into Dock)
                float shadowStrength = (1.0f - progress) * (1.0f - progress) * 0.44f;
                if (shadowStrength > 0.01f) {
                    float pad = 26.0f * (1.0f - 0.6f * progress);
                    float shiftY = 12.0f * (1.0f - progress);
                    NSUInteger sc = [DKGenieOverlayController emitTrianglesForMesh:&mesh
                                                                           srcRect:anim.srcRectQuartz
                                                                            canvas:self.overlayQuartzRect
                                                                             alpha:shadowStrength
                                                                          isShadow:YES
                                                                         shadowPad:pad
                                                                      shadowShiftY:shiftY
                                                                         outBuffer:(ringPtr + ringCursor)
                                                                          capacity:(ringCapVerts - ringCursor)];
                    if (sc > 0) {
                        [enc setFragmentTexture:anim.texture atIndex:0];
                        [enc setVertexBuffer:ringBuf offset:(ringCursor * sizeof(DKGenieGPUVertex)) atIndex:0];
                        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:sc];
                        ringCursor += sc;
                    }
                }

                // Pass 2: Crisp warped Retina window texture with seamless end-of-travel crossfade
                float alpha = 1.0f;
                if (anim.minimizing) {
                    float fadeStart = anim.fadeOutAtEnd ? 0.84f : 0.90f;
                    if (progress > fadeStart) {
                        float f = fminf(1.0f, fmaxf(0.0f, (progress - fadeStart) / (1.0f - fadeStart)));
                        alpha = 1.0f - (f * f * (3.0f - 2.0f * f));
                    }
                } else if (anim.fadeOutAtEnd && raw < 0.14) {
                    float f = (float)(raw / 0.14);
                    alpha = f * f * (3.0f - 2.0f * f);
                }
                if (ringCursor < ringCapVerts) {
                    NSUInteger vc = [DKGenieOverlayController emitTrianglesForMesh:&mesh
                                                                           srcRect:anim.srcRectQuartz
                                                                            canvas:self.overlayQuartzRect
                                                                             alpha:alpha
                                                                          isShadow:NO
                                                                         shadowPad:0.0f
                                                                      shadowShiftY:0.0f
                                                                         outBuffer:(ringPtr + ringCursor)
                                                                          capacity:(ringCapVerts - ringCursor)];
                    if (vc > 0) {
                        [enc setFragmentTexture:anim.texture atIndex:0];
                        [enc setVertexBuffer:ringBuf offset:(ringCursor * sizeof(DKGenieGPUVertex)) atIndex:0];
                        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:vc];
                        ringCursor += vc;
                    }
                }
            }

            if (!anim.firstFrameFired) {
                anim.firstFrameFired = YES;
                if (anim.onFirstFrame) {
                    if (!newlyPresented) newlyPresented = [NSMutableArray array];
                    [newlyPresented addObject:anim];
                }
            }

            if (done) {
                if (!anim.completionFired) {
                    anim.completionFired = YES;
                    anim.finishedAtSec = now;
                    if (anim.completion) {
                        anim.completion();
                    }
                }
                // For un-minimize, hold the settled frame for 24ms (2 vsyncs) so the real window
                // finishes ordering in underneath with zero blink before dismissing the overlay.
                double holdSec = anim.minimizing ? 0.0 : 0.024;
                if ((now - anim.finishedAtSec) >= holdSec) {
                    if (!toRemove) toRemove = [NSMutableArray array];
                    [toRemove addObject:anim];
                }
            }
        }
    }

    [enc endEncoding];
    [cb presentDrawable:drawable];
    if (newlyPresented.count > 0) {
        NSArray<DKGenieActiveAnim *> *cbs = [newlyPresented copy];
        [cb addScheduledHandler:^(id<MTLCommandBuffer> _Nonnull buf) {
            (void)buf;
            dispatch_async(dispatch_get_main_queue(), ^{
                for (DKGenieActiveAnim *a in cbs) {
                    if (a.onFirstFrame) {
                        void (^fn)(void) = a.onFirstFrame;
                        a.onFirstFrame = nil;
                        fn();
                    }
                }
            });
        }];
    }
    [cb commit];

    if (toRemove.count > 0) {
        for (DKGenieActiveAnim *a in toRemove) {
            [self.activeAnims removeObject:a];
        }
        if (self.activeAnims.count == 0) {
            [self stopDisplayLoop];
            [self.overlayWindow orderOut:nil];
        }
    }
}

#pragma mark - Offscreen Verification Helper

- (nullable NSImage *)renderDebugFrameWithWindowImage:(CGImageRef)windowImage
                                        srcRectQuartz:(CGRect)srcRectQuartz
                                        dstRectQuartz:(CGRect)dstRectQuartz
                                            direction:(DKMinimizeDirection)direction
                                               effect:(DKMinimizeEffect)effect
                                             progress:(float)progress
                                           canvasRect:(CGRect)canvasQuartz
                                                scale:(CGFloat)scale {
    if (!self.device || !self.pipelineState || !windowImage) return nil;
    id<MTLTexture> srcTex = [self textureFromCGImage:windowImage];
    if (!srcTex) return nil;

    NSUInteger pxW = (NSUInteger)MAX(1.0, round(canvasQuartz.size.width * scale));
    NSUInteger pxH = (NSUInteger)MAX(1.0, round(canvasQuartz.size.height * scale));
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:pxW
                                                                                 height:pxH
                                                                              mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModeShared;
    id<MTLTexture> outTex = [self.device newTextureWithDescriptor:td];
    if (!outTex) return nil;

    DKWarpMesh mesh;
    BOOL ok = NO;
    if (effect == DKMinimizeEffectScale) {
        ok = DKComputeScaleMesh(srcRectQuartz, dstRectQuartz, progress, &mesh);
    } else if (effect == DKMinimizeEffectSuck) {
        ok = DKComputeSuckMesh(srcRectQuartz, dstRectQuartz, progress, &mesh);
    } else {
        ok = DKComputeGenieMesh(srcRectQuartz, dstRectQuartz, direction, progress, &mesh);
    }
    if (!ok) return nil;

    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = outTex;
    rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.05, 0.08, 0.16, 1.0);

    id<MTLCommandBuffer> cb = [self.commandQueue commandBuffer];
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
    [enc setRenderPipelineState:self.pipelineState];
    [enc setFragmentSamplerState:self.samplerState atIndex:0];

    enum { kMaxGPUVerts = 16384 };
    id<MTLBuffer> tmpBuf = [self.device newBufferWithLength:(kMaxGPUVerts * sizeof(DKGenieGPUVertex))
                                                    options:MTLResourceStorageModeShared];
    if (tmpBuf) {
        DKGenieGPUVertex *ptr = (DKGenieGPUVertex *)tmpBuf.contents;
        NSUInteger cursor = 0;
        float shadowStrength = (1.0f - progress) * (1.0f - progress) * 0.44f;
        if (shadowStrength > 0.01f) {
            NSUInteger sc = [DKGenieOverlayController emitTrianglesForMesh:&mesh
                                                                   srcRect:srcRectQuartz
                                                                    canvas:canvasQuartz
                                                                     alpha:shadowStrength
                                                                  isShadow:YES
                                                                 shadowPad:(26.0f * (1.0f - 0.6f * progress))
                                                              shadowShiftY:(12.0f * (1.0f - progress))
                                                                 outBuffer:(ptr + cursor)
                                                                  capacity:(kMaxGPUVerts - cursor)];
            if (sc > 0) {
                [enc setFragmentTexture:srcTex atIndex:0];
                [enc setVertexBuffer:tmpBuf offset:(cursor * sizeof(DKGenieGPUVertex)) atIndex:0];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:sc];
                cursor += sc;
            }
        }
        NSUInteger vc = [DKGenieOverlayController emitTrianglesForMesh:&mesh
                                                               srcRect:srcRectQuartz
                                                                canvas:canvasQuartz
                                                                 alpha:1.0f
                                                              isShadow:NO
                                                             shadowPad:0.0f
                                                          shadowShiftY:0.0f
                                                             outBuffer:(ptr + cursor)
                                                              capacity:(kMaxGPUVerts - cursor)];
        if (vc > 0) {
            [enc setFragmentTexture:srcTex atIndex:0];
            [enc setVertexBuffer:tmpBuf offset:(cursor * sizeof(DKGenieGPUVertex)) atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:vc];
        }
    }
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];

    size_t bpr = pxW * 4;
    void *pixels = malloc(bpr * pxH);
    if (!pixels) return nil;
    [outTex getBytes:pixels bytesPerRow:bpr fromRegion:MTLRegionMake2D(0, 0, pxW, pxH) mipmapLevel:0];

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, pxW, pxH, 8, bpr, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    CGImageRef cg = ctx ? CGBitmapContextCreateImage(ctx) : NULL;
    if (ctx) CGContextRelease(ctx);
    free(pixels);

    if (!cg) return nil;
    NSImage *img = [[NSImage alloc] initWithCGImage:cg size:canvasQuartz.size];
    CGImageRelease(cg);
    return img;
}

@end
