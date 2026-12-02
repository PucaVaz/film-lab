// Gera os PNGs de exemplo desta pasta: node SampleImages/gerar.mjs
// Reaproveita os geradores e o ruído do guide.html, para as imagens baterem com o guia.
import fs from 'node:fs';
import zlib from 'node:zlib';

const dir = new URL('.', import.meta.url).pathname;
const html = fs.readFileSync(dir + '../guide.html', 'utf8');
const src = html.slice(html.indexOf('<script>') + 8, html.indexOf('// ---------- drawing'));
const L = new Function(src + 'return {mk,cl,lumA,mapIm,gray,genNormal,genTerrain,genBin,spNoise,gaussNoise}')();

const crcT = Array.from({length: 256}, (_, n) => { for (let k = 0; k < 8; k++) n = n & 1 ? 0xedb88320 ^ (n >>> 1) : n >>> 1; return n >>> 0; });
const crc = b => { let c = ~0; for (const x of b) c = crcT[(c ^ x) & 255] ^ (c >>> 8); return ~c >>> 0; };
function chunk(type, data) {
  const out = Buffer.alloc(12 + data.length), t = Buffer.from(type);
  out.writeUInt32BE(data.length, 0); t.copy(out, 4); data.copy(out, 8);
  out.writeUInt32BE(crc(Buffer.concat([t, data])), 8 + data.length);
  return out;
}
// 8-bit gray (c = 1) or 24-bit RGB (c = 3), no alpha: the two formats the course asks for.
function png(name, im) {
  const {w, h, c} = im, raw = Buffer.alloc(h * (w * c + 1));
  for (let y = 0; y < h; y++) for (let i = 0; i < w * c; i++) raw[y * (w * c + 1) + 1 + i] = Math.round(L.cl(im.d[y * w * c + i]));
  const hdr = Buffer.alloc(13);
  hdr.writeUInt32BE(w, 0); hdr.writeUInt32BE(h, 4); hdr[8] = 8; hdr[9] = c == 1 ? 0 : 2;
  fs.writeFileSync(dir + name, Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', hdr), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]));
  console.log(name, `${w}x${h}`, c == 1 ? 'cinza' : 'RGB');
}
const fill = (w, h, c, f) => { const im = L.mk(w, h, c); for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) { const v = f(x, y); for (let k = 0; k < c; k++) im.d[(y * w + x) * c + k] = c == 1 ? v : v[k]; } return im; };
const upscale = (im, s) => fill(im.w * s, im.h * s, im.c, (x, y) => { const i = (Math.floor(y / s) * im.w + Math.floor(x / s)) * im.c; return im.c == 1 ? im.d[i] : [...im.d.slice(i, i + 3)]; });

const S = 512, pais = L.genNormal(S), bin = L.genBin();
const paisCinza = L.gray(pais, L.lumA(pais));
png('paisagem_rgb.png', pais);
png('paisagem_cinza.png', paisCinza);
png('paisagem_escura_cinza.png', L.mapIm(paisCinza, r => 40 + 0.35 * 255 * Math.pow(r / 255, 2.2)));
png('paisagem_sal_pimenta_30.png', L.spNoise(pais, 0.15, 0.15, 1));
png('paisagem_ruido_gaussiano.png', L.gaussNoise(pais, 0, 25, 1));
png('terreno_rgb.png', L.genTerrain(S));
png('matriz_binaria_32.png', bin);
png('matriz_binaria_256.png', upscale(bin, 8));
png('matriz_binaria_sal_pimenta.png', upscale(L.spNoise(bin, 0.1, 0.1, 2), 8));
png('degrade_cinza.png', fill(256, 64, 1, x => x));
png('aneis_cinza.png', fill(256, 256, 1, (x, y) => 127.5 + 127.5 * Math.cos(((x - 128) ** 2 + (y - 128) ** 2) * Math.PI / 512)));
png('circulo_cores_rgb.png', fill(256, 256, 3, (x, y) => {
  const dx = x - 128, dy = y - 128, s = Math.min(1, Math.hypot(dx, dy) / 120), H = (Math.atan2(dy, dx) * 180 / Math.PI + 360) % 360;
  const f = n => { const k = (n + H / 60) % 6; return 255 * (1 - s * Math.max(0, Math.min(k, 4 - k, 1))); };
  return [f(5), f(3), f(1)];
}));
