// Writes every simulation of the film as a job file: node jobs.mjs [name]
import fs from 'fs';
const K = {
  crates: [{ kind: 'box', at: [-0.80, 0.033, -0.055], size: [0.120, 0.033, 0.053], yaw: 0.10 }, { kind: 'box', at: [-0.79, 0.0985, -0.049], size: [0.120, 0.033, 0.053], yaw: -0.22 }, { kind: 'cylinder', at: [-0.794, 0.131, -0.051], size: [0.068, 0.068, 0.068] }],
  basket: [{ kind: 'box', at: [-0.46, 0.041, -0.13], size: [0.130, 0.041, 0.100], yaw: 0.10 }],
  block: [{ kind: 'box', at: [-0.126, 0.05, -0.042], size: [0.089, 0.047, 0.005] }, { kind: 'egg', at: [-0.272, 0.032, -0.10], size: [0.036, 0.032, 0.036] }, { kind: 'egg', at: [0.020, 0.042, -0.052], size: [0.042, 0.030, 0.030] }],
  bowl: [{ kind: 'cylinder', at: [0.080, 0, -0.085], size: [0.084, 0.064, 0.084] }],
  box: [{ kind: 'box', at: [0.315, 0.018, -0.020], size: [0.084, 0.018, 0.059], yaw: -0.14 }, { kind: 'box', at: [0.326, 0.075, -0.088], size: [0.084, 0.050, 0.008], yaw: -0.14 }],
  back: [{ kind: 'cylinder', at: [0.335, 0, -0.235], size: [0.068, 0.165, 0.068] }, { kind: 'cylinder', at: [0.475, 0, -0.270], size: [0.060, 0.170, 0.060] }],
  hob: [{ kind: 'box', at: [0.85, 0.004, 0], size: [0.25, 0.008, 0.262] }, { kind: 'cylinder', at: [0.84, 0, 0], size: [0.038, 0.033, 0.038] }],
};
const pick = (...n) => n.flatMap(k => K[k]);
const detail = { depth: 0.85, size: 0.024, body: 0.8, period: 0.16, level: 2, haze: 0.012, keep: 0.05, edge: 0.14 };
const look = { flour_ext: 350, soot_ext: 200, sun: [-0.55, 0.38, -0.75] };
const air = { gravity: 9.81, load: 0.35, drag: 0.05, wall: 40, confine: 0.25, stir: 4 };
const grains = { count: 60000, band: [0.06, 0.45], speed: 0.3, rate: 20, smallest: 0.00012, largest: 0.0014, skew: 3, follow: 0.005, kick: 0.7, span: 0.45, bounce: 0.35 };
const base = { cell: 0.002, fps: 24, cfl: 2.5, cycles: 2, max_dt: 0.004, max_speed: 14, open: 43 };
const T = (f, s) => f / 24 / s;
const jet = (at, span, radius, vel, seed, t1) => ({ kind: 'flour', at, span, radius, vel, grip: 700, amount: 1, ragged: 0.9, soft: 0.4, seed, t0: 0.0617, t1, ramp: 0.006 });
const wall = (x, extra = {}) => ({ kind: 'flour', at: [x, 0.12, -0.22], span: [0, 0, 0.4], radius: 0.10, vel: [0.7, -0.1, 0], grip: 300, amount: 1, ragged: 0.9, soft: 0.4, seed: 5, t0: -1, t1: 9, ramp: 0.03, ...extra });
export const jobs = {
  burst: { ...base, cells: [512, 224, 320], origin: [-1.0, 0, -0.35], frames: 40, preroll: 0, slowmo: 4.5, max_dt: 0.002, first_speed: 4, air: { ...air, wall: 20, stir: 3 },
    sources: [
      jet([-0.70, 0.050, -0.050], [0.13, 0, 0], 0.054, [0.5, 3.1, 0.1], 5, 0.150), jet([-0.580, 0.040, -0.040], [0, 0, 0.02], 0.046, [3.5, 1.0, 0.4], 6, 0.150),
      jet([-0.68, 0.036, 0.000], [0.09, 0, 0], 0.040, [0.7, 1.1, 2.7], 7, 0.135), jet([-0.655, 0.060, -0.055], [0, 0, 0], 0.044, [-2.2, 1.9, 0.2], 8, 0.125), jet([-0.68, 0.036, -0.100], [0.09, 0, 0], 0.036, [0.5, 1.2, -2.0], 9, 0.125)],
    solids: pick('crates', 'basket'), detail: { ...detail, size: 0.022, period: 0.10 }, grains: { ...grains, count: 80000, band: [0.05, 0.6], speed: 0.5, rate: 90, follow: 0.006, kick: 0.9, span: 0.6, t0: 0.0617 }, look },
  chase: { ...base, cells: [512, 192, 320], origin: [-0.96, 0, -0.35], frames: 66, preroll: 40, slow: [[0, 4.7], [66, 4.0]], air, sources: [wall(-0.86)], solids: pick('basket', 'block'), detail, grains, look: { ...look, longest: 1.02 }, save: { frame: 65, to: 'out/chase.state' } },
  wake: { ...base, cells: [512, 192, 320], origin: [-0.46, 0, -0.35], frames: 58, preroll: 10, slowmo: 3.9, init: 'out/chase.state', air, sources: [wall(-0.36)], solids: pick('block', 'bowl', 'box', 'back'), detail, grains, look: { ...look, longest: 1.02 }, save: { frame: 57, to: 'out/wake.state' } },
  skid: { ...base, cells: [512, 224, 320], origin: [-0.02, 0, -0.35], frames: 208, preroll: 48, slow: [[0, 4.2], [16, 6], [30, 16], [42, 45], [60, 70], [208, 70]], init: 'out/wake.state', air,
    // The crest: the top of the wave is thrown forward, so it hangs over the egg.
    sources: [wall(0.08, { t1: 0.60 }), { kind: 'flour', path: [[0.44, 0.34, 0.225, -0.24], [0.72, 0.62, 0.265, -0.24]], span: [0, 0, 0.42], radius: 0.052, vel: [0.35, 0.30, 0], grip: 120, amount: 1, ragged: 0.95, soft: 0.5, seed: 12, t0: 0.44, t1: 0.72, ramp: 0.04 }],
    solids: pick('box', 'back', 'hob'), detail, grains: { ...grains, count: 90000, rate: 60, band: [0.05, 0.5], kick: 0.9, span: 0.9 }, look: { ...look, longest: 1.02, clip_x: 0.772 }, save: { frame: 207, to: 'out/skid.state' } },
  boom: { ...base, cells: [512, 288, 320], cell: 0.0034, origin: [-0.55, 0, -0.35], frames: 256, preroll: 0, slow: [[0, 4], [24, 5], [60, 9], [110, 11], [256, 13]], max_dt: 0.002, max_speed: 30, first_speed: 2, init: 'out/skid.state',
    air: { gravity: 9.81, load: 0.35, lift: 16, drag: 0.05, wall: 30, confine: 0.35, stir: 3 },
    fire: { rate: 300, heat: 2.6, expand: 9, ignite: 0.18, radiate: 3.4, cool: 0.25, conduct: 0.0020, soot: 0.6, air: 1.6, burnout: 1, soot_fade: 0 },
    sources: [{ kind: 'heat', path: [[0.0, 0.775, 0.055, 0.0], [0.05, 0.665, 0.115, 0.0]], span: [0.02, 0.05, 0], radius: 0.060, amount: 1.0, ragged: 0.5, soft: 0.5, seed: 3, t0: 0.004, t1: 0.090 },
      { kind: 'push', path: [[0.10, 0.50, 0.22, -0.14], [0.50, 0.12, 0.42, -0.14]], span: [0, 0, 0.30], radius: 0.17, vel: [-0.9, 1.3, 0], grip: 14, amount: 1, ragged: 0.8, soft: 0.8, seed: 21, t0: 0.10, t1: 0.50, ramp: 0.06 }],
    solids: pick('basket', 'block', 'bowl', 'box', 'back'), detail: { ...detail, size: 0.034, period: 0.12, heat: 0.45 },
    grains: { count: 45000, band: [0.35, 1.5], speed: 0.6, rate: 30, smallest: 0.00018, largest: 0.0012, skew: 3, follow: 0.010, kick: 0.8, span: 0.55, bounce: 0.4, hot: 1 }, look: { ...look, cell: 0.0034 } },
  // The egg drops into the dusty towel: a ring of flour jumps up out of the hollow and hangs in the sun.
  plop: { ...base, cells: [160, 128, 160], cell: 0.002, origin: [-0.622, 0.048, -0.292], frames: 168, preroll: 0, slowmo: 1.15, max_dt: 0.003, first_speed: 1, max_speed: 5, air: { ...air, load: 0.12, wall: 25, confine: 0.35, stir: 0.35 },
    sources: Array.from({ length: 9 }, (_, i) => { const a = i / 9 * Math.PI * 2 + 0.3, c = Math.cos(a), z = Math.sin(a), k = 0.75 + 0.5 * ((i * 7) % 5) / 5;
      return { kind: 'flour', at: [-0.460 + 0.024 * c, 0.058, -0.130 + 0.022 * z], span: [-0.007 * z, 0, 0.007 * c], radius: 0.0085, vel: [0.70 * k * c, 0.95 * k, 0.62 * k * z], grip: 500, amount: 1.9, ragged: 0.95, soft: 0.5, seed: 40 + i, t0: 0.113, t1: 0.113 + 0.045 * k, ramp: 0.004 }; }),
    solids: [], detail: { ...detail, size: 0.011, period: 0.20, depth: 0.7, haze: 0 }, grains: { ...grains, count: 5000, band: [0.02, 0.6], speed: 0.25, rate: 60, smallest: 0.00008, largest: 0.00045, span: 1.3, t0: 0.11 }, look: { ...look, cell: 0.002 } },
};
const want = process.argv[2];
for (const [k, j] of Object.entries(jobs)) if (!want || want === k) fs.writeFileSync(`${k}.json`, JSON.stringify(j));
