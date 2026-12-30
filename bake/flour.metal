// Flour cloud and dust flame on a staggered grid.
//
// vel   (n+1)^3 RGBA16F  face velocities: x at (i, j+.5, k+.5), y at (i+.5, j, k+.5), z at (i+.5, j+.5, k), in m/s
// sca   n^3     RGBA16F  cell centres: flour, temperature (0..1), soot, oxygen used (0..1)
// wgt   (n+1)^3 RGBA16F  open fraction of the minus face of each cell on x, y, z (0 = solid, 2 = outside air)
#include <metal_stdlib>
using namespace metal;

struct Uni {
    float4 org;      // xyz origin, w cell size
    uint4  n;        // cells
    float4 step;     // dt, time, max speed, frame seed
    float4 heavy;    // gravity, flour loading, heat lift, settling speed
    float4 stir;     // confinement, air drag, wall drag, ambient turbulence
    float4 burn;     // rate, heat, expansion, ignition temperature
    float4 cool;     // radiative, linear, diffusion, soot yield
    float4 fuel;     // oxygen per flour, soot burnout, flour decay, soot decay
    uint4  count;    // sources, solids, open side mask, spare
};
struct Source {
    float4 a;        // start, radius
    float4 b;        // end, kind (0 flour, 1 heat, 2 push)
    float4 vel;      // target velocity, blend per second
    float4 misc;     // amount, breakup, seed, softness
};
struct Solid {
    float4 a;        // centre (cylinder: base centre), kind (0 box, 1 ellipsoid, 2 cylinder)
    float4 b;        // half size / radii / radius,height ; yaw
    float4 vel;
};
constexpr sampler lin(coord::normalized, address::clamp_to_edge, filter::linear);
constexpr sampler mips(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);

// ---- noise -----------------------------------------------------------------------------------
inline uint hash3(int3 p, uint seed) {
    uint h = uint(p.x) * 0x8da6b343u ^ uint(p.y) * 0xd8163841u ^ uint(p.z) * 0xcb1ab31fu ^ seed * 0x9e3779b9u;
    h ^= h >> 15; h *= 0x2c1b3c6du; h ^= h >> 12; h *= 0x297a2d39u; h ^= h >> 15;
    return h;
}
inline float grad3(int3 c, float3 f, uint seed) {
    uint h = hash3(c, seed) & 15u;
    float u = h < 8u ? f.x : f.y;
    float v = h < 4u ? f.y : (h == 12u || h == 14u ? f.x : f.z);
    return ((h & 1u) ? -u : u) + ((h & 2u) ? -v : v);
}
inline float noise3(float3 p, uint seed) {
    float3 i = floor(p), f = p - i, w = f * f * f * (f * (f * 6 - 15) + 10);
    int3 c = int3(i);
    float r[8];
    for (int k = 0; k < 8; ++k) { int3 o = int3(k & 1, (k >> 1) & 1, k >> 2); r[k] = grad3(c + o, f - float3(o), seed); }
    float4 x = mix(float4(r[0], r[2], r[4], r[6]), float4(r[1], r[3], r[5], r[7]), w.x);
    float2 y = mix(x.xz, x.yw, w.y);
    return mix(y.x, y.y, w.z);
}
inline float fbm(float3 p, uint seed, int oct) {
    float s = 0, a = 0.5;
    for (int i = 0; i < oct; ++i) { s += a * noise3(p, seed + uint(i)); p = p * 2.03 + 17.1; a *= 0.55; }
    return s;
}
inline float3 curl_noise(float3 p, uint seed) {
    const float e = 0.08;
    float3 dx(e, 0, 0), dy(0, e, 0), dz(0, 0, e);
    float a = noise3(p + dy, seed + 2) - noise3(p - dy, seed + 2), b = noise3(p + dz, seed + 1) - noise3(p - dz, seed + 1);
    float c = noise3(p + dz, seed) - noise3(p - dz, seed), d = noise3(p + dx, seed + 2) - noise3(p - dx, seed + 2);
    float f = noise3(p + dx, seed + 1) - noise3(p - dx, seed + 1), g = noise3(p + dy, seed) - noise3(p - dy, seed);
    return float3(a - b, c - d, f - g) / (2 * e);
}

// ---- sampling --------------------------------------------------------------------------------
inline float3 vel_at(texture3d<float> v, float3 g, float3 inv) {
    return float3(v.sample(lin, (g + float3(.5, 0, 0)) * inv).x,
                  v.sample(lin, (g + float3(0, .5, 0)) * inv).y,
                  v.sample(lin, (g + float3(0, 0, .5)) * inv).z);
}
inline float3 trace(texture3d<float> v, float3 g, float3 inv, float cells) {
    float3 a = vel_at(v, g, inv);
    float3 b = vel_at(v, g - 0.5 * cells * a, inv);
    float3 c = vel_at(v, g - 0.75 * cells * b, inv);
    return g - cells * (2.0 * a + 3.0 * b + 4.0 * c) / 9.0;
}
inline bool left_open(float3 g, float3 n, uint open) {
    return (g.x < 0 && (open & 1u)) || (g.x > n.x && (open & 2u)) || (g.y < 0 && (open & 4u)) ||
           (g.y > n.y && (open & 8u)) || (g.z < 0 && (open & 16u)) || (g.z > n.z && (open & 32u));
}

// ---- solids ----------------------------------------------------------------------------------
inline float solid_dist(constant Solid &s, float3 p) {
    float3 q = p - s.a.xyz;
    if (s.a.w < 0.5) {
        float c = cos(s.b.w), t = sin(s.b.w);
        q = float3(c * q.x - t * q.z, q.y, t * q.x + c * q.z);
        float3 d = abs(q) - s.b.xyz;
        return length(max(d, 0.0)) + min(max(d.x, max(d.y, d.z)), 0.0);
    }
    if (s.a.w < 1.5) { float k = length(q / s.b.xyz); return (k - 1.0) * min(s.b.x, min(s.b.y, s.b.z)); }
    float2 d = float2(length(q.xz) - s.b.x, abs(q.y - 0.5 * s.b.y) - 0.5 * s.b.y);
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}
inline float4 solid_hit(constant Solid *sol, uint n, float3 p) {
    for (uint i = 0; i < n; ++i) if (solid_dist(sol[i], p) < 0) return float4(sol[i].vel.xyz, 1);
    return 0;
}
kernel void weights(texture3d<float, access::write> out [[texture(0)]], constant Uni &u [[buffer(0)]],
                    constant Solid *sol [[buffer(1)]], uint3 id [[thread_position_in_grid]]) {
    int3 n = int3(u.n.xyz), c = int3(id);
    float h = u.org.w;
    float3 p = u.org.xyz + (float3(id) + 0.5) * h;
    uint open = u.count.z;
    bool me = solid_hit(sol, u.count.y, p).w > 0;
    float3 w;
    for (int a = 0; a < 3; ++a) {
        float3 q = p; q[a] -= h;
        bool other = solid_hit(sol, u.count.y, q).w > 0;
        w[a] = (me || other) ? 0.0 : 1.0;
        if (c[a] == 0) w[a] = (!me && (open & (1u << (2 * a)))) ? 2.0 : 0.0;      // still air half a cell away
        if (c[a] == n[a]) w[a] = (!other && (open & (2u << (2 * a)))) ? 2.0 : 0.0;
        for (int b = 0; b < 3; ++b) if (b != a && c[b] == n[b]) w[a] = 0;
    }
    out.write(float4(w, me ? 1.0 : 0.0), id);
}
kernel void weights_down(texture3d<float> src [[texture(0)]], texture3d<float, access::write> out [[texture(1)]],
                         constant uint4 &fine [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    int3 m = int3(fine.xyz);
    float3 w = 0;
    for (int a = 0; a < 3; ++a) for (int k = 0; k < 4; ++k) {
        int3 o = int3(id) * 2;
        o[(a + 1) % 3] += k & 1; o[(a + 2) % 3] += k >> 1;
        if (all(o <= m)) w[a] += 0.25 * src.read(uint3(o))[a];
    }
    out.write(float4(w, 0), id);
}

// ---- advection -------------------------------------------------------------------------------
kernel void advect_vel(texture3d<float> v [[texture(0)]], texture3d<float> q [[texture(1)]],
                       texture3d<float, access::write> out [[texture(2)]], constant Uni &u [[buffer(0)]],
                       constant float &sign [[buffer(1)]], uint3 id [[thread_position_in_grid]]) {
    float3 inv = 1.0 / float3(u.n.xyz + 1u), g = float3(id);
    float cells = sign * u.step.x / u.org.w;
    float3 r;
    float3 px = trace(v, g + float3(0, .5, .5), inv, cells), py = trace(v, g + float3(.5, 0, .5), inv, cells), pz = trace(v, g + float3(.5, .5, 0), inv, cells);
    r.x = q.sample(lin, (px + float3(.5, 0, 0)) * inv).x;
    r.y = q.sample(lin, (py + float3(0, .5, 0)) * inv).y;
    r.z = q.sample(lin, (pz + float3(0, 0, .5)) * inv).z;
    out.write(float4(r, 0), id);
}
inline float2 bounds8(texture3d<float> t, float3 tc, int3 hi, int ch) {
    int3 i = int3(floor(tc - 0.5));
    float lo = 1e9, up = -1e9;
    for (int k = 0; k < 8; ++k) {
        int3 c = clamp(i + int3(k & 1, (k >> 1) & 1, k >> 2), int3(0), hi);
        float s = t.read(uint3(c))[ch]; lo = min(lo, s); up = max(up, s);
    }
    return float2(lo, up);
}
kernel void correct_vel(texture3d<float> v [[texture(0)]], texture3d<float> fwd [[texture(1)]], texture3d<float> back [[texture(2)]],
                        texture3d<float, access::write> out [[texture(3)]], constant Uni &u [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float3 inv = 1.0 / float3(u.n.xyz + 1u), g = float3(id);
    float cells = u.step.x / u.org.w;
    float3 f = fwd.read(id).xyz, b = back.read(id).xyz, o = v.read(id).xyz;
    float3 r = f + 0.5 * (o - b);
    int3 hi = int3(u.n.xyz);
    float3 off[3] = { float3(0, .5, .5), float3(.5, 0, .5), float3(.5, .5, 0) }, tc[3] = { float3(.5, 0, 0), float3(0, .5, 0), float3(0, 0, .5) };
    for (int a = 0; a < 3; ++a) {
        float2 mm = bounds8(v, trace(v, g + off[a], inv, cells) + tc[a], hi, a);
        r[a] = clamp(r[a], mm.x, mm.y);
    }
    out.write(float4(r, 0), id);
}
kernel void advect_sca(texture3d<float> v [[texture(0)]], texture3d<float> q [[texture(1)]],
                       texture3d<float, access::write> out [[texture(2)]], constant Uni &u [[buffer(0)]],
                       constant float &sign [[buffer(1)]], uint3 id [[thread_position_in_grid]]) {
    float3 inv = 1.0 / float3(u.n.xyz + 1u), n = float3(u.n.xyz), g = float3(id) + 0.5;
    float3 p = trace(v, g, inv, sign * u.step.x / u.org.w);
    if (left_open(p, n, u.count.z)) { out.write(float4(0), id); return; }
    out.write(q.sample(lin, p / n), id);
}
kernel void correct_sca(texture3d<float> v [[texture(0)]], texture3d<float> q [[texture(1)]], texture3d<float> fwd [[texture(2)]],
                        texture3d<float> back [[texture(3)]], texture3d<float, access::write> out [[texture(4)]],
                        constant Uni &u [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float3 inv = 1.0 / float3(u.n.xyz + 1u), n = float3(u.n.xyz), g = float3(id) + 0.5;
    float3 p = trace(v, g, inv, u.step.x / u.org.w);
    float4 f = fwd.read(id);
    if (left_open(p, n, u.count.z)) { out.write(f, id); return; }
    float4 r = f + 0.5 * (q.read(id) - back.read(id));
    int3 hi = int3(u.n.xyz) - 1, i = int3(floor(p - 0.5));
    float4 lo = 1e9, up = -1e9;
    for (int k = 0; k < 8; ++k) {
        float4 s = q.read(uint3(clamp(i + int3(k & 1, (k >> 1) & 1, k >> 2), int3(0), hi)));
        lo = min(lo, s); up = max(up, s);
    }
    out.write(clamp(r, lo, up), id);
}

// ---- detail coordinates: how far each parcel has come since the last reset, in metres ----------
kernel void carry(texture3d<float> v [[texture(0)]], texture3d<float> d [[texture(1)]], texture3d<float, access::write> out [[texture(2)]],
                  constant Uni &u [[buffer(0)]], constant float &keep [[buffer(1)]], uint3 id [[thread_position_in_grid]]) {
    if (keep < 0.5) { out.write(float4(0), id); return; }
    float3 inv = 1.0 / float3(u.n.xyz + 1u), n = float3(u.n.xyz), g = float3(id) + 0.5;
    float3 p = trace(v, g, inv, u.step.x / u.org.w);
    out.write(float4(d.sample(lin, p / n).xyz + (p - g) * u.org.w, 0), id);
}
// Copy a field from another grid, by position in the room.
struct Move { float4 from; float4 to; float4 size; float4 off; };   // origin+cell of both grids, texel count of the old one, sample offset
kernel void resample(texture3d<float> q [[texture(0)]], texture3d<float, access::write> out [[texture(1)]], constant Move &m [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float4 r = 0;
    for (int a = 0; a < 3; ++a) {                       // staggered fields sample each axis at its own face
        float3 half_ = m.off.w > 0 ? float3(a == 0 ? 0.0 : 0.5, a == 1 ? 0.0 : 0.5, a == 2 ? 0.0 : 0.5) : float3(0.5);
        float3 p = m.to.xyz + (float3(id) + half_) * m.to.w, g = (p - m.from.xyz) / m.from.w - half_ + 0.5;
        bool in = all(g > 0) && all(g < m.size.xyz);
        float4 s = in ? q.sample(lin, g / m.size.xyz) : float4(0);
        if (m.off.w > 0) r[a] = s[a]; else { r = s; break; }
    }
    out.write(r, id);
}

// ---- grains: flour crumbs and embers that ride the flow --------------------------------------
struct Grain { float4 p; float4 v; float4 life; };      // place, radius | speed, heat | age, span, state (0 gone, 1 flying, 2 lying), spare
struct GrainUni { float4 lo; float4 hi; float4 size; float4 how; float4 born; };
// lo.w dust density low, hi.w high | size: smallest, largest, skew, follow time | how: bounce, spawn chance per second, slowest speed, hot (0 flour, 1 ember) | born: kick, span, seed, spare
inline float dice(thread uint &h) { h = h * 1664525u + 1013904223u; uint x = h ^ (h >> 16); x *= 0x45d9f3bu; x ^= x >> 16; return float(x >> 8) * (1.0 / 16777216.0); }
kernel void grains(device Grain *g [[buffer(0)]], constant Uni &u [[buffer(1)]], constant GrainUni &w [[buffer(2)]], constant Solid *sol [[buffer(3)]],
                   texture3d<float> v [[texture(0)]], texture3d<float> q [[texture(1)]], uint id [[thread_position_in_grid]]) {
    Grain a = g[id];
    uint h = (id * 747796405u) ^ (as_type<uint>(u.step.y) * 2891336453u) ^ uint(w.born.z);
    float dt = u.step.x;
    float3 n = float3(u.n.xyz), inv = 1.0 / float3(u.n.xyz + 1u);
    if (a.life.z < 0.5) {
        for (int k = 0; k < 6; ++k) {
            float3 p = mix(w.lo.xyz, w.hi.xyz, float3(dice(h), dice(h), dice(h))), c = (p - u.org.xyz) / u.org.w;
            if (any(c < 1) || any(c > n - 1)) continue;
            float4 s = q.sample(lin, c / n); float3 f = vel_at(v, c, inv);
            bool ok = w.how.w > 0.5 ? (s.y > w.lo.w && s.y < w.hi.w) : (s.x > w.lo.w && s.x < w.hi.w && s.y < 0.1);
            if (!ok || length(f) < w.how.z || dice(h) > w.how.y * dt) continue;
            float3 stray = float3(dice(h), dice(h), dice(h)) * 2 - 1;
            a.p = float4(p, w.size.x * pow(w.size.y / w.size.x, pow(dice(h), w.size.z)));
            a.v = float4(f * (1.0 + w.born.x * dice(h)) + stray * length(f) * 0.30 + float3(0, w.born.x * 0.5 * length(f) * dice(h), 0), s.y);
            a.life = float4(0, w.born.y * (0.4 + 0.9 * dice(h)), 1, 0);
            break;
        }
        g[id] = a; return;
    }
    a.life.x += dt;
    if (a.life.x > a.life.y) { a.life.z = 0; g[id] = a; return; }
    float3 c = (a.p.xyz - u.org.xyz) / u.org.w;
    float4 s = q.sample(lin, clamp(c / n, 0.0, 1.0));
    a.v.w = max(a.v.w * exp(-dt / (0.35 * w.born.y)), min(s.y, 1.2));
    if (a.life.z < 1.5) {
        float tau = w.size.w * pow(a.p.w / w.size.x, 1.4), k = exp(-dt / tau);
        bool in = all(c > 0.5) && all(c < n - 0.5);
        float3 f = in ? vel_at(v, c, inv) : float3(0);
        a.v.xyz = f + (a.v.xyz - f) * k + float3(0, -u.heavy.x, 0) * tau * (1 - k);
        a.p.xyz += a.v.xyz * dt;
        if (a.p.y < a.p.w) { a.p.y = a.p.w; if (a.v.y < 0) a.v.y *= -w.how.x; a.v.xz *= 0.72; if (length(a.v.xyz) < 0.06) { a.life.z = 2; a.v.xyz = 0; } }
        if (solid_hit(sol, u.count.y, a.p.xyz).w > 0) { a.p.xyz -= a.v.xyz * dt; a.v.xyz *= -w.how.x; }
        if (any(a.p.xyz < u.org.xyz - 0.02) || any(a.p.xyz > u.org.xyz + n * u.org.w + 0.02)) a.life.z = 0;
    }
    g[id] = a;
}

// ---- sources, fire and forces ----------------------------------------------------------------
inline float source_mask(constant Source &s, float3 p, float t, thread float3 &at) {
    float3 ab = s.b.xyz - s.a.xyz;
    float k = clamp(dot(p - s.a.xyz, ab) / max(dot(ab, ab), 1e-12), 0.0, 1.0);
    at = s.a.xyz + k * ab;
    float d = length(p - at) / s.a.w;
    float ragged = s.misc.y > 0 ? s.misc.y * fbm((p + float3(0, 3.1 * t, 0)) / (0.45 * s.a.w), uint(s.misc.z), 4) : 0.0;
    return 1.0 - smoothstep(1.0 - s.misc.w, 1.0, d + ragged);
}
kernel void feed(texture3d<float> q [[texture(0)]], texture3d<float, access::write> out [[texture(1)]], constant Uni &u [[buffer(0)]],
                 constant Source *src [[buffer(1)]], constant Solid *sol [[buffer(2)]], uint3 id [[thread_position_in_grid]]) {
    float3 p = u.org.xyz + (float3(id) + 0.5) * u.org.w, at;
    float4 s = q.read(id);
    float dt = u.step.x;
    for (uint i = 0; i < u.count.x; ++i) {
        float m = source_mask(src[i], p, u.step.y, at);
        if (m <= 0) continue;
        if (src[i].b.w < 0.5) s.x = max(s.x, src[i].misc.x * m * (0.75 + 0.5 * noise3(p * 260.0, 91u)));
        else if (src[i].b.w < 1.5) s.y = max(s.y, src[i].misc.x * m);
    }
    // Fire: flour burns where it is hot and there is air left; heat spreads by conduction.
    if (u.burn.x > 0) {
        int3 hi = int3(u.n.xyz) - 1, c = int3(id);
        float l = 0;
        for (int a = 0; a < 3; ++a) { int3 o = c, r = c; o[a] = max(c[a] - 1, 0); r[a] = min(c[a] + 1, hi[a]); l += q.read(uint3(o)).y + q.read(uint3(r)).y; }
        float lam = min(u.cool.z * dt / (u.org.w * u.org.w), 0.16);
        s.y += lam * (l - 6.0 * q.read(id).y);
        float hot = smoothstep(u.burn.w, u.burn.w + 0.12, s.y);
        float air = max(1.0 - s.w, 0.0);
        float r = min(u.burn.x * hot * s.x * air * dt, min(0.6 * s.x, 0.6 * air / u.fuel.x));
        s.x -= r; s.w += r * u.fuel.x; s.y += r * u.burn.y; s.z += r * u.cool.w;
        float t2 = s.y * s.y;
        s.y -= dt * (u.cool.x * t2 * t2 + u.cool.y * s.y);
        s.z -= s.z * min(dt * u.fuel.y * hot * air, 0.5);
    }
    s.x *= exp(-u.fuel.z * dt); s.z *= exp(-u.fuel.w * dt);
    s = max(s, 0.0); s.y = min(s.y, 1.6); s.w = min(s.w, 1.0);
    if (solid_hit(sol, u.count.y, p).w > 0) s = 0;
    out.write(s, id);
}
kernel void curl(texture3d<float> v [[texture(0)]], texture3d<float, access::write> out [[texture(1)]], constant Uni &u [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float3 inv = 1.0 / float3(u.n.xyz + 1u), g = float3(id) + 0.5;
    float3 x0 = vel_at(v, g - float3(1, 0, 0), inv), x1 = vel_at(v, g + float3(1, 0, 0), inv);
    float3 y0 = vel_at(v, g - float3(0, 1, 0), inv), y1 = vel_at(v, g + float3(0, 1, 0), inv);
    float3 z0 = vel_at(v, g - float3(0, 0, 1), inv), z1 = vel_at(v, g + float3(0, 0, 1), inv);
    float3 w = float3((y1.z - y0.z) - (z1.y - z0.y), (z1.x - z0.x) - (x1.z - x0.z), (x1.y - x0.y) - (y1.x - y0.x)) / (2 * u.org.w);
    out.write(float4(w, length(w)), id);
}
inline float3 body_force(texture3d<float> sca, texture3d<float> cur, constant Uni &u, int3 c) {
    int3 hi = int3(u.n.xyz) - 1;
    c = clamp(c, int3(0), hi);
    float4 s = sca.read(uint3(c));
    float load = u.heavy.y * s.x;
    float3 f = float3(0, -u.heavy.x * load / (1.0 + load) + u.heavy.z * s.y, 0);
    if (u.stir.x > 0) {
        float3 g;
        for (int a = 0; a < 3; ++a) { int3 o = c, r = c; o[a] = max(c[a] - 1, 0); r[a] = min(c[a] + 1, hi[a]); g[a] = cur.read(uint3(r)).w - cur.read(uint3(o)).w; }
        float l = length(g);
        if (l > 1e-5) { float3 e = u.stir.x * u.org.w * cross(g / l, cur.read(uint3(c)).xyz); f += e * min(1.0, 45.0 / max(length(e), 1e-6)); }
    }
    return f;
}
kernel void push(texture3d<float> v [[texture(0)]], texture3d<float> sca [[texture(1)]], texture3d<float> cur [[texture(2)]],
                 texture3d<float> wgt [[texture(3)]], texture3d<float, access::write> out [[texture(4)]], constant Uni &u [[buffer(0)]],
                 constant Source *src [[buffer(1)]], constant Solid *sol [[buffer(2)]], uint3 id [[thread_position_in_grid]]) {
    float h = u.org.w, dt = u.step.x;
    int3 c = int3(id), n = int3(u.n.xyz);
    float3 w = v.read(id).xyz, me = body_force(sca, cur, u, c);
    float3 open = wgt.read(id).xyz;
    float3 cell = u.org.xyz + (float3(id) + 0.5) * h;
    float3 off[3] = { float3(-.5, 0, 0), float3(0, -.5, 0), float3(0, 0, -.5) };
    for (int a = 0; a < 3; ++a) {
        int3 o = c; o[a] -= 1;
        float3 p = cell + off[a] * h, at;
        w[a] += dt * 0.5 * (me[a] + body_force(sca, cur, u, o)[a]);
        w[a] *= exp(-u.stir.y * dt);
        // Calm air just inside the open sides, so what leaves does not come back as noise.
        float edge = 1e9;
        for (int b = 0; b < 3; ++b) {
            if (u.count.z & (1u << (2 * b))) edge = min(edge, float(c[b]));
            if (u.count.z & (2u << (2 * b))) edge = min(edge, float(n[b] - c[b]));
        }
        if (edge < 10) w[a] *= exp(-60.0 * (1 - edge / 10) * dt);
        for (uint i = 0; i < u.count.x; ++i) {
            if (src[i].vel.w <= 0) continue;
            float m = source_mask(src[i], p, u.step.y, at);
            if (m <= 0) continue;
            float3 goal = src[i].vel.xyz + length(src[i].vel.xyz) * 0.55 * src[i].misc.y * curl_noise(p / (0.5 * src[i].a.w) + float3(0, 2.0 * u.step.y, 0), uint(src[i].misc.z) + 7u);
            w[a] = mix(w[a], goal[a], 1.0 - exp(-src[i].vel.w * m * dt));
        }
        if (u.stir.w > 0) {
            float d = 0.5 * (sca.read(uint3(clamp(c, int3(0), n - 1))).x + sca.read(uint3(clamp(o, int3(0), n - 1))).x);
            w[a] += dt * u.stir.w * min(d * 4.0, 1.0) * curl_noise(p * 38.0 + float3(0, 1.7 * u.step.y, 0), 23u)[a];
        }
        // Wall drag: slow the flow along any face that touches a solid sideways.
        if (u.stir.z > 0 && open[a] > 0) {
            int b1 = (a + 1) % 3, b2 = (a + 2) % 3;
            int3 s1 = c, s2 = c; s1[b1] = min(c[b1] + 1, n[b1]); s2[b2] = min(c[b2] + 1, n[b2]);
            float touch = 4.0 - min(open[b1], 1.0) - min(open[b2], 1.0) - min(wgt.read(uint3(s1))[b1], 1.0) - min(wgt.read(uint3(s2))[b2], 1.0);
            w[a] *= exp(-u.stir.z * touch * dt);
        }
        if (open[a] <= 0) {
            float3 q = p; q[a] += 0.5 * h; float4 hit = solid_hit(sol, u.count.y, q);
            q[a] -= h; float4 hit2 = solid_hit(sol, u.count.y, q);
            w[a] = hit.w > 0 ? hit[a] : hit2.w > 0 ? hit2[a] : 0.0;
        }
    }
    w = clamp(w, -u.step.z, u.step.z);
    out.write(float4(w, 0), id);
}

// ---- pressure --------------------------------------------------------------------------------
kernel void divergence(texture3d<float> v [[texture(0)]], texture3d<float> sca [[texture(1)]], texture3d<float> wgt [[texture(2)]],
                       texture3d<float, access::write> out [[texture(3)]], constant Uni &u [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float3 a = v.read(id).xyz;
    float d = v.read(id + uint3(1, 0, 0)).x - a.x + v.read(id + uint3(0, 1, 0)).y - a.y + v.read(id + uint3(0, 0, 1)).z - a.z;
    if (u.burn.x > 0) {
        float4 s = sca.read(id);
        float hot = smoothstep(u.burn.w, u.burn.w + 0.12, s.y), air = max(1.0 - s.w, 0.0);
        float r = min(u.burn.x * hot * s.x * air, 0.6 * air / (u.fuel.x * max(u.step.x, 1e-6)));
        d -= u.burn.z * r * u.org.w / (1.0 + 2.0 * s.y);
    }
    if (wgt.read(id).w > 0.5) d = 0;
    out.write(float4(d), id);
}
kernel void clear3(texture3d<float, access::write> t [[texture(0)]], uint3 id [[thread_position_in_grid]]) { t.write(float4(0), id); }
inline float around(texture3d<float, access::read_write> p, texture3d<float> w, uint3 id, uint3 n, thread float &sum) {
    float3 lo = w.read(id).xyz;
    float3 hi(w.read(id + uint3(1, 0, 0)).x, w.read(id + uint3(0, 1, 0)).y, w.read(id + uint3(0, 0, 1)).z);
    float s = 0;
    if (id.x > 0) s += lo.x * p.read(id - uint3(1, 0, 0)).x;
    if (id.y > 0) s += lo.y * p.read(id - uint3(0, 1, 0)).x;
    if (id.z > 0) s += lo.z * p.read(id - uint3(0, 0, 1)).x;
    if (id.x + 1 < n.x) s += hi.x * p.read(id + uint3(1, 0, 0)).x;
    if (id.y + 1 < n.y) s += hi.y * p.read(id + uint3(0, 1, 0)).x;
    if (id.z + 1 < n.z) s += hi.z * p.read(id + uint3(0, 0, 1)).x;
    sum = lo.x + lo.y + lo.z + hi.x + hi.y + hi.z;
    return s;
}
kernel void smooth(texture3d<float, access::read_write> p [[texture(0)]], texture3d<float> b [[texture(1)]], texture3d<float> w [[texture(2)]],
                   constant uint4 &n [[buffer(0)]], constant uint &color [[buffer(1)]], constant float &omega [[buffer(2)]], uint3 half_id [[thread_position_in_grid]]) {
    uint3 id = uint3(half_id.x * 2 + ((half_id.y + half_id.z + color) & 1u), half_id.yz);
    if (id.x >= n.x) return;
    float sum, s = around(p, w, id, n.xyz, sum);
    float old = p.read(id).x;
    p.write(float4(sum > 1e-4 ? mix(old, (s - b.read(id).x) / sum, omega) : 0.0), id);
}
kernel void residual(texture3d<float, access::read_write> p [[texture(0)]], texture3d<float> b [[texture(1)]], texture3d<float> w [[texture(2)]],
                     texture3d<float, access::write> out [[texture(3)]], constant uint4 &n [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float sum, s = around(p, w, id, n.xyz, sum);
    out.write(float4(sum > 1e-4 ? b.read(id).x - (s - sum * p.read(id).x) : 0.0), id);
}
kernel void restrict_r(texture3d<float> r [[texture(0)]], texture3d<float, access::write> b [[texture(1)]], uint3 id [[thread_position_in_grid]]) {
    float s = 0;
    for (uint k = 0; k < 8; ++k) s += r.read(id * 2 + uint3(k & 1, (k >> 1) & 1, k >> 2)).x;
    b.write(float4(0.5 * s), id);
}
kernel void prolong(texture3d<float> c [[texture(0)]], texture3d<float, access::read_write> p [[texture(1)]], texture3d<float> w [[texture(2)]],
                    constant uint4 &n [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    if (id.x >= n.x || id.y >= n.y || id.z >= n.z) return;
    float s = c.sample(lin, (float3(id) + 0.5) / float3(n.xyz)).x;
    float3 lo = w.read(id).xyz;
    for (int a = 0; a < 3; ++a) {                 // towards an open side the correction falls to zero at the face
        uint3 r = id; r[a] += 1;
        if ((id[a] == 0 && lo[a] > 1.0) || (r[a] == n[a] && w.read(r)[a] > 1.0)) s *= 0.5;
    }
    p.write(float4(p.read(id).x + s), id);
}
kernel void project(texture3d<float> v [[texture(0)]], texture3d<float, access::read_write> p [[texture(1)]], texture3d<float> w [[texture(2)]],
                    texture3d<float, access::write> out [[texture(3)]], constant Uni &u [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float3 a = v.read(id).xyz, open = w.read(id).xyz;
    int3 n = int3(u.n.xyz), c = int3(id);
    for (int k = 0; k < 3; ++k) {
        if (open[k] <= 0) continue;
        int3 o = c; o[k] -= 1;
        float hi = c[k] < n[k] ? p.read(id).x : 0.0, lo = c[k] > 0 ? p.read(uint3(o)).x : 0.0;
        a[k] -= open[k] * (hi - lo);
    }
    out.write(float4(a, 0), id);
}
kernel void fastest(texture3d<float> v [[texture(0)]], device atomic_uint *best [[buffer(0)]], uint3 id [[thread_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) {
    float3 a = abs(v.read(id).xyz);
    float m = simd_max(max(a.x, max(a.y, a.z)));
    if (simd_is_first()) atomic_fetch_max_explicit(best, uint(min(m, 4000.0f) * 1000.0f), memory_order_relaxed);
}

// ---- export ----------------------------------------------------------------------------------
// R scattering (flour), G absorption (soot and burning flour), B emission, A 1.
struct Look { float4 a; float4 b; float4 org; uint4 n; float4 d; float4 e; float4 f; };
// a: soot weight, flame weight, emission power, flour haze floor | b: flour ext, soot ext, flour dark | org: export origin, cell | d: detail depth, size, body density, share of set 0 | e: seeds, heat breakup | f: softening level, haze, what a crease keeps, crease edge
inline float worley(float3 p, uint seed) {
    int3 c = int3(floor(p)); float3 f = p - float3(c); float best = 9;
    for (int z = -1; z <= 1; ++z) for (int y = -1; y <= 1; ++y) for (int x = -1; x <= 1; ++x) {
        int3 o(x, y, z); uint h = hash3(c + o, seed);
        float3 r = float3(o) + float3(h & 1023u, (h >> 10) & 1023u, (h >> 20) & 1023u) / 1023.0 - f;
        best = min(best, dot(r, r));
    }
    return sqrt(best);
}
// Cauliflower: puffs on puffs, 0 in the creases, 1 on the heads.
inline float billow(float3 p, float size, uint seed) {
    float3 q = p / size;
    q += 0.22 * float3(noise3(q * 0.9, seed + 11), noise3(q * 0.9, seed + 12), noise3(q * 0.9, seed + 13));
    float a = 1 - worley(q, seed), b = 1 - worley(q * 2.17, seed + 1), c = 1 - worley(q * 4.6, seed + 2);
    return clamp((0.48 * a + 0.31 * b + 0.21 * c - 0.26) / 0.46, 0.0, 1.0);
}
// The body of the cloud at half size; its mip levels tell how deep under the surface a spot lies.
kernel void soften(texture3d<float> q [[texture(0)]], texture3d<float, access::write> out [[texture(1)]], uint3 id [[thread_position_in_grid]]) {
    float4 s = q.sample(lin, (float3(id) + 0.5) / float3(out.get_width(), out.get_height(), out.get_depth()));
    out.write(float4(min(s.x + s.z, 1.5)), id);
}
kernel void bake(texture3d<float> q [[texture(0)]], texture3d<float> d0 [[texture(1)]], texture3d<float> d1 [[texture(2)]], texture3d<float> body [[texture(3)]], device half4 *out [[buffer(0)]], constant Look &l [[buffer(1)]],
                 device atomic_uint *peak [[buffer(2)]], constant Uni &u [[buffer(3)]], uint3 id [[thread_position_in_grid]]) {
    float3 p = l.org.xyz + (float3(id) + 0.5) * l.org.w, tc = (p - u.org.xyz) / (u.org.w * float3(u.n.xyz));
    float4 s = q.sample(lin, tc);
    if (l.d.x > 0 && (s.x > l.a.w || s.z > 1e-3 || s.y > 0.08)) {
        float w0 = l.d.w, w1 = 1 - w0;
        float n = 0;
        if (w0 > 0.01) n += w0 * (billow(p + d0.sample(lin, tc).xyz, l.d.y, uint(l.e.x)) - 0.5);
        if (w1 > 0.01) n += w1 * (billow(p + d1.sample(lin, tc).xyz, l.d.y, uint(l.e.y)) - 0.5);
        n = clamp(0.5 + n / sqrt(w0 * w0 + w1 * w1), 0.0, 1.0);
        float deep = saturate(body.sample(mips, tc, level(l.f.x)).x / l.d.z), bite = l.d.x * (1 - n);
        s.xz *= max(smoothstep(bite, bite + l.f.w, deep), l.f.z);
        s.y *= 1.0 + l.e.z * (n - 0.45);
    }
    if (l.f.y > 0) s.x = max(s.x, l.f.y * body.sample(mips, tc, level(l.f.x + 2)).x);
    float hot = clamp(s.y, 0.0, 1.5);
    float flame = smoothstep(0.10, 0.30, hot);
    float soot = l.a.x * s.z + l.a.y * flame * (s.x + 0.35 * s.z);
    float glow = soot * pow(hot, l.a.z);
    float r = s.x > l.a.w ? s.x : 0.0;
    if (soot < 1e-3) { soot = 0; glow = 0; }
    soot += l.b.z * r;                            // flour swallows a little light too
    out[id.x + l.n.x * (id.y + l.n.y * id.z)] = half4(half(r), half(soot), half(glow), 1.0h);
    float3 m(simd_max(r), simd_max(soot), simd_max(glow));
    float both = simd_max(r * l.b.x + soot * l.b.y);
    if (simd_is_first()) {
        for (int k = 0; k < 3; ++k) atomic_fetch_max_explicit(peak + k, uint(min(m[k], 4000.0f) * 1000.0f), memory_order_relaxed);
        atomic_fetch_max_explicit(peak + 3, uint(min(both, 4000000.0f)), memory_order_relaxed);
    }
}
kernel void extent(texture3d<float> q [[texture(0)]], device atomic_uint *box [[buffer(0)]], constant float2 &floor_ [[buffer(1)]], uint3 id [[thread_position_in_grid]]) {
    float4 s = q.read(id);
    bool on = s.x > floor_.x || s.z > floor_.y || s.y > 0.12;
    uint3 lo = simd_min(on ? id : uint3(9999)), hi = simd_max(on ? id + 1 : uint3(0));
    if (simd_is_first() && hi.x > 0) {
        for (int k = 0; k < 3; ++k) { atomic_fetch_min_explicit(box + k, lo[k], memory_order_relaxed); atomic_fetch_max_explicit(box + 3 + k, hi[k], memory_order_relaxed); }
    }
}

// ---- quick look (no path tracing) --------------------------------------------------------------
struct Peek { float4 sun; float4 ext; uint4 n; }; // sun direction (towards it), extinction flour/soot, image size
kernel void shade(texture3d<float> q [[texture(0)]], texture3d<float, access::write> out [[texture(1)]], constant Uni &u [[buffer(0)]],
                  constant Peek &k [[buffer(1)]], uint3 id [[thread_position_in_grid]]) {
    float3 n = float3(u.n.xyz), p = (float3(id) * 2.0 + 1.0);
    float tau = 0;
    for (int i = 0; i < 56; ++i) {
        p += k.sun.xyz * 3.0;
        if (any(p < 0) || any(p > n)) break;
        float4 s = q.sample(lin, p / n);
        tau += (s.x * k.ext.x + s.z * k.ext.y) * 3.0 * u.org.w;
    }
    out.write(float4(tau), id);
}
kernel void peek(texture3d<float> q [[texture(0)]], texture3d<float> lit [[texture(1)]], texture2d<float, access::write> out [[texture(2)]],
                 constant Uni &u [[buffer(0)]], constant Peek &k [[buffer(1)]], uint2 id [[thread_position_in_grid]]) {
    float3 n = float3(u.n.xyz);
    float2 uv = (float2(id) + 0.5) / float2(k.n.xy);
    bool top = uv.y < 0.34;                       // a plan view strip above the side view
    float3 g, d;
    float len;
    if (top) { g = float3(uv.x * n.x, n.y, uv.y / 0.34 * n.z); d = float3(0, -1, 0); len = n.y; }
    else { g = float3(uv.x * n.x, (1.0 - (uv.y - 0.34) / 0.66) * n.y, n.z); d = float3(0, 0, -1); len = n.z; }
    float3 c = 0; float t = 1;
    for (float s = 0.5; s < len && t > 0.01; s += 1.0) {
        float3 p = (g + d * s) / n;
        float4 a = q.sample(lin, p);
        float hot = clamp(a.y, 0.0, 1.5), flame = smoothstep(0.10, 0.30, hot);
        float so = a.z + flame * a.x;
        float ext = a.x * k.ext.x + so * k.ext.y;
        float al = 1.0 - exp(-ext * u.org.w);
        float tau = lit.sample(lin, p).x;
        float sun = 0.75 * exp(-tau) + 0.35 * exp(-0.25 * tau) + 0.12 * exp(-0.06 * tau);
        float3 col = float3(1.0, 0.95, 0.88) * sun + float3(0.10, 0.12, 0.16);
        col *= ext > 0 ? (a.x * k.ext.x) / ext : 0;
        float e = pow(hot, 4.0) * so * k.ext.y / max(ext, 1e-4);
        col += e * float3(9.0, 2.9, 0.5);
        c += t * al * col; t *= 1 - al;
    }
    c += t * (top ? float3(0.16, 0.10, 0.07) : float3(0.30, 0.31, 0.30));
    c = c / (1 + 0.6 * c);
    out.write(float4(pow(saturate(c), 1.0 / 2.2), 1), id);
}

kernel void worst(texture3d<float> r [[texture(0)]], device atomic_uint *best [[buffer(0)]], uint3 id [[thread_position_in_grid]]) {
    float m = simd_max(abs(r.read(id).x));
    if (simd_is_first()) atomic_fetch_max_explicit(best, uint(min(m, 4000.0f) * 1000000.0f), memory_order_relaxed);
}
