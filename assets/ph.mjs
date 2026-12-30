// Fetch CC0 assets from Poly Haven. usage: node ph.mjs DEST model|texture|hdri RES id...
import fs from 'fs'; import path from 'path';
const [dest, kind, res, ...ids] = process.argv.slice(2);
const UA = { headers: { 'User-Agent': 'asset-fetch/1.0' } };
async function get(url, out) {
  if (fs.existsSync(out) && fs.statSync(out).size > 0) return;
  fs.mkdirSync(path.dirname(out), { recursive: true });
  for (let k = 0; k < 4; k++) { try { const r = await fetch(url, UA); if (!r.ok) throw new Error(r.status + ' ' + url); fs.writeFileSync(out + '.part', Buffer.from(await r.arrayBuffer())); fs.renameSync(out + '.part', out); return; } catch (e) { if (k == 3) throw e; await new Promise(q => setTimeout(q, 800 * (k + 1))); } }
}
let total = 0;
for (const id of ids) {
  const f = await (await fetch('https://api.polyhaven.com/files/' + id, UA)).json();
  if (kind == 'model') {
    const e = (f.gltf[res] || f.gltf['2k'] || f.gltf['1k']).gltf; const d = path.join(dest, id);
    await get(e.url, path.join(d, id + '.gltf'));
    await Promise.all(Object.entries(e.include).map(([p, x]) => get(x.url, path.join(d, p))));
  } else if (kind == 'texture') {
    const d = path.join(dest, id); const want = { Diffuse: 'diff', nor_gl: 'nor', Rough: 'rough', AO: 'ao', Displacement: 'disp', Metal: 'metal', Translucent: 'trans' };
    for (const [k, n] of Object.entries(want)) if (f[k] && f[k][res]) { const ext = f[k][res].jpg ? 'jpg' : 'png'; await get(f[k][res][ext].url, path.join(d, n + '.' + ext)); }
    if (f.Displacement && f.Displacement[res] && f.Displacement[res].png) await get(f.Displacement[res].png.url, path.join(d, 'disp16.png'));
  } else { await get(f.hdri[res].hdr.url, path.join(dest, id + '_' + res + '.hdr')); }
  const sz = fs.readdirSync(dest, { recursive: true }).map(x => path.join(dest, x)).filter(x => x.includes(id) && fs.statSync(x).isFile()).reduce((a, x) => a + fs.statSync(x).size, 0); total += sz;
  console.log(id, (sz / 1e6).toFixed(1) + ' MB');
}
console.log('total', (total / 1e6).toFixed(0) + ' MB');
