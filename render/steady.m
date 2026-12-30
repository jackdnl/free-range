// Takes the simmer out of a shot of finished negatives: every frame is averaged with its neighbours, each
// carried onto it along the motion between the two (Vision's optical flow), wherever they show the same thing.
//   clang -O3 -fobjc-arc steady.m -o steady -framework Foundation -framework Vision -framework CoreVideo -framework Accelerate -lz
//   steady IN OUT SHOT_FROM SHOT_TO [from to] [reach=2] [level=9] [grain=16] [MASKS]
// IN and OUT are folders of fN.exr. MASKS holds the tracer's fN_normal.exr: inside a cloud its normals are half as long as
// on anything solid, and with them only the clouds are touched. SHOT_FROM..SHOT_TO bound the shot (a cut is never crossed); from..to picks frames in it.
// reach: neighbours on each side. level: how far apart, in display levels, two patches may be and still count as the same.
// grain: the same for a single pixel, so that crumbs and sparks stay what they are.
#import <Accelerate/Accelerate.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <Vision/Vision.h>
#import <zlib.h>

static void die(NSString *why) { fprintf(stderr, "steady: %s\n", why.UTF8String); exit(1); }

@interface Frame : NSObject {
  @public
    int w, h, channels, rows;
    NSData *file;
    size_t table;               // where the chunk offsets start
    float *px[4];               // planes in file order: A B G R
    float *look;                // display levels of R G B, interleaved by 3, for telling things apart
    float *soft;                // the same luma, averaged over a small patch
    float *cloud;               // 1 in a cloud, 0 on solid things
    CVPixelBufferRef view;      // 8-bit picture for the flow
}
@end
@implementation Frame
- (void)dealloc { for (int c = 0; c < 4; c++) free(px[c]); free(look); free(soft); free(cloud); if (view) CVPixelBufferRelease(view); }
@end

static uint32_t u32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t u64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }

// Roughly what the print makes of scene light, in 0..255.
static inline float shown(float x) {
    x = fmaxf(x, 0.f);
    float t = (x * (2.51f * x + .03f)) / (x * (2.43f * x + .59f) + .14f);
    return 255.f * powf(fminf(t, 1.f), 1.f / 2.2f);
}

static void box3(float *a, int w, int h, int r) {
    float *t = malloc(sizeof(float) * w * h);
    dispatch_apply(h, DISPATCH_APPLY_AUTO, ^(size_t y) {
        for (int x = 0; x < w; x++) { float s = 0; int n = 0; for (int k = -r; k <= r; k++) if (x + k >= 0 && x + k < w) { s += a[y * w + x + k]; n++; } t[y * w + x] = s / n; }
    });
    dispatch_apply(h, DISPATCH_APPLY_AUTO, ^(size_t y) {
        for (int x = 0; x < w; x++) { float s = 0; int n = 0; for (int k = -r; k <= r; k++) if ((int)y + k >= 0 && (int)y + k < h) { s += t[(y + k) * w + x]; n++; } a[y * w + x] = s / n; }
    });
    free(t);
}

static Frame *decode(NSString *path) {
    Frame *f = [Frame new];
    f->file = [NSData dataWithContentsOfFile:path];
    if (!f->file) die([@"cannot read " stringByAppendingString:path]);
    const uint8_t *b = f->file.bytes, *p = b + 8;
    int comp = -1, x0 = 0, y0 = 0, x1 = -1, y1 = -1;
    while (*p) {
        const char *name = (const char *)p; p += strlen(name) + 1;
        p += strlen((const char *)p) + 1;
        uint32_t size = u32(p); p += 4;
        if (!strcmp(name, "compression")) comp = p[0];
        else if (!strcmp(name, "dataWindow")) { x0 = (int)u32(p); y0 = (int)u32(p + 4); x1 = (int)u32(p + 8); y1 = (int)u32(p + 12); }
        else if (!strcmp(name, "channels")) { const uint8_t *q = p; while (*q) { q += strlen((const char *)q) + 1; if (u32(q) != 1) die(@"only half floats"); q += 16; f->channels++; } }
        p += size;
    }
    p++;
    if (comp != 3 || f->channels != 4) die(@"expected four half channels, ZIP");
    f->table = p - b; f->w = x1 - x0 + 1; f->h = y1 - y0 + 1; f->rows = (f->h + 15) / 16;
    int w = f->w, h = f->h;
    for (int c = 0; c < 4; c++) f->px[c] = malloc(sizeof(float) * w * h);
    const uint8_t *table = p;
    dispatch_apply(f->rows, DISPATCH_APPLY_AUTO, ^(size_t k) {
        const uint8_t *at = b + u64(table + 8 * k);
        int y = (int)u32(at) - y0, n = MIN(16, h - y); uint32_t size = u32(at + 4); at += 8;
        uLongf raw = (uLongf)n * w * 8; uint8_t *a = malloc(raw), *o = malloc(raw);
        if (size == raw) memcpy(o, at, raw);
        else {
            uLongf got = raw;
            if (uncompress(a, &got, at, size) != Z_OK || got != raw) die(@"broken chunk");
            for (uLongf i = 1; i < raw; i++) a[i] = (uint8_t)(a[i - 1] + a[i] - 128);
            uLongf half = (raw + 1) / 2;
            for (uLongf i = 0; i < raw; i++) o[i] = (i & 1) ? a[half + i / 2] : a[i / 2];
        }
        for (int r = 0; r < n; r++) for (int c = 0; c < 4; c++) {
            const __fp16 *s = (const __fp16 *)(o + ((size_t)r * 4 + c) * w * 2); float *d = f->px[c] + (size_t)(y + r) * w;
            for (int x = 0; x < w; x++) d[x] = s[x];
        }
        free(a); free(o);
    });
    return f;
}

static Frame *load(NSString *path, NSString *mask) {
    Frame *f = decode(path);
    int w = f->w, h = f->h;
    if (mask) {
        Frame *m = decode(mask);
        if (m->w != w || m->h != h) die(@"the mask has another size than the picture");
        for (int c = 1; c < 4; c++) box3(m->px[c], w, h, 1);
        float *cloud = f->cloud = malloc(sizeof(float) * w * h);
        dispatch_apply(h, DISPATCH_APPLY_AUTO, ^(size_t y) {
            for (int x = 0; x < w; x++) {
                size_t i = y * w + x; float a = m->px[1][i], b = m->px[2][i], c = m->px[3][i];
                float t = fminf(fmaxf((sqrtf(a * a + b * b + c * c) - .55f) / .3f, 0.f), 1.f);
                cloud[i] = 1.f - t * t * (3.f - 2.f * t);
            }
        });
        box3(cloud, w, h, 2);
    }
    f->look = malloc(sizeof(float) * w * h * 3); f->soft = malloc(sizeof(float) * w * h);
    NSDictionary *opt = @{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{} };
    CVPixelBufferCreate(NULL, w, h, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)opt, &f->view);
    CVPixelBufferLockBaseAddress(f->view, 0);
    uint8_t *v = CVPixelBufferGetBaseAddress(f->view); size_t stride = CVPixelBufferGetBytesPerRow(f->view);
    dispatch_apply(h, DISPATCH_APPLY_AUTO, ^(size_t y) {
        for (int x = 0; x < w; x++) {
            size_t i = y * w + x; float r = shown(f->px[3][i]), g = shown(f->px[2][i]), bl = shown(f->px[1][i]);
            f->look[3 * i] = r; f->look[3 * i + 1] = g; f->look[3 * i + 2] = bl; f->soft[i] = .3f * r + .6f * g + .1f * bl;
            uint8_t *q = v + y * stride + 4 * x; q[0] = bl + .5f; q[1] = g + .5f; q[2] = r + .5f; q[3] = 255;
        }
    });
    CVPixelBufferUnlockBaseAddress(f->view, 0);
    box3(f->soft, w, h, MAX(2, w / 480));
    return f;
}

static void save(Frame *f, float *const *px, NSString *path) {
    int w = f->w, h = f->h; const uint8_t *b = f->file.bytes;
    NSMutableArray *chunks = [NSMutableArray array];
    for (int k = 0; k < f->rows; k++) [chunks addObject:[NSNull null]];
    dispatch_queue_t gate = dispatch_queue_create("gate", NULL);
    dispatch_apply(f->rows, DISPATCH_APPLY_AUTO, ^(size_t k) {
        int y = (int)k * 16, n = MIN(16, h - y); uLongf raw = (uLongf)n * w * 8;
        uint8_t *o = malloc(raw), *a = malloc(raw);
        for (int r = 0; r < n; r++) for (int c = 0; c < 4; c++) {
            __fp16 *d = (__fp16 *)(o + ((size_t)r * 4 + c) * w * 2); const float *s = px[c] + (size_t)(y + r) * w;
            for (int x = 0; x < w; x++) d[x] = (__fp16)fminf(s[x], 65504.f);
        }
        uLongf half = (raw + 1) / 2;
        for (uLongf i = 0; i < raw; i++) { if (i & 1) a[half + i / 2] = o[i]; else a[i / 2] = o[i]; }
        for (uLongf i = raw - 1; i > 0; i--) a[i] = (uint8_t)(a[i] - a[i - 1] + 128);
        uLongf size = compressBound(raw); NSMutableData *out = [NSMutableData dataWithLength:8 + size];
        uint8_t *q = out.mutableBytes;
        if (compress2(q + 8, &size, a, raw, 4) != Z_OK) die(@"cannot pack a chunk");
        if (size >= raw) { memcpy(q + 8, o, raw); size = raw; }
        uint32_t yy = (uint32_t)y, ss = (uint32_t)size; memcpy(q, &yy, 4); memcpy(q + 4, &ss, 4); out.length = 8 + size;
        free(o); free(a);
        dispatch_sync(gate, ^{ chunks[k] = out; });
    });
    NSMutableData *file = [NSMutableData dataWithBytes:b length:f->table];
    uint64_t at = f->table + 8ull * f->rows;
    for (NSData *c in chunks) { [file appendBytes:&at length:8]; at += c.length; }
    for (NSData *c in chunks) [file appendData:c];
    if (![file writeToFile:path atomically:YES]) die([@"cannot write " stringByAppendingString:path]);
}

// Where every pixel of `a` is in `b`, in pixels, x then y.
static float *flow(Frame *a, Frame *b) {
    VNGenerateOpticalFlowRequest *want = [[VNGenerateOpticalFlowRequest alloc] initWithTargetedCVPixelBuffer:b->view options:@{}];
    want.computationAccuracy = VNGenerateOpticalFlowRequestComputationAccuracyVeryHigh;
    want.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float;
    NSError *bad = nil;
    VNImageRequestHandler *go = [[VNImageRequestHandler alloc] initWithCVPixelBuffer:a->view options:@{}];
    if (![go performRequests:@[ want ] error:&bad]) die(bad.localizedDescription);
    CVPixelBufferRef got = ((VNPixelBufferObservation *)want.results.firstObject).pixelBuffer;
    int w = a->w, h = a->h, gw = (int)CVPixelBufferGetWidth(got), gh = (int)CVPixelBufferGetHeight(got);
    float *out = malloc(sizeof(float) * 2 * w * h);
    CVPixelBufferLockBaseAddress(got, kCVPixelBufferLock_ReadOnly);
    const uint8_t *base = CVPixelBufferGetBaseAddress(got); size_t stride = CVPixelBufferGetBytesPerRow(got);
    if (gw != w || gh != h) die(@"the flow has another size than the picture");
    for (int y = 0; y < h; y++) memcpy(out + (size_t)y * w * 2, base + y * stride, sizeof(float) * 2 * w);
    CVPixelBufferUnlockBaseAddress(got, kCVPixelBufferLock_ReadOnly);
    return out;
}

static inline void cubic(float t, float *k) {
    float t2 = t * t, t3 = t2 * t;
    k[0] = -.5f * t + t2 - .5f * t3; k[1] = 1.f - 2.5f * t2 + 1.5f * t3; k[2] = .5f * t + 2.f * t2 - 1.5f * t3; k[3] = -.5f * t2 + .5f * t3;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc < 5) die(@"steady IN OUT SHOT_FROM SHOT_TO [from to] [reach] [level] [grain] [MASKS]");
    NSString *in = @(argv[1]), *out = @(argv[2]);
    int lo = atoi(argv[3]), hi = atoi(argv[4]), from = argc > 6 ? atoi(argv[5]) : lo, to = argc > 6 ? atoi(argv[6]) : hi;
    int reach = argc > 7 ? atoi(argv[7]) : 2; float level = argc > 8 ? atof(argv[8]) : 9.f, grain = argc > 9 ? atof(argv[9]) : 16.f;
    NSString *masks = argc > 10 ? @(argv[10]) : nil;
    [NSFileManager.defaultManager createDirectoryAtPath:out withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableDictionary<NSNumber *, Frame *> *all = [NSMutableDictionary dictionary];
    for (int f = from; f <= to; f++) @autoreleasepool {
        NSDate *t0 = [NSDate date];
        for (int k = MAX(lo, f - reach); k <= MIN(hi, f + reach); k++) if (!all[@(k)]) all[@(k)] = load([NSString stringWithFormat:@"%@/f%d.exr", in, k], masks ? [NSString stringWithFormat:@"%@/f%d_normal.exr", masks, k] : nil);
        for (NSNumber *k in all.allKeys) if (k.intValue < f - reach) [all removeObjectForKey:k];
        Frame *me = all[@(f)]; int w = me->w, h = me->h; size_t n = (size_t)w * h;
        float *planes[4], **sum = planes, *weight = malloc(sizeof(float) * n);
        for (int c = 0; c < 4; c++) { sum[c] = malloc(sizeof(float) * n); memcpy(sum[c], me->px[c], sizeof(float) * n); }
        for (size_t i = 0; i < n; i++) weight[i] = 1.f;
        for (int k = MAX(lo, f - reach); k <= MIN(hi, f + reach); k++) {
            if (k == f) continue;
            Frame *it = all[@(k)]; float *go = flow(me, it);
            dispatch_apply(h, DISPATCH_APPLY_AUTO, ^(size_t y) {
                for (int x = 0; x < w; x++) {
                    size_t i = y * w + x; float fx = x + go[2 * i], fy = y + go[2 * i + 1];
                    if (me->cloud && me->cloud[i] < .004f) continue;
                    if (!(fx >= 1.f && fy >= 1.f && fx < w - 2 && fy < h - 2)) continue;
                    int ix = (int)fx, iy = (int)fy; float kx[4], ky[4]; cubic(fx - ix, kx); cubic(fy - iy, ky);
                    float v[4] = {0}, tl[3] = {0}, patch = 0, u = fx - ix, q = fy - iy;
                    for (int b = 0; b < 4; b++) { size_t row = (size_t)(iy + b - 1) * w + ix - 1;
                        for (int a = 0; a < 4; a++) { float m = kx[a] * ky[b]; for (int c = 0; c < 4; c++) v[c] += m * it->px[c][row + a]; } }
                    size_t p00 = (size_t)iy * w + ix; const float bl[4] = {(1 - u) * (1 - q), u * (1 - q), (1 - u) * q, u * q}; const size_t at[4] = {p00, p00 + 1, p00 + w, p00 + w + 1};
                    for (int a = 0; a < 4; a++) { patch += bl[a] * it->soft[at[a]]; for (int c = 0; c < 3; c++) tl[c] += bl[a] * it->look[3 * at[a] + c]; }
                    float d1 = fabsf(patch - me->soft[i]) / level, d2 = 0;
                    for (int c = 0; c < 3; c++) d2 = fmaxf(d2, fabsf(tl[c] - me->look[3 * i + c]) / grain);
                    float m = expf(-d1 * d1 - d2 * d2);
                    if (it->cloud) { float s = 0; for (int a = 0; a < 4; a++) s += bl[a] * it->cloud[at[a]]; m *= s; }
                    if (m < .01f) continue;
                    for (int c = 0; c < 4; c++) sum[c][i] += m * fmaxf(v[c], 0.f);
                    weight[i] += m;
                }
            });
            free(go);
        }
        double mean = 0; for (size_t i = 0; i < n; i++) mean += weight[i];
        for (int c = 0; c < 4; c++) { float *s = sum[c]; const float *was = me->px[c]; for (size_t i = 0; i < n; i++) { float v = s[i] / weight[i]; s[i] = me->cloud ? was[i] + (v - was[i]) * me->cloud[i] : v; } }
        save(me, sum, [NSString stringWithFormat:@"%@/f%d.exr", out, f]);
        for (int c = 0; c < 4; c++) free(sum[c]);
        free(weight);
        printf("f%d  frames averaged %.2f  %.1fs\n", f, mean / n, -t0.timeIntervalSinceNow); fflush(stdout);
    }
} return 0; }
