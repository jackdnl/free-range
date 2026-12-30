// Renders Free Range frame by frame in small processes, so baked volumes come and go and any stop can be picked up again.
// node render.mjs JOB [from] [to]   JOB: previs | final
import { spawnSync } from 'child_process'
import fs from 'fs'
import path from 'path'
const ROOT = path.resolve(import.meta.dirname, '../bloodshot')
process.chdir(ROOT)
export const CUT = [['Victims',126],['Burner',78],['Escape',114],['Blade',114],['Bonk',40],['Topple',38],['Burst',40],['Chase',66],['Wake',58],['Skid',42],['Halt',54],['Tremble',36],['Spark',40],['Hush',36],['Ignite',60],['Flight',70],['Fall',54],['Landing',72],['Hatch',270],['Tray',108],['Title',72]]
const VOLUMES = new Set(['Burst','Chase','Wake','Skid','Halt','Tremble','Spark','Hush','Ignite','Flight','Fall','Landing','Hatch','Burner'])
const JOBS = {
  previs: { dir: 'target/previs', size: '640x360', step: 2, negative: false, chunk: 16, plain: 60, bin: 'target/free_range', set: () => ({ spp: 10, bounces: 5 }) },
  final: JSON.parse(fs.existsSync('../render/final.json') ? fs.readFileSync('../render/final.json', 'utf8') : '{}'),
}
const [,, name, a, b] = process.argv
const job = JOBS[name]
if (name === 'final') { const per = job.per; job.set = shot => ({ ...job.base, ...(per[shot] || {}) }) }
const total = CUT.reduce((n, c) => n + c[1], 0)
const lo = a ? +a : 0, hi = b ? +b : total - 1
fs.mkdirSync(job.dir, { recursive: true })
const done = f => { const p = `${job.dir}/f${f}.${job.negative ? 'exr' : 'png'}`; return fs.existsSync(p) && fs.statSync(p).size > 20000 && (!job.negative || fs.existsSync(`${job.dir}/f${f}.png`)) }
const order = job.order || CUT.map(c => c[0])
const starts = {}; { let n = 0; for (const [s, k] of CUT) { starts[s] = [n, k]; n += k } }
const log = fs.createWriteStream(`${job.dir}/log.jsonl`, { flags: 'a' })
let failed = 0
for (const shot of order) {
  const [s0, len] = starts[shot]
  const want = []
  for (let f = s0; f < s0 + len; f += job.step) if (f >= lo && f <= hi && !done(f)) want.push(f)
  const size = VOLUMES.has(shot) ? job.chunk : job.plain
  for (let i = 0; i < want.length; i += size) {
    const part = want.slice(i, i + size)
    if (job.negative) for (const f of part) for (const e of ['exr', 'png']) { const p = `${job.dir}/f${f}.${e}`; if (fs.existsSync(p)) fs.renameSync(p, `${job.dir}/partial_${Date.now()}_f${f}.${e}`) }
    const sets = { shot: 1, ...job.set(shot), v0: part[0], v1: part[part.length - 1] + 1, vstep: job.step }
    const args = ['--stills', job.dir, '--at', part.map(f => 'f' + f).join(','), '--size', job.size, '--scale', job.scale || '1', '--json', ...(job.negative ? ['--negative'] : []), ...(job.extra || []), ...Object.entries(sets).flatMap(([k, v]) => ['--set', `${k}=${v}`])]
    const t0 = Date.now()
    const r = spawnSync(job.bin, args, { env: { ...process.env, BLOODSHOT_DENOISE: 'oidn', ...(job.env || {}), ...(job.masks && VOLUMES.has(shot) ? { BLOODSHOT_AOV_DIR: ROOT + '/' + job.masks, BLOODSHOT_AOV: 'normal' } : {}) }, encoding: 'utf8', maxBuffer: 1 << 26 })
    const s = (Date.now() - t0) / 1000
    const last = (r.stdout || '').trim().split('\n').pop()
    let read = []; try { read = JSON.parse(last).pictures.map(p => +(p.read_ns / 1e9).toFixed(1)) } catch {}
    log.write(JSON.stringify({ shot, from: part[0], to: part[part.length - 1], n: part.length, s: +s.toFixed(1), read, code: r.status, err: r.status ? (r.stderr || '').slice(-400) : undefined }) + '\n')
    console.log(`${new Date().toISOString().slice(11, 19)} ${shot} ${part[0]}..${part[part.length - 1]} ${s.toFixed(0)}s ${(s / part.length).toFixed(1)}s/f code ${r.status}`)
    if (r.status !== 0) { failed++; console.log((r.stderr || r.stdout || '').slice(-600)); if (failed > 12) process.exit(1) }
  }
}
console.log('finished', failed ? `${failed} chunks failed` : 'clean')
if (failed) process.exitCode = 1
