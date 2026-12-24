// Synthesizes the whole soundtrack (music and effects) from scratch, so there is nothing to license.
import {writeFileSync} from 'node:fs';
import {EVENTS, FPS, TOTAL, S} from '../src/timing.ts';
import type {Event} from '../src/timing.ts';

const SR = 48000;
const LEN = Math.ceil((TOTAL / FPS) * SR);
const TAU = Math.PI * 2;
let seed = 7;
const rnd = () => { seed = (seed * 1664525 + 1013904223) >>> 0; return seed / 4294967296; };
const noise = () => rnd() * 2 - 1;
const hz = (midi: number) => 440 * 2 ** ((midi - 69) / 12);
const at = (frame: number) => Math.round((frame / FPS) * SR);

type Bus = {l: Float32Array; r: Float32Array};
const bus = (): Bus => ({l: new Float32Array(LEN), r: new Float32Array(LEN)});
const drums = bus(), tonal = bus(), fx = bus(), verb = bus();

function put(b: Bus, start: number, dur: number, gain: number, pan: number, send: number, fn: (t: number, i: number) => number) {
  const n = Math.floor(dur * SR), gl = gain * Math.cos(((pan + 1) * Math.PI) / 4) * 1.414, gr = gain * Math.sin(((pan + 1) * Math.PI) / 4) * 1.414;
  for (let i = 0; i < n && start + i < LEN; i++) {
    if (start + i < 0) continue;
    const v = fn(i / SR, i) * Math.min(1, (n - i) / 96);
    b.l[start + i] += v * gl; b.r[start + i] += v * gr;
    if (send) { verb.l[start + i] += v * gl * send; verb.r[start + i] += v * gr * send; }
  }
}
/** State variable filter; returns low, band and high. */
function svf() {
  let lo = 0, bd = 0;
  return (x: number, fc: number, q: number) => {
    const g = Math.tan((Math.PI * Math.min(fc, 20000)) / SR), k = 1 / q, a = 1 / (1 + g * (g + k));
    const hp = (x - (g + k) * bd - lo) * a, v1 = g * hp, bp = v1 + bd; bd = bp + v1;
    const v2 = g * bp, lp = v2 + lo; lo = lp + v2;
    return {lp, bp, hp};
  };
}
const saw = (p: number) => 2 * (p - Math.floor(p + 0.5));

// ---------------------------------------------------------------- drums
const kick = (f: number, g = 1) => { let p = 0; put(drums, at(f), 0.34, 0.95 * g, 0, 0, (t) => { p += (47 + 130 * Math.exp(-t * 38)) / SR; return Math.tanh(1.7 * Math.sin(TAU * p)) * Math.exp(-t * 8.5) + noise() * 0.25 * Math.exp(-t * 500); }); };
const clap = (f: number, g = 1) => { const F = svf(); put(drums, at(f), 0.28, 0.85 * g, 0.05, 0.22, (t) => { const e = [0, 0.011, 0.023].reduce((a, d) => a + (t >= d ? Math.exp(-(t - d) * 170) : 0), 0) * 0.6 + (t > 0.03 ? Math.exp(-(t - 0.03) * 21) * 0.6 : 0); return F(noise(), 1500, 1.1).bp * e; }); };
const snap = (f: number, g = 1) => { const F = svf(); put(drums, at(f), 0.16, 1.1 * g, -0.1, 0.4, (t) => F(noise(), 2300, 4).bp * Math.exp(-t * 60)); };
const hat = (f: number, g = 1, open = false) => { const F = svf(); put(drums, at(f), open ? 0.24 : 0.06, 0.24 * g, 0.22, 0.03, (t) => F(noise(), 8200, 0.9).hp * Math.exp(-t * (open ? 15 : 85))); };
const shaker = (f: number, g = 1) => { const F = svf(); put(drums, at(f), 0.08, 0.2 * g, -0.35, 0, (t) => F(noise(), 5600, 1.6).bp * Math.min(1, t * 70) * Math.exp(-t * 42)); };
const snare = (f: number, g = 1) => { const F = svf(); put(drums, at(f), 0.16, 0.5 * g, 0, 0.12, (t) => F(noise(), 2600, 0.7).bp * Math.exp(-t * 28) + 0.5 * Math.sin(TAU * 195 * t) * Math.exp(-t * 34)); };
const bongo = (f: number, m: number, g = 1, pan = 0.3) => { let p = 0; put(drums, at(f), 0.2, 0.4 * g, pan, 0.12, (t) => { p += (hz(m) * (1 + 0.35 * Math.exp(-t * 60))) / SR; return Math.sin(TAU * p) * Math.exp(-t * 21); }); };
const crash = (f: number, g = 1) => { const F = svf(); put(drums, at(f), 1.7, 0.3 * g, -0.1, 0.25, (t) => F(noise(), 5200, 0.6).hp * Math.exp(-t * 2.7)); };

// ---------------------------------------------------------------- tones
const bass = (f: number, m: number, frames: number, g = 1) => {
  const F = svf(), fr = hz(m), d = frames / FPS; let p = 0;
  put(tonal, at(f), d + 0.05, 0.21 * g, 0, 0, (t) => { p += fr / SR; const env = Math.min(1, t * 400) * (t < d ? 1 : Math.exp(-(t - d) * 110)); return (F(saw(p) + 0.5 * saw(p * 1.004), 170 + 1700 * Math.exp(-t * 17), 1.9).lp * 0.8 + 0.75 * Math.sin(TAU * p)) * env; });
};
const stab = (f: number, notes: number[], g = 1, len = 0.2) => notes.forEach((m, i) => {
  const F = svf(), fr = hz(m); let a = rnd(), b = rnd(), c = rnd();
  put(tonal, at(f), len + 0.2, 0.15 * g, (i / Math.max(1, notes.length - 1) - 0.5) * 1.1, 0.24, (t) => { a += fr / SR; b += (fr * 1.006) / SR; c += (fr * 0.994) / SR; return F(saw(a) + saw(b) + saw(c), 700 + 4200 * Math.exp(-t * 13), 1.1).lp * Math.min(1, t * 300) * (t < len ? 1 : Math.exp(-(t - len) * 34)); });
});
const mallet = (f: number, m: number, g = 1, pan = 0) => {
  const fr = hz(m);
  const hit = (d: number, gg: number, pp: number) => put(tonal, at(f + d), 0.55, 0.34 * g * gg, pp, 0.26, (t) => (Math.sin(TAU * fr * t + 1.5 * Math.exp(-t * 34) * Math.sin(TAU * fr * 4 * t)) + 0.24 * Math.sin(TAU * fr * 3.93 * t) * Math.exp(-t * 22)) * Math.exp(-t * 8.5) * Math.min(1, t * 900));
  hit(0, 1, pan); hit(22.5, 0.32, 0.6); hit(45, 0.13, -0.6);
};

// ---------------------------------------------------------------- song: Dm9, G13, Cmaj9, A7#5
const CH = [{b: 38, n: [60, 64, 65, 69]}, {b: 43, n: [59, 64, 65, 69]}, {b: 36, n: [59, 62, 64, 67]}, {b: 45, n: [61, 65, 67, 72]}];
// The hook, as [16th in a two-bar phrase, note].
const HOOK: [number, number][] = [[0, 81], [3, 81], [6, 84], [8, 81], [11, 79], [14, 76], [16, 79], [19, 79], [22, 81], [24, 79], [27, 76], [30, 74]];
const HOOK2: [number, number][] = [[0, 76], [3, 79], [6, 83], [8, 79], [11, 76], [14, 74], [16, 77], [19, 79], [22, 81], [24, 85], [27, 81], [30, 79]];
const Q = 7.5; // frames in a 16th

function groove(bar: number, {lead = true, full = true, chord = bar % 4} = {}) {
  const o = bar * 120, c = CH[chord];
  for (let b = 0; b < 4; b++) { kick(o + b * 30); hat(o + b * 30 + 15, 1, true); if (b % 2) { clap(o + b * 30); snap(o + b * 30, 0.5); } }
  for (let s = 0; s < 16; s++) { shaker(o + s * Q + (s % 2 ? 0.9 : 0), s % 4 === 2 ? 1 : 0.6); if (full && s % 2) hat(o + s * Q + 0.9, 0.4); }
  if (full) ([[3, 62], [6, 67], [7, 67], [11, 62], [14, 69], [15, 65]] as const).forEach(([s, m], i) => bongo(o + s * Q, m, 0.75, i % 2 ? 0.45 : -0.45));
  ([[0, 0, 2], [3, 12, 1], [4, 0, 1], [6, 12, 2], [8, 0, 1], [10, 7, 1], [11, 12, 2], [14, 10, 1], [15, 12, 1]] as const).forEach(([s, iv, l]) => bass(o + s * Q, c.b + iv, l * Q * 0.85));
  [2, 5, 10, 13].forEach((s, i) => stab(o + s * Q, c.n, i % 2 ? 0.8 : 1, i === 1 ? 0.2 : 0.09));
  if (lead) (chord < 2 ? HOOK : HOOK2).filter(([s]) => (chord % 2 ? s >= 16 : s < 16)).forEach(([s, m], i) => mallet(o + (s % 16) * Q, m, 1, i % 2 ? 0.25 : -0.25));
}
const fill = (from: number, n: number, step: number) => { for (let i = 0; i < n; i++) snare(from + i * step, 0.35 + (0.75 * i) / n); };

// Bar 0: a sneaky, bouncy intro. Bar 1: the build, under the chomping.
[0, 30, 60, 90].forEach((f, i) => { kick(f, 0.8); if (i % 2) snap(f, 1.2); bass(f, 38, 9); bass(f + 15, 50, 6); mallet(f, [74, 77, 76, 72][i], 0.8); mallet(f + 22.5, [77, 81, 79, 76][i], 0.65, 0.4); });
for (let i = 0; i < 16; i++) shaker(i * Q, 0.8);
[120, 150, 180, 210].forEach((f, i) => { kick(f, 0.8); bass(f, 45, 8); bass(f + 15, 45 + [12, 12, 13, 15][i], 6); });
fill(120, 6, 15); fill(210, 3, 7.5);

crash(S.drop); for (let b = 2; b <= 12; b++) if (b !== 11 && b !== 12) groove(b, {chord: (b - 2) % 4, lead: b !== 4 && b !== 5, full: b !== 4});
crash(S.type, 0.7); crash(S.menu, 0.7); crash(S.cols, 0.7); crash(S.spaces, 0.8);
fill(690, 4, 7.5); fill(930, 4, 7.5); fill(1290, 4, 7.5);
// Bar 11: everything stops for "No account. No cloud. No subscription."
[[1320, 0], [1350, 1], [1380, 2]].forEach(([f, i]) => { kick(f, 1.1); clap(f); stab(f, [CH[i].b + 12, ...CH[i].n], 1.7, 0.24); bass(f, CH[i].b, 14, 1.3); });
snap(1410, 1.2); snap(1425, 1.2);
// Bar 12: build again.
crash(1440, 0.6);
[1440, 1470, 1500, 1530].forEach((f, i) => { kick(f); bass(f, 45, 8); bass(f + 15, 57, 6); stab(f + 15, CH[3].n, 0.9, 0.1); mallet(f, [81, 85, 88, 91][i], 0.9); mallet(f + 15, [85, 88, 91, 93][i], 0.7, 0.4); });
for (let i = 0; i < 16; i++) shaker(1440 + i * Q, 0.8);
fill(1500, 4, 7.5); fill(1530, 7, 3.75);
// Bars 13 and 14: the hook in full, then one last hit.
crash(S.cta, 1.1); groove(13, {chord: 0}); groove(14, {chord: 1});
fill(1770, 4, 7.5);
kick(S.end, 1.1); clap(S.end); crash(S.end, 0.9); bass(S.end, 36, 34, 1.2); stab(S.end, [60, 64, 67, 71, 74], 1.5, 0.5); mallet(S.end, 84, 1.2); mallet(S.end, 91, 0.8, 0.3);

// ---------------------------------------------------------------- effects
const play: Record<Event['s'], (e: Required<Event>) => void> = {
  // A crunch: crackling grains over a jaw thump, then a small second crackle as the teeth part.
  chomp: ({f, gain, pitch, pan}) => {
    const s = at(f), crack = (t0: number, n: number, span: number, g: number) => {
      for (let i = 0; i < n; i++) { const F = svf(), fc = (700 + rnd() ** 1.6 * 5200) * pitch, d = 90 + rnd() * 260, off = t0 + rnd() ** 1.5 * span; put(fx, s + Math.round(off * SR), 0.05, g * (0.5 + rnd() * 0.8), pan + noise() * 0.2, 0.05, (t) => F(noise(), fc, 2.4).bp * Math.exp(-t * d)); }
    };
    crack(0, 16, 0.075, 0.95 * gain); crack(0.09, 8, 0.05, 0.42 * gain);
    let p = 0; put(fx, s, 0.13, 0.75 * gain, pan * 0.5, 0, (t) => { p += (85 + 240 * Math.exp(-t * 45)) * pitch / SR; return Math.sin(TAU * p) * Math.exp(-t * 27); });
  },
  gulp: ({f, gain}) => { let p = 0; put(fx, at(f), 0.16, 0.65 * gain, 0, 0.12, (t) => { p += (150 + 520 * (t / 0.16) ** 2.4) / SR; return Math.sin(TAU * p + 0.6 * Math.sin(TAU * p * 2)) * Math.sin((Math.PI * t) / 0.16); }); },
  pop: ({f, gain, pitch, pan}) => { let p = 0; put(fx, at(f), 0.09, 0.42 * gain, pan, 0.14, (t) => { p += (380 + 900 * Math.min(1, t / 0.045)) * pitch / SR; return Math.sin(TAU * p) * Math.exp(-t * 42) * Math.min(1, t * 1500); }); },
  inflate: ({f, len, gain}) => { let p = 0; const d = len / FPS, F = svf(); put(fx, at(f), d, 0.16 * gain, 0, 0.08, (t) => { const u = t / d, puff = 0.55 + 0.45 * Math.sin(TAU * 5 * t); p += (190 + 620 * u * u + 26 * Math.sin(TAU * 19 * t)) / SR; return (Math.tanh(2.2 * Math.sin(TAU * p)) * 0.45 + F(noise(), 900 + 2600 * u, 1.4).bp * 0.9) * puff * Math.min(1, t * 9) * Math.min(1, (d - t) * 26); }); },
  key: ({f, gain, pitch, pan}) => { const F = svf(); put(fx, at(f), 0.05, 0.75 * gain, pan, 0.03, (t) => F(noise(), 2500 * pitch, 3).bp * Math.exp(-t * 190) + 0.35 * Math.sin(TAU * 240 * pitch * t) * Math.exp(-t * 110)); },
  click: ({f, gain}) => [0, 0.055].forEach((d, i) => { const F = svf(); put(fx, at(f) + Math.round(d * SR), 0.03, (i ? 0.7 : 1.2) * gain, 0, 0.03, (t) => F(noise(), i ? 3900 : 3000, 3).bp * Math.exp(-t * 260)); }),
  whoosh: ({f, len, gain}) => { const F = svf(), d = len / FPS + 0.12; put(fx, at(f), d, 0.75 * gain, 0, 0.1, (t) => { const u = t / d; return F(noise(), 350 + 4200 * Math.sin(Math.PI * u * 0.75) ** 2, 1.5).bp * Math.sin(Math.PI * u) ** 2; }); },
  slice: ({f, gain, pitch}) => { const F = svf(); put(fx, at(f - 3), 0.12, 0.9 * gain, 0, 0.12, (t) => F(noise(), 2400 + 38000 * t, 2.2).bp * Math.sin((Math.PI * t) / 0.12)); play.pop({f, s: 'pop', gain: 1.1, pitch, pan: 0, len: 0}); },
  tick: ({f, gain, pitch}) => put(fx, at(f), 0.5, 0.26 * gain, 0.15, 0.3, (t) => { const h = 1174.7 * pitch; return (Math.sin(TAU * h * t) + 0.4 * Math.sin(TAU * h * 2.76 * t) * Math.exp(-t * 20)) * Math.exp(-t * 12); }),
  slam: ({f, gain}) => { const F = svf(); let p = 0; put(fx, at(f), 0.5, 0.7 * gain, 0, 0.1, (t) => { p += (40 + 95 * Math.exp(-t * 18)) / SR; return Math.sin(TAU * p) * Math.exp(-t * 7) * 0.8 + F(noise(), 900, 0.7).lp * Math.exp(-t * 30); }); },
  sparkle: ({f, gain}) => [86, 91, 95, 98, 103].forEach((m, i) => put(fx, at(f + i * 3.2), 0.7, 0.12 * gain, i / 4 - 0.5, 0.5, (t) => (Math.sin(TAU * hz(m) * t) + 0.35 * Math.sin(TAU * hz(m) * 2.01 * t)) * Math.exp(-t * 7.5))),
  riser: ({f, len, gain}) => { const F = svf(), d = len / FPS; let p = 0; put(fx, at(f), d, 0.4 * gain, 0, 0.2, (t) => { const u = t / d; p += (200 * 2 ** (u * 2)) / SR; return (F(noise(), 500 + 7500 * u * u, 2).bp + 0.14 * saw(p)) * u * u; }); },
};
for (const e of EVENTS) play[e.s]({gain: 1, pitch: 1, len: 20, pan: 0, ...e});

// ---------------------------------------------------------------- reverb, pumping and mastering
function reverb(input: Float32Array, spread: number) {
  const out = new Float32Array(LEN);
  for (const base of [1557, 1617, 1491, 1422, 1277, 1356]) { const n = base + spread, b = new Float32Array(n); let lp = 0; for (let i = 0, j = 0; i < LEN; i++, j = (j + 1) % n) { const y = b[j]; lp = y * 0.72 + lp * 0.28; b[j] = input[i] + lp * 0.8; out[i] += y / 6; } }
  for (const base of [225, 556, 441]) { const n = base + spread, b = new Float32Array(n); for (let i = 0, j = 0; i < LEN; i++, j = (j + 1) % n) { const y = b[j], x = out[i]; out[i] = y - x * 0.5; b[j] = x + y * 0.5; } }
  return out;
}
const wetL = reverb(verb.l, 0), wetR = reverb(verb.r, 23);
const pumped = (i: number) => { const f = (i / SR) * FPS; const on = (f >= S.drop && f < 1320) || (f >= 1440 && f < S.end); return on ? 1 - 0.55 * Math.exp(-((f % 30) / 30) * 5.5) : 1; };
const DRIVE = 0.72;
const mix = new Float32Array(LEN * 2);
let hpL = 0, hpR = 0, peak = 0;
for (let i = 0; i < LEN; i++) {
  const d = pumped(i), fade = Math.min(1, (LEN - i) / (SR * 0.35));
  let l = drums.l[i] * 0.8 + tonal.l[i] * d * 0.95 + fx.l[i] * 1.2 + wetL[i] * 0.95 * d;
  let r = drums.r[i] * 0.8 + tonal.r[i] * d * 0.95 + fx.r[i] * 1.2 + wetR[i] * 0.95 * d;
  hpL += (l - hpL) * 0.0032; hpR += (r - hpR) * 0.0032; l -= hpL; r -= hpR; // trim rumble below about 25 Hz
  mix[i * 2] = Math.tanh(l * DRIVE) * fade; mix[i * 2 + 1] = Math.tanh(r * DRIVE) * fade;
  peak = Math.max(peak, Math.abs(mix[i * 2]), Math.abs(mix[i * 2 + 1]));
}
const wav = Buffer.alloc(44 + LEN * 4);
wav.write('RIFF', 0); wav.writeUInt32LE(36 + LEN * 4, 4); wav.write('WAVEfmt ', 8); wav.writeUInt32LE(16, 16); wav.writeUInt16LE(1, 20); wav.writeUInt16LE(2, 22);
wav.writeUInt32LE(SR, 24); wav.writeUInt32LE(SR * 4, 28); wav.writeUInt16LE(4, 32); wav.writeUInt16LE(16, 34); wav.write('data', 36); wav.writeUInt32LE(LEN * 4, 40);
for (let i = 0; i < mix.length; i++) wav.writeInt16LE(Math.round((mix[i] / peak) * 0.86 * 32767), 44 + i * 2);
writeFileSync(new URL('../public/soundtrack.wav', import.meta.url), wav);
if (process.argv.includes('--levels')) {
  // Loudness of each bus per bar, in dB, to balance the mix by numbers.
  for (const [name, b] of Object.entries({drums, tonal, fx, verb: {l: wetL, r: wetR}})) console.log(name.padEnd(6), Array.from({length: 15}, (_, k) => { let e = 0; for (let i = at(k * 120); i < at(k * 120 + 120); i++) e += b.l[i] ** 2; return (10 * Math.log10(e / (SR * 2) + 1e-9)).toFixed(0).padStart(4); }).join(''));
}
console.log(`soundtrack.wav: ${(LEN / SR).toFixed(1)} s, ${EVENTS.length} effects, peak before normalizing ${peak.toFixed(2)}`);
