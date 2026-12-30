// flour: bakes a flour cloud, and the flame that eats it, on the GPU.
//   flour <job.json> <out dir> [--peek-only]
// Writes one volume per film frame (header + RGBA16F, x fastest) and a quick look picture beside it.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <simd/simd.h>

typedef struct { vector_float4 org; vector_uint4 n; vector_float4 step, heavy, stir, burn, cool, fuel; vector_uint4 count; } Uni;
typedef struct { vector_float4 a, b, vel, misc; } Source;
typedef struct { vector_float4 a, b, vel; } Solid;
typedef struct { vector_float4 a, b, org; vector_uint4 n; vector_float4 d, e, f; } Look;
typedef struct { vector_float4 from, to, size, off; } Move;
typedef struct { vector_float4 p, v, life; } Grain;
typedef struct { vector_float4 lo, hi, size, how, born; } GrainUni;
typedef struct { char magic[8]; uint32_t nx, ny, nz, spare; float org[3], cell; } StateHead;
typedef struct { vector_float4 sun, ext; vector_uint4 n; } Peek;
typedef struct { char magic[8]; uint32_t nx, ny, nz, frame; float lo[3], cell, peak[4], time, spare[3]; } Head;

static id<MTLDevice> dev; static id<MTLCommandQueue> queue; static NSMutableDictionary<NSString *, id<MTLComputePipelineState>> *pso;
static void die(NSString *s) { fprintf(stderr, "flour: %s\n", s.UTF8String); exit(1); }
static float num(NSDictionary *d, NSString *k, float def) { id v = d[k]; return v ? [v floatValue] : def; }
static vector_float3 vec(NSArray *a, vector_float3 def) { return a.count >= 3 ? (vector_float3){[a[0] floatValue], [a[1] floatValue], [a[2] floatValue]} : def; }
static id<MTLTexture> vol(uint32_t x, uint32_t y, uint32_t z, MTLPixelFormat f) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor new];
    d.textureType = MTLTextureType3D; d.width = x; d.height = y; d.depth = z; d.pixelFormat = f;
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; d.storageMode = MTLStorageModePrivate;
    id<MTLTexture> t = [dev newTextureWithDescriptor:d];
    if (!t) die(@"no memory for a volume");
    return t;
}
static float curve(NSArray *keys, float t, float def) {           // [[t, v], ...], linear
    if (!keys.count) return def;
    if (t <= [keys[0][0] floatValue]) return [keys[0][1] floatValue];
    for (NSUInteger i = 1; i < keys.count; ++i) {
        float a = [keys[i-1][0] floatValue], b = [keys[i][0] floatValue];
        if (t <= b) { float u = (t - a) / fmaxf(b - a, 1e-9f); return [keys[i-1][1] floatValue] * (1 - u) + [keys[i][1] floatValue] * u; }
    }
    return [keys.lastObject[1] floatValue];
}
static vector_float3 path(NSArray *keys, float t, vector_float3 def, vector_float3 *vel) { // [[t, x, y, z], ...]
    if (vel) *vel = 0;
    if (!keys.count) return def;
    vector_float3 p0 = vec([keys[0] subarrayWithRange:NSMakeRange(1, 3)], 0);
    if (t <= [keys[0][0] floatValue]) return p0;
    for (NSUInteger i = 1; i < keys.count; ++i) {
        float a = [keys[i-1][0] floatValue], b = [keys[i][0] floatValue];
        vector_float3 p = vec([keys[i-1] subarrayWithRange:NSMakeRange(1, 3)], 0), q = vec([keys[i] subarrayWithRange:NSMakeRange(1, 3)], 0);
        if (t <= b) { float u = (t - a) / fmaxf(b - a, 1e-9f); if (vel) *vel = (q - p) / fmaxf(b - a, 1e-9f); return p + (q - p) * u; }
    }
    return vec([keys.lastObject subarrayWithRange:NSMakeRange(1, 3)], 0);
}

typedef struct { uint32_t x, y, z; } N3;
static id<MTLTexture> V[4], S[4], D[4], wgt[8], P[8], B[8], R[8]; static N3 ln[8]; static int levels;
static void run(id<MTLComputeCommandEncoder> e, NSString *name, N3 n, NSArray *tex) {
    id<MTLComputePipelineState> p = pso[name];
    if (!p) die([@"missing kernel " stringByAppendingString:name]);
    [e setComputePipelineState:p];
    for (NSUInteger i = 0; i < tex.count; ++i) [e setTexture:tex[i] atIndex:i];
    NSUInteger w = p.threadExecutionWidth, h = MIN(p.maxTotalThreadsPerThreadgroup / w, 8);
    [e dispatchThreads:MTLSizeMake(n.x, n.y, n.z) threadsPerThreadgroup:MTLSizeMake(MIN(w, n.x), MIN(h, n.y), 1)];
}

static void sweep(id<MTLComputeCommandEncoder> e, int l, int times) {
    vector_uint4 m = {ln[l].x, ln[l].y, ln[l].z, 0}; float om = 1;
    [e setBytes:&m length:16 atIndex:0]; [e setBytes:&om length:4 atIndex:2];
    for (int k = 0; k < times * 2; ++k) { uint32_t c = k & 1; [e setBytes:&c length:4 atIndex:1]; run(e, @"smooth", (N3){(ln[l].x + 1) / 2, ln[l].y, ln[l].z}, @[P[l], B[l], wgt[l]]); }
}

// Whole textures to and from a file, for handing the state of one simulation to the next.
static void dump(id<MTLTexture> t, FILE *w) {
    size_t row = t.width * 8, slice = row * t.height; id<MTLBuffer> b = [dev newBufferWithLength:slice * t.depth options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(t.width, t.height, t.depth) toBuffer:b destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:slice];
    [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; if (fwrite(b.contents, 1, b.length, w) != b.length) die(@"disk full");
}
static id<MTLTexture> undump(uint32_t x, uint32_t y, uint32_t z, FILE *r) {
    id<MTLTexture> t = vol(x, y, z, MTLPixelFormatRGBA16Float); size_t row = (size_t)x * 8, slice = row * y; id<MTLBuffer> b = [dev newBufferWithLength:slice * z options:MTLResourceStorageModeShared];
    if (fread(b.contents, 1, b.length, r) != b.length) die(@"short state file");
    id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:slice sourceSize:MTLSizeMake(x, y, z) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
    [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; return t;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc < 3) die(@"flour <job.json> <out dir>");
    NSString *out = @(argv[2]); BOOL peekOnly = NO; int only = -1;
    for (int i = 3; i < argc; ++i) { if (!strcmp(argv[i], "--peek-only")) peekOnly = YES; if (!strcmp(argv[i], "--frames")) only = atoi(argv[++i]); }
    NSError *err = nil;
    NSDictionary *job = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:NSJSONReadingJSON5Allowed error:&err];
    if (!job) die([NSString stringWithFormat:@"job: %@", err.localizedDescription]);
    [NSFileManager.defaultManager createDirectoryAtPath:out withIntermediateDirectories:YES attributes:nil error:nil];
    dev = MTLCreateSystemDefaultDevice(); queue = [dev newCommandQueue];
    NSString *here = [@(argv[0]) stringByDeletingLastPathComponent];
    NSString *msl = [NSString stringWithContentsOfFile:[here stringByAppendingPathComponent:@"flour.metal"] encoding:NSUTF8StringEncoding error:&err];
    MTLCompileOptions *co = [MTLCompileOptions new]; co.mathMode = MTLMathModeFast;
    id<MTLLibrary> lib = [dev newLibraryWithSource:msl options:co error:&err];
    if (!lib) die(err.localizedDescription);
    pso = [NSMutableDictionary new];
    for (NSString *k in lib.functionNames) { pso[k] = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:k] error:&err]; if (!pso[k]) die(err.localizedDescription); }

    NSArray *cells = job[@"cells"]; N3 n = {[cells[0] unsignedIntValue], [cells[1] unsignedIntValue], [cells[2] unsignedIntValue]};
    float h = num(job, @"cell", 0.002f); vector_float3 org = vec(job[@"origin"], 0);
    N3 f = {n.x + 1, n.y + 1, n.z + 1};
    int frames = num(job, @"frames", 48); if (only > 0) frames = MIN(frames, only);
    int preroll = num(job, @"preroll", 0);
    float fps = num(job, @"fps", 24), cfl = num(job, @"cfl", 2.0f), maxDt = num(job, @"max_dt", 0.004f);
    int cycles = num(job, @"cycles", 2), every = MAX(1, (int)num(job, @"every", 1));

    NSDictionary *det = job[@"detail"] ?: @{}, *gd = job[@"grains"]; float detail = num(det, @"depth", 0), period = num(det, @"period", 0.16f);
    int ngrain = gd ? (int)num(gd, @"count", 60000) : 0; id<MTLBuffer> gbuf = [dev newBufferWithLength:sizeof(Grain) * MAX(ngrain, 1) options:MTLResourceStorageModeShared]; memset(gbuf.contents, 0, gbuf.length);
    long gen[2] = {-1, -1};
    MTLTextureDescriptor *bd = [MTLTextureDescriptor new]; bd.textureType = MTLTextureType3D; bd.width = n.x / 2; bd.height = n.y / 2; bd.depth = n.z / 2; bd.pixelFormat = MTLPixelFormatR16Float;
    bd.mipmapLevelCount = 6; bd.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; bd.storageMode = MTLStorageModePrivate; id<MTLTexture> soft = [dev newTextureWithDescriptor:bd];
    id<MTLTexture> C = vol(n.x, n.y, n.z, MTLPixelFormatRGBA16Float), L = vol(n.x / 2, n.y / 2, n.z / 2, MTLPixelFormatR16Float);
    for (int i = 0; i < 4; ++i) { V[i] = vol(f.x, f.y, f.z, MTLPixelFormatRGBA16Float); S[i] = vol(n.x, n.y, n.z, MTLPixelFormatRGBA16Float); D[i] = detail > 0 ? vol(n.x, n.y, n.z, MTLPixelFormatRGBA16Float) : V[i]; }
    levels = 0;
    for (N3 m = n; levels < 7; m = (N3){m.x / 2, m.y / 2, m.z / 2}) {
        ln[levels] = m; wgt[levels] = vol(m.x + 1, m.y + 1, m.z + 1, MTLPixelFormatRGBA16Float);
        P[levels] = vol(m.x, m.y, m.z, MTLPixelFormatR32Float); B[levels] = vol(m.x, m.y, m.z, MTLPixelFormatR32Float); R[levels] = vol(m.x, m.y, m.z, MTLPixelFormatR32Float);
        ++levels;
        if ((m.x | m.y | m.z) & 1 || MIN(m.x, MIN(m.y, m.z)) <= 4) break;
    }
    fprintf(stderr, "flour: %ux%ux%u = %.1fM cells at %.2f mm, %d levels, %.1f GB\n", n.x, n.y, n.z, n.x * 1e-6 * n.y * n.z, h * 1000, levels, dev.currentAllocatedSize / 1e9);

    NSDictionary *air = job[@"air"] ?: @{}, *fire = job[@"fire"] ?: @{}, *look = job[@"look"] ?: @{};
    NSArray *solids = job[@"solids"] ?: @[], *sources = job[@"sources"] ?: @[];
    uint32_t open = (uint32_t)num(job, @"open", 0x3f);
    id<MTLBuffer> fast = [dev newBufferWithLength:64 options:MTLResourceStorageModeShared];
    double t = num(job, @"start", 0);
    float vmax = num(job, @"first_speed", 2.0f);
    dispatch_queue_t io = dispatch_queue_create("io", DISPATCH_QUEUE_CONCURRENT); dispatch_semaphore_t room = dispatch_semaphore_create(4); dispatch_group_t grp = dispatch_group_create();

    { id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
      for (int i = 0; i < 4; ++i) { run(e, @"clear3", f, @[V[i]]); run(e, @"clear3", n, @[S[i]]); if (detail > 0) run(e, @"clear3", n, @[D[i]]); }
      for (int l = 0; l < levels; ++l) run(e, @"clear3", ln[l], @[P[l]]);
      [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; }

    if (job[@"init"]) {
        FILE *r = fopen([job[@"init"] fileSystemRepresentation], "rb"); StateHead sh; if (!r || fread(&sh, sizeof sh, 1, r) != 1 || memcmp(sh.magic, "FLSTATE", 7)) die(@"cannot read the state");
        id<MTLTexture> ov = undump(sh.nx + 1, sh.ny + 1, sh.nz + 1, r), os = undump(sh.nx, sh.ny, sh.nz, r); fclose(r);
        id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        Move mv = { {sh.org[0], sh.org[1], sh.org[2], sh.cell}, {org.x, org.y, org.z, h}, {sh.nx + 1, sh.ny + 1, sh.nz + 1, 0}, {0, 0, 0, 1} };
        [e setBytes:&mv length:sizeof mv atIndex:0]; run(e, @"resample", f, @[ov, V[0]]);
        mv.size = (vector_float4){sh.nx, sh.ny, sh.nz, 0}; mv.off.w = 0; [e setBytes:&mv length:sizeof mv atIndex:0]; run(e, @"resample", n, @[os, S[0]]);
        [e endEncoding]; [cb commit]; [cb waitUntilCompleted]; fprintf(stderr, "flour: started from %s\n", [job[@"init"] UTF8String]);
    }
    double wall = CFAbsoluteTimeGetCurrent();
    for (int fr = -preroll; fr < frames; ++fr) { @autoreleasepool {
        float slow = curve(job[@"slow"], fr, num(job, @"slowmo", 1));
        double frameDt = 1.0 / (fps * slow), left = frameDt; int steps = 0;
        if (fr == -preroll) left = 0;                         // the first frame shows the start
        while (left > 1e-9) { @autoreleasepool {
            float dt = fminf(fminf(cfl * h / fmaxf(vmax, 0.05f), maxDt), (float)left);
            if (left - dt < 0.25 * dt) dt = left;
            left -= dt;
            Source src[24]; int ns = 0; Solid sol[48]; int nq = 0; BOOL moving = NO;
            for (NSDictionary *d in sources) {
                if (t < num(d, @"t0", -1e9) || t > num(d, @"t1", 1e9) || ns >= 24) continue;
                vector_float3 v0, p = path(d[@"path"], t, vec(d[@"at"], 0), &v0), q = p + vec(d[@"span"], 0), v = vec(d[@"vel"], 0) + v0;
                float fade = 1; if (d[@"ramp"]) fade = fminf(1, fminf((t - num(d, @"t0", -1e9)) / num(d, @"ramp", 1), (num(d, @"t1", 1e9) - t) / num(d, @"ramp", 1)));
                NSString *kind = d[@"kind"] ?: @"flour";
                src[ns] = (Source){ {p.x, p.y, p.z, num(d, @"radius", 0.02f)}, {q.x, q.y, q.z, [kind isEqual:@"heat"] ? 1 : [kind isEqual:@"push"] ? 2 : 0},
                    {v.x, v.y, v.z, num(d, @"grip", 200) * fade}, {num(d, @"amount", 1) * fade, num(d, @"ragged", 0.3f), num(d, @"seed", 1), num(d, @"soft", 0.35f)} }; ++ns;
            }
            for (NSDictionary *d in solids) {
                if (nq >= 48) break;
                vector_float3 v, p = path(d[@"path"], t, vec(d[@"at"], 0), &v), s = vec(d[@"size"], 0.01f);
                if (d[@"path"]) moving = YES;
                NSString *kind = d[@"kind"] ?: @"box";
                sol[nq++] = (Solid){ {p.x, p.y, p.z, [kind isEqual:@"egg"] ? 1 : [kind isEqual:@"cylinder"] ? 2 : 0}, {s.x, s.y, s.z, num(d, @"yaw", 0)}, {v.x, v.y, v.z, 0} };
            }
            Uni u = { {org.x, org.y, org.z, h}, {n.x, n.y, n.z, 0}, {dt, (float)t, num(job, @"max_speed", 60), steps},
                {num(air, @"gravity", 9.81f), num(air, @"load", 1.6f), num(air, @"lift", 0), num(air, @"settle", 0)},
                {num(air, @"confine", 0), num(air, @"drag", 0.1f), num(air, @"wall", 0), num(air, @"stir", 0)},
                {num(fire, @"rate", 0), num(fire, @"heat", 3), num(fire, @"expand", 6), num(fire, @"ignite", 0.2f)},
                {num(fire, @"radiate", 2), num(fire, @"cool", 0.2f), num(fire, @"conduct", 6e-4f), num(fire, @"soot", 0.5f)},
                {num(fire, @"air", 1.5f), num(fire, @"burnout", 0), num(air, @"fade", 0), num(fire, @"soot_fade", 0)}, {ns, nq, open, 0} };
            id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            #define U [e setBytes:&u length:sizeof u atIndex:0]
            #define SRC(i) [e setBytes:src length:sizeof(Source) * MAX(ns, 1) atIndex:i]
            #define SOL(i) [e setBytes:sol length:sizeof(Solid) * MAX(nq, 1) atIndex:i]
            static BOOL built = NO;
            if (!built || moving) {
                U; SOL(1); run(e, @"weights", f, @[wgt[0]]);
                for (int l = 1; l < levels; ++l) { vector_uint4 m = {ln[l-1].x, ln[l-1].y, ln[l-1].z, 0}; [e setBytes:&m length:16 atIndex:0]; run(e, @"weights_down", (N3){ln[l].x + 1, ln[l].y + 1, ln[l].z + 1}, @[wgt[l-1], wgt[l]]); }
                built = YES;
            }
            float fwd = 1, back = -1;
            U; [e setBytes:&fwd length:4 atIndex:1]; run(e, @"advect_sca", n, @[V[0], S[0], S[1]]);
            [e setBytes:&back length:4 atIndex:1]; run(e, @"advect_sca", n, @[V[0], S[1], S[2]]);
            run(e, @"correct_sca", n, @[V[0], S[0], S[1], S[2], S[3]]);
            [e setBytes:&fwd length:4 atIndex:1]; run(e, @"advect_vel", f, @[V[0], V[0], V[1]]);
            [e setBytes:&back length:4 atIndex:1]; run(e, @"advect_vel", f, @[V[0], V[1], V[2]]);
            run(e, @"correct_vel", f, @[V[0], V[1], V[2], V[3]]);
            if (detail > 0) for (int k = 0; k < 2; ++k) {          // two sets, reset in turns
                long now = (long)floor(t / period + 0.5 * k); float keep = now == gen[k]; gen[k] = now;
                U; [e setBytes:&keep length:4 atIndex:1]; run(e, @"carry", n, @[V[0], D[k], D[k + 2]]); id<MTLTexture> sw = D[k]; D[k] = D[k + 2]; D[k + 2] = sw;
            }
            U; SRC(1); SOL(2); run(e, @"feed", n, @[S[3], S[0]]);
            run(e, @"curl", n, @[V[3], C]);
            U; SRC(1); SOL(2); run(e, @"push", f, @[V[3], S[0], C, wgt[0], V[1]]);
            U; run(e, @"divergence", n, @[V[1], S[0], wgt[0], B[0]]);
            for (int cyc = 0; cyc < cycles; ++cyc) {
                for (int l = 0; l < levels - 1; ++l) {
                    if (l) run(e, @"clear3", ln[l], @[P[l]]);
                    sweep(e, l, 2);
                    vector_uint4 m = {ln[l].x, ln[l].y, ln[l].z, 0}; [e setBytes:&m length:16 atIndex:0];
                    run(e, @"residual", ln[l], @[P[l], B[l], wgt[l], R[l]]); run(e, @"restrict_r", ln[l+1], @[R[l], B[l+1]]);
                }
                run(e, @"clear3", ln[levels-1], @[P[levels-1]]); sweep(e, levels - 1, 24);
                for (int l = levels - 2; l >= 0; --l) {
                    vector_uint4 m = {ln[l].x, ln[l].y, ln[l].z, 0}; [e setBytes:&m length:16 atIndex:0];
                    run(e, @"prolong", ln[l], @[P[l+1], P[l], wgt[l]]); sweep(e, l, 2);
                }
            }
            U; run(e, @"project", f, @[V[1], P[0], wgt[0], V[0]]);
            if (ngrain && t >= num(gd, @"t0", -1e9)) {
                vector_float3 gl = vec(gd[@"from"], org), gh = vec(gd[@"to"], org + (vector_float3){n.x, n.y, n.z} * h); NSArray *band = gd[@"band"] ?: @[@0.05, @0.6];
                GrainUni gu = { {gl.x, gl.y, gl.z, [band[0] floatValue]}, {gh.x, gh.y, gh.z, [band[1] floatValue]}, {num(gd, @"smallest", 0.00012f), num(gd, @"largest", 0.0012f), num(gd, @"skew", 3), num(gd, @"follow", 0.004f)},
                    {num(gd, @"bounce", 0.3f), num(gd, @"rate", 30), num(gd, @"speed", 0.2f), num(gd, @"hot", 0)}, {num(gd, @"kick", 0.4f), num(gd, @"span", 0.5f), num(gd, @"seed", 1), 0} };
                [e setBuffer:gbuf offset:0 atIndex:0]; [e setBytes:&u length:sizeof u atIndex:1]; [e setBytes:&gu length:sizeof gu atIndex:2]; SOL(3); run(e, @"grains", (N3){ngrain, 1, 1}, @[V[0], S[0]]);
            }
            memset(fast.contents, 0, 64); [e setBuffer:fast offset:0 atIndex:0]; run(e, @"fastest", f, @[V[0]]);
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (cb.error) die(cb.error.localizedDescription);
            vmax = ((uint32_t *)fast.contents)[0] / 1000.0f;
            t += dt; ++steps; if (getenv("FLOUR_DEBUG")) fprintf(stderr, "    dt %.5f vmax %.2f  %.1f ms\n", dt, vmax, 1000 * (cb.GPUEndTime - cb.GPUStartTime));
        } }
        if (job[@"save"] && [job[@"save"][@"frame"] intValue] == fr) {
            FILE *w = fopen([job[@"save"][@"to"] fileSystemRepresentation], "wb"); if (!w) die(@"cannot write the state");
            StateHead sh = { "FLSTATE", n.x, n.y, n.z, 0, {org.x, org.y, org.z}, h }; fwrite(&sh, sizeof sh, 1, w); dump(V[0], w); dump(S[0], w); fclose(w); fprintf(stderr, "  state of frame %d saved\n", fr);
        }
        if (fr < 0 || fr % every) { if (fr % 10 == 0) fprintf(stderr, "  %d t %.3f v %.2f (%d steps)\n", fr, t, vmax, steps); continue; }

        // Crop to what is there, then write it out.
        uint32_t *box = fast.contents; for (int k = 0; k < 3; ++k) { box[k] = 9999; box[k + 3] = 0; }
        Uni u = { .org = {org.x, org.y, org.z, h}, .n = {n.x, n.y, n.z, 0} };
        id<MTLCommandBuffer> cb = [queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        vector_float2 fl = {num(look, @"floor", 0.002f), 0.004f};
        [e setBuffer:fast offset:0 atIndex:0]; [e setBytes:&fl length:8 atIndex:1]; run(e, @"extent", n, @[S[0]]); run(e, @"soften", (N3){n.x / 2, n.y / 2, n.z / 2}, @[S[0], soft]);
        [e endEncoding]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder]; [be generateMipmapsForTexture:soft]; [be endEncoding]; [cb commit]; [cb waitUntilCompleted];
        float haze = num(det, @"haze", 0); uint32_t rim = haze > 0 ? 14 : 2;
        N3 lo = {0, 0, 0}, sz = {2, 2, 2};
        if (box[3]) { uint32_t dim[3] = {n.x, n.y, n.z}, a[3], b[3]; for (int k = 0; k < 3; ++k) { a[k] = box[k] > rim ? box[k] - rim : 0; b[k] = MIN(dim[k], box[k + 3] + rim); } lo = (N3){a[0], a[1], a[2]}; sz = (N3){b[0] - a[0], b[1] - a[1], b[2] - a[2]}; }
        // The renderer takes 512 voxels a side and 32M in all. Keep the leading end (or the end `anchor` names), and resample to the finest cell that fits.
        float oc = num(look, @"cell", h), side = num(look, @"longest", 1e9f); vector_float3 elo = org + (vector_float3){lo.x, lo.y, lo.z} * h, esz = (vector_float3){sz.x, sz.y, sz.z} * h;
        if (look[@"clip_x"]) esz.x = fmaxf(fminf(esz.x, num(look, @"clip_x", 9) - elo.x), 2 * oc);   // stay clear of another volume
        if (esz.x > side) { if (![look[@"anchor"] isEqual:@"left"]) elo.x += esz.x - side; esz.x = side; }
        N3 en; while (1) { en = (N3){MAX(2, (uint32_t)ceilf(esz.x / oc)), MAX(2, (uint32_t)ceilf(esz.y / oc)), MAX(2, (uint32_t)ceilf(esz.z / oc))}; if (MAX(en.x, MAX(en.y, en.z)) <= 512 && (double)en.x * en.y * en.z <= 33.4e6) break; oc *= 1.02f; }
        size_t bytes = (size_t)en.x * en.y * en.z * 8;
        cb = [queue commandBuffer]; e = [cb computeCommandEncoder];
        id<MTLBuffer> data = peekOnly ? nil : [dev newBufferWithLength:bytes options:MTLResourceStorageModeShared], peak = [dev newBufferWithLength:64 options:MTLResourceStorageModeShared];
        if (!peekOnly) {
            Look k = { {num(look, @"soot", 1), num(look, @"flame", 1), num(look, @"glow_power", 4), num(look, @"floor", 0.002f)}, {num(look, @"flour_ext", 350), num(look, @"soot_ext", 200), num(look, @"flour_dark", 0.02f), 0}, {elo.x, elo.y, elo.z, oc}, {en.x, en.y, en.z, 0},
                {detail, num(det, @"size", 0.022f), num(det, @"body", 0.35f), 1 - fabs(2 * (t / period - floor(t / period)) - 1)}, {100 + (gen[0] & 1023) * 7, 9000 + (gen[1] & 1023) * 7, num(det, @"heat", 0.35f), 0},
                {num(det, @"level", 2), haze, num(det, @"keep", 0.06f), num(det, @"edge", 0.16f)} };
            [e setBuffer:data offset:0 atIndex:0]; [e setBytes:&k length:sizeof k atIndex:1]; [e setBuffer:peak offset:0 atIndex:2]; [e setBytes:&u length:sizeof u atIndex:3]; run(e, @"bake", en, @[S[0], D[0], D[1], soft]);
        }
        vector_float3 sun = simd_normalize(vec(look[@"sun"], (vector_float3){-0.5f, 0.6f, -0.6f}));
        uint32_t iw = 960, ih = (uint32_t)(960.0 * (n.y / 0.66) / n.x); ih &= ~1u;
        Peek k = { {sun.x, sun.y, sun.z, 0}, {num(look, @"flour_ext", 350), num(look, @"soot_ext", 200), 0, 0}, {iw, ih, 0, 0} };
        U; [e setBytes:&k length:sizeof k atIndex:1]; run(e, @"shade", (N3){n.x / 2, n.y / 2, n.z / 2}, @[S[0], L]);
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:iw height:ih mipmapped:NO];
        td.usage = MTLTextureUsageShaderWrite; td.storageMode = MTLStorageModeShared; id<MTLTexture> pic = [dev newTextureWithDescriptor:td];
        run(e, @"peek", (N3){iw, ih, 1}, @[S[0], L, pic]);
        [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
        Head head = {{'F','L','O','U','R','0','1',0}, en.x, en.y, en.z, fr, {elo.x, elo.y, elo.z}, oc, {0}, (float)t, {0}};
        for (int q = 0; q < 3; ++q) head.peak[q] = ((uint32_t *)peak.contents)[q] / 1000.0f; head.peak[3] = ((uint32_t *)peak.contents)[3];
        if (ngrain && !peekOnly) {
            Grain *gg = gbuf.contents; NSMutableData *gd2 = [NSMutableData dataWithCapacity:32u * ngrain]; uint32_t live = 0;
            for (int k = 0; k < ngrain; ++k) if (gg[k].life.z > 0.5f) { float r[8] = {gg[k].p.x, gg[k].p.y, gg[k].p.z, gg[k].p.w, gg[k].v.x / slow, gg[k].v.y / slow, gg[k].v.z / slow, gg[k].v.w}; [gd2 appendBytes:r length:32]; ++live; }
            [gd2 writeToFile:[out stringByAppendingPathComponent:[NSString stringWithFormat:@"%04d.grn", fr]] atomically:YES]; if (fr % 10 == 0) fprintf(stderr, "  %u grains\n", live);
        }
        dispatch_semaphore_wait(room, DISPATCH_TIME_FOREVER);
        dispatch_group_async(grp, io, ^{ @autoreleasepool {
            if (data) {
                NSString *p = [out stringByAppendingPathComponent:[NSString stringWithFormat:@"%04d.vol", fr]], *tmp = [p stringByAppendingString:@".part"];
                FILE *w = fopen(tmp.fileSystemRepresentation, "wb"); if (!w) die(@"cannot write");
                if (fwrite(&head, sizeof head, 1, w) != 1 || fwrite(data.contents, 1, bytes, w) != bytes) die(@"disk full");
                fclose(w); rename(tmp.fileSystemRepresentation, p.fileSystemRepresentation);
            }
            uint8_t *px = malloc(iw * ih * 4); [pic getBytes:px bytesPerRow:iw * 4 fromRegion:MTLRegionMake2D(0, 0, iw, ih) mipmapLevel:0];
            CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); CGContextRef cx = CGBitmapContextCreate(px, iw, ih, 8, iw * 4, cs, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
            CGImageRef im = CGBitmapContextCreateImage(cx); NSURL *url = [NSURL fileURLWithPath:[out stringByAppendingPathComponent:[NSString stringWithFormat:@"%04d.png", fr]]];
            CGImageDestinationRef ds = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, NULL); CGImageDestinationAddImage(ds, im, NULL); CGImageDestinationFinalize(ds);
            CFRelease(ds); CGImageRelease(im); CGContextRelease(cx); CGColorSpaceRelease(cs); free(px);
            dispatch_semaphore_signal(room);
        } });
        fprintf(stderr, "  frame %d t %.4f s, v %.2f m/s, %d steps, box %ux%ux%u, peak flour %.2f soot %.2f glow %.2f, %.0f s\n", fr, t, vmax, steps, en.x, en.y, en.z, head.peak[0], head.peak[1], head.peak[2], CFAbsoluteTimeGetCurrent() - wall);
    } }
    dispatch_group_wait(grp, DISPATCH_TIME_FOREVER);
    fprintf(stderr, "flour: done in %.0f s\n", CFAbsoluteTimeGetCurrent() - wall);
} return 0; }
