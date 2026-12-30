// Turns the finished negatives of Free Range into the film.
// node finish.mjs steady [from] [to]        a master folder: the flour shots with their simmer taken out, the rest as rendered
// node finish.mjs print DIR [from] [to]     every frame in the master folder, as 16-bit pictures in DIR
// node finish.mjs encode DIR OUT.mp4 [WAV]  the pictures and the soundtrack as one H.264 film
import { spawnSync } from 'child_process'
import fs from 'fs'
import path from 'path'
const ROOT = path.resolve(import.meta.dirname, '../bloodshot')
process.chdir(ROOT)
const CUT = [['Victims', 126], ['Burner', 78], ['Escape', 114], ['Blade', 114], ['Bonk', 40], ['Topple', 38], ['Burst', 40], ['Chase', 66], ['Wake', 58], ['Skid', 42], ['Halt', 54], ['Tremble', 36], ['Spark', 40], ['Hush', 36], ['Ignite', 60], ['Flight', 70], ['Fall', 54], ['Landing', 72], ['Hatch', 270], ['Tray', 108], ['Title', 72]]
const FRAMES = CUT.reduce((n, c) => n + c[1], 0)
// The shots with flour in the air, sixteen to twenty-four paths a pixel: these are averaged along the motion.
const CLOUDS = new Set(['Burst', 'Chase', 'Wake', 'Skid', 'Halt', 'Tremble', 'Spark', 'Hush', 'Ignite', 'Flight', 'Fall', 'Landing'])
const RAW = 'target/negative', MASKS = 'target/masks', MASTER = 'target/master'
const run = (bin, args, cwd = ROOT) => {
  const r = spawnSync(bin, args, { cwd, encoding: 'utf8', maxBuffer: 1 << 26 })
  if (r.status !== 0) { console.log((r.stderr || r.stdout || '').slice(-1500)); process.exit(1) }
  return r
}
const [,, step, a, b, c] = process.argv
if (step === 'steady') {
  const lo = a ? +a : 0, hi = b ? +b : FRAMES - 1, to = `${MASTER}/${RAW}`
  fs.mkdirSync(to, { recursive: true })
  if (!fs.existsSync(`${MASTER}/assets`)) fs.symlinkSync(`${ROOT}/assets`, `${MASTER}/assets`)
  let start = 0, kept = 0, cleaned = 0
  for (const [shot, length] of CUT) {
    const first = start, last = start + length - 1; start += length
    const from = Math.max(first, lo), until = Math.min(last, hi)
    if (from > until) continue
    if (CLOUDS.has(shot)) {
      const t0 = Date.now()
      const r = run('../render/steady', [RAW, to, first, last, from, until, 2, 9, 16, MASKS])
      const mean = [...r.stdout.matchAll(/averaged ([\d.]+)/g)].reduce((s, m, _, all) => s + +m[1] / all.length, 0)
      console.log(`${shot} ${from}..${until} ${mean.toFixed(2)} frames averaged, ${((Date.now() - t0) / 1000).toFixed(0)}s`)
      cleaned += until - from + 1
    } else for (let f = from; f <= until; f++) {
      const at = `${to}/f${f}.exr`, own = fs.statSync(`${RAW}/f${f}.exr`)
      if (!fs.existsSync(at)) fs.linkSync(`${RAW}/f${f}.exr`, at)
      else if (fs.statSync(at).ino !== own.ino) { fs.linkSync(`${RAW}/f${f}.exr`, `${at}.new`); fs.renameSync(`${at}.new`, at) }
      kept++
    }
  }
  console.log(`${cleaned} frames steadied, ${kept} as rendered`)
} else if (step === 'print') {
  const dir = path.resolve(a)
  fs.mkdirSync(dir, { recursive: true })
  const lo = b ? +b : 0, hi = c ? +c : FRAMES - 1
  const want = []
  let missing = 0
  for (let f = lo; f <= hi; f++) if (fs.existsSync(`${MASTER}/${RAW}/f${f}.exr`)) want.push(f); else missing++
  const t0 = Date.now()
  for (let i = 0; i < want.length; i += 256) {
    const part = want.slice(i, i + 256)
    run(`${ROOT}/target/free_range`, ['--stills', dir, '--at', part.map(f => 'f' + f).join(','), '--size', '1920x1080', '--scale', '2', '--json', '--set', 'shot=2'], `${ROOT}/${MASTER}`)
  }
  console.log(`${want.length} frames printed in ${((Date.now() - t0) / 1000).toFixed(0)}s, ${missing} without a negative`)
} else if (step === 'encode') {
  for (let f = 0; f < FRAMES; f++) if (!fs.existsSync(`${a}/f${f}.png`)) { console.log(`frame ${f} is missing`); process.exit(1) }
  const wav = c || 'target/free_range.wav'
  // Apple's AAC encoder keeps the peaks of the master; the one in ffmpeg overshoots them by most of a decibel.
  // 16-bit pictures go to 8 bits once, here, with the error spread over the neighbours so gradients do not band.
  run('ffmpeg', ['-v', 'error', '-y', '-framerate', '24', '-start_number', '0', '-i', `${a}/f%d.png`, '-i', wav,
    '-vf', 'scale=in_range=pc:out_range=tv:out_color_matrix=bt709:flags=lanczos+accurate_rnd+full_chroma_int+full_chroma_inp:sws_dither=ed,format=yuv420p,setparams=range=tv:color_primaries=bt709:color_trc=bt709:colorspace=bt709',
    '-c:v', 'libx264', '-preset', 'veryslow', '-crf', '11', '-maxrate', '100M', '-bufsize', '150M', '-profile:v', 'high', '-level', '5.1', '-g', '48', '-tune', 'film',
    '-color_primaries', 'bt709', '-color_trc', 'bt709', '-colorspace', 'bt709', '-color_range', 'tv',
    '-c:a', 'aac_at', '-b:a', '320k', '-ar', '48000', '-frames:v', String(FRAMES), '-movflags', '+faststart', b])
  console.log(`${b} ${(fs.statSync(b).size / 1e6).toFixed(1)} MB`)
} else console.log('steady [from] [to] | print DIR [from] [to] | encode DIR OUT.mp4 [WAV]')
