// sounds.mjs : cut the CC0 one-shots and the public-domain recordings to 48 kHz WAV for the film.
import { execFileSync } from 'node:child_process'
import { mkdirSync, readdirSync, statSync, existsSync, writeFileSync } from 'node:fs'
import path from 'node:path'
const ART = path.resolve(import.meta.dirname, '../bloodshot/assets/free_range'), SRC = path.resolve(import.meta.dirname, 'originals'), OUT = `${ART}/sound`
mkdirSync(OUT, { recursive: true })
const files = {}
const walk = d => { for (const f of readdirSync(d)) { const p = path.join(d, f); if (statSync(p).isDirectory()) walk(p); else (files[f] ??= []).push(p) } }
walk(SRC)
const pick = (n, pack = '') => { const hit = (files[n] ?? []).filter(p => p.includes(pack)); if (hit.length < 1) throw new Error('no ' + n); return hit[0] }
const ff = a => execFileSync('ffmpeg', ['-v', 'error', '-y', ...a])
const peak = f => { const b = execFileSync('ffmpeg', ['-v', 'error', '-i', f, '-f', 'f32le', '-ar', '48000', '-'], { maxBuffer: 1 << 29 }); const x = new Float32Array(b.buffer, b.byteOffset, b.byteLength >> 2); let p = 0; for (const v of x) p = Math.max(p, Math.abs(v)); return p }
const shot = (name, src, { pack = '', from = 0, to = 99, hp = 0, lp = 0, out = 0.02 } = {}) => {
  const p = pick(src, pack), tmp = `${OUT}/.tmp.wav`
  const f = [`atrim=${from}:${to}`, 'asetpts=PTS-STARTPTS', 'aformat=channel_layouts=mono', 'aresample=48000']
  if (hp) f.push(`highpass=f=${hp}:p=2`); if (lp) f.push(`lowpass=f=${lp}:p=2`)
  ff(['-i', p, '-af', f.join(','), '-c:a', 'pcm_f32le', tmp])
  const g = 0.891 / peak(tmp), d = +execFileSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'csv=p=0', tmp]).toString()
  ff(['-i', tmp, '-af', `volume=${g},afade=t=in:d=0.001,afade=t=out:st=${Math.max(0, d - out)}:d=${out}`, '-c:a', 'pcm_s16le', `${OUT}/${name}.wav`])
}
const K = 'kenney', B = 'breaking_and_falling', W = 'wood-metal', V = 'v2', A = '100-CC0-SFX_0', C = 'bang'
for (let i = 0; i < 5; i++) shot(`wood_${i}`, `impact_wood_light_00${i}.ogg`, { pack: K })
shot('stone_0', 'bfh1_rock_hit_01.ogg', { pack: B }); shot('stone_1', 'bfh1_rock_falling_07.ogg', { pack: B })
shot('stone_2', 'sfx100v2_stones_03.ogg', { pack: V }); shot('stone_3', 'bfh1_rock_falling_04.ogg', { pack: B })
shot('thud_0', 'impact_soft_heavy_001.ogg', { pack: K }); shot('thud_1', 'impact_punch_heavy_000.ogg', { pack: K }); shot('thud_2', 'impact_plank_medium_004.ogg', { pack: K })
shot('bonk_0', 'wooden_01.ogg', { pack: A }); shot('bonk_1', 'wooded_box_open.ogg', { pack: A })
shot('creak_0', 'door_01.ogg', { pack: A, hp: 150 }); shot('creak_1', 'door_02.ogg', { pack: A, hp: 150 })
shot('squeak_0', 'wood_squeak_01.ogg', { pack: W }); shot('squeak_1', 'wood_squeak_02.ogg', { pack: W })
shot('paper_0', 'paper_02.ogg', { pack: A, hp: 200 }); shot('paper_1', 'paper_04.ogg', { pack: A, hp: 200 })
shot('dishes_0', 'dishes_01.ogg', { pack: A }); shot('dishes_1', 'dishes_03.ogg', { pack: A }); shot('dishes_2', 'dishes_04.ogg', { pack: A })
shot('plate_0', 'impact_plate_medium_000.ogg', { pack: K }); shot('plate_1', 'impact_plate_heavy_002.ogg', { pack: K }); shot('plate_2', 'impact_plate_light_002.ogg', { pack: K })
shot('crunch_0', 'wood_breaking_02.ogg', { pack: W }); shot('crunch_1', 'bfh1_wood_breaking_03.ogg', { pack: B }); shot('crunch_2', 'bfh1_rock_breaking_02.ogg', { pack: B })
shot('crack_0', 'wood_cracking_02.ogg', { pack: W, hp: 250 }); shot('crack_1', 'wood_cracking_03.ogg', { pack: W }); shot('crack_2', 'wood_cracking_04.ogg', { pack: W, hp: 250 }); shot('crack_3', 'bfh1_wood_breaking_01.ogg', { pack: B })
shot('chips_0', 'bfh1_rock_falling_09.ogg', { pack: B }); shot('chips_1', 'bfh1_rock_falling_05.ogg', { pack: B }); shot('chips_2', 'bfh1_rock_falling_06.ogg', { pack: B })
shot('wire_0', 'metal_spring_01.ogg', { pack: W, hp: 300 }); shot('wire_1', 'metal_spring_02.ogg', { pack: W, hp: 300 })
shot('ting', 'bell_03.ogg', { pack: A, hp: 400 }); shot('ting_1', 'bell_01.ogg', { pack: A, hp: 400 })
shot('click_0', 'switch_01.ogg', { pack: A }); shot('click_1', 'sfx100v2_switch_01.ogg', { pack: V }); shot('click_2', 'sfx100v2_switch_02.ogg', { pack: V })
shot('cannon_0', 'cannon_01.ogg', { pack: C }); shot('cannon_1', 'cannon_02.ogg', { pack: C }); shot('thunder', 'sfx100v2_thunder_01.ogg', { pack: V, out: 0.4 })
shot('lid', 'metal_falling_01.ogg', { pack: W, hp: 120 }); shot('tin', 'impact_tin_medium_003.ogg', { pack: K }); shot('pan', 'metal_08.ogg', { pack: A })
shot('pop_0', 'plop_01.ogg', { pack: A }); shot('pop_1', 'plop_02.ogg', { pack: A })
shot('air', 'sfx100v2_air_01.ogg', { pack: V, hp: 120, out: 0.2 })
shot('key', 'sfx100v2_misc_29.ogg', { pack: V }); shot('slam_0', 'slam_02.ogg', { pack: A }); shot('slam_1', 'wood_slam_04.ogg', { pack: W })
shot('snow_0', 'footstep_snow_000.ogg', { pack: K }); shot('snow_1', 'footstep_snow_001.ogg', { pack: K }); shot('snow_2', 'footstep_snow_002.ogg', { pack: K })
// three real chick peeps, freed from the hiss around them
const peeps = pick('Peeps.ogg'), clean = `${OUT}/.tmp.wav`
ff(['-i', peeps, '-af', 'aresample=48000,highpass=f=1500:p=2,afftdn=nr=24:nf=-38:tn=0', '-c:a', 'pcm_f32le', clean])
for (const [i, a, b] of [[0, 0.068, 0.215], [1, 0.292, 0.405], [2, 0.517, 0.640]]) {
  const cut = `${OUT}/.cut.wav`; ff(['-ss', String(a), '-to', String(b), '-i', clean, '-c:a', 'pcm_f32le', cut])
  ff(['-i', cut, '-af', `volume=${0.891 / peak(cut)},afade=t=in:d=0.006,afade=t=out:st=${b - a - 0.035}:d=0.035`, '-c:a', 'pcm_s16le', `${OUT}/peep_${i}.wav`])
}
// music: rough excerpts, the film places them to the sample
const cut = (name, rec, from, to) => ff(['-ss', String(from), '-to', String(to), '-i', `${SRC}/music/${rec}.flac`, '-ar', '48000', '-ac', '2', '-c:a', 'pcm_s24le', `${OUT}/${name}.wav`])
cut('morning', 'morning', 0, 9); cut('swell', 'morning', 49, 60); cut('creep', 'mountain_king', 4, 17); cut('storm', 'mountain_king', 101, 113); cut('finish', 'mountain_king', 144, 160)
execFileSync('rm', ['-f', `${OUT}/.tmp.wav`, `${OUT}/.cut.wav`])
console.log(readdirSync(OUT).length, 'files', execFileSync('du', ['-sh', OUT]).toString().trim())
// birds outside the window (OpenGameArt, CC0): isaiah658 "Ambient Bird Sounds", syncopika "Bird chirping sounds"
const bird = (name, src, af) => ff(['-i', pick(src), '-af', `aresample=48000,${af}`, '-ar', '48000', '-ac', '2', '-c:a', 'pcm_s16le', `${OUT}/${name}.wav`])
bird('sparrows', 'birds-isaiah658.ogg', 'highpass=f=1200:p=2')
bird('thrush', 'birdchirping071414.wav', 'highpass=f=1700:p=2')
