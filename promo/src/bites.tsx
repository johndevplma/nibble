import React from 'react';
import {AbsoluteFill, random} from 'remotion';
import {CREAM, MIDNIGHT, ease, inOut, pop, useF, useStage} from './theme';

const TOP = 'M540 -15 H62.2 A64 64 0 0 0 -64 0 V4 H-301 V-156 Q-152.5 -179.4 -5 -246.5 Q28 -262 64 -238 Q289.1 -92.9 514.5 -44.2 Q540 -39 540 -22 Z';

/** The nib from the app icon. Its two halves turn around the ink hole, so it can open like a beak. */
export const Nib: React.FC<{size: number; open?: number; color?: string; hole?: string; rotate?: number; style?: React.CSSProperties}> =
  ({size, open = 0, color = CREAM, hole, rotate = 0, style}) => (
    <svg width={size} height={size} viewBox="-600 -600 1200 1200" style={{overflow: 'visible', display: 'block', ...style}}>
      <g transform={`rotate(${rotate}) translate(-47 0)`} fill={color}>
        <g transform={`rotate(${-open})`}><path d={TOP} /></g>
        <g transform={`scale(1 -1) rotate(${-open})`}><path d={TOP} /></g>
        <rect x={-446} y={-190} width={108} height={380} rx={26} />
        {hole ? <circle r={66} fill={hole} /> : null}
      </g>
    </svg>
  );

const SQUIRCLE = 'M343.95 0 L680.05 0 C779.09 0 828.61 0 881.91 16.86 C940.11 38.04 985.96 83.89 1007.14 142.09 C1024 195.39 1024 244.91 1024 343.95 L1024 680.05 C1024 779.09 1024 828.61 1007.14 881.91 C985.96 940.11 940.11 985.96 881.91 1007.14 C828.61 1024 779.09 1024 680.05 1024 L343.95 1024 C244.91 1024 195.39 1024 142.09 1007.14 C83.89 985.96 38.04 940.11 16.86 881.91 C0 828.61 0 779.09 0 680.05 L0 343.95 C0 244.91 0 195.39 16.86 142.09 C38.04 83.89 83.89 38.04 142.09 16.86 C195.39 0 244.91 0 343.95 0 Z';
/** The app icon, with a tile that can grow in behind the nib. */
export const AppIcon: React.FC<{size: number; tile?: number; open?: number; rotate?: number; tileColor?: string; nibColor?: string}> =
  ({size, tile = 1, open = 0, rotate = -45, tileColor = CREAM, nibColor = MIDNIGHT}) => (
    <div style={{width: size, height: size, position: 'relative'}}>
      <svg viewBox="0 0 1024 1024" width={size} height={size} style={{position: 'absolute', transform: `scale(${tile})`, overflow: 'visible'}}><path d={SQUIRCLE} fill={tileColor} /></svg>
      <Nib size={size * 0.862} open={open} rotate={rotate} color={nibColor} style={{position: 'absolute', left: size * 0.069, top: size * 0.069}} />
    </div>
  );

/** Size of the flying nib; the icon starts at this size when the nib lands. */
export const NIB_SIZE = (tall: boolean) => (tall ? 520 : 560);

export type Bite = {x: number; y: number; r: number; at: number; last?: boolean};

const circle = (x: number, y: number, r: number) => `M${(x - r).toFixed(1)} ${y.toFixed(1)}a${r.toFixed(1)} ${r.toFixed(1)} 0 1 0 ${(2 * r).toFixed(1)} 0a${r.toFixed(1)} ${r.toFixed(1)} 0 1 0 ${(-2 * r).toFixed(1)} 0Z`;
/** A round bite with tooth marks around its edge. */
export const bitePath = (x: number, y: number, r: number, turn = 0, teeth = 11) => {
  if (r <= 0) return '';
  let d = circle(x, y, r * 0.9);
  for (let i = 0; i < teeth; i++) { const a = turn + (i / teeth) * Math.PI * 2; d += circle(x + Math.cos(a) * r * 0.86, y + Math.sin(a) * r * 0.86, r * 0.27); }
  return d;
};
const radius = (b: Bite, f: number, far: number) => (f < b.at ? 0 : b.r * (0.8 + 0.2 * pop(f, b.at, 9, 320, 0.4)) + (b.last ? ease(f, b.at, b.at + 11, 0, far, (t) => t * t) : 0));

/** Shows `children` through the bites, with a crust line around them. */
export const Bitten: React.FC<{bites: Bite[]; crust: string; children: React.ReactNode}> = ({bites, crust, children}) => {
  const f = useF(), {w, h} = useStage(), far = Math.hypot(w, h);
  if (f < bites[0].at) return null;
  if (f >= bites[bites.length - 1].at + 12) return <AbsoluteFill>{children}</AbsoluteFill>;
  const path = (grow: number) => bites.map((b, i) => { const r = radius(b, f, far); return r ? bitePath(b.x, b.y, r + grow, i * 0.7) : ''; }).join('');
  return (
    <AbsoluteFill>
      <AbsoluteFill style={{background: crust, clipPath: `path("${path(16)}")`}} />
      <AbsoluteFill style={{clipPath: `path("${path(0)}")`}}>{children}</AbsoluteFill>
    </AbsoluteFill>
  );
};

/** The nib flying from bite to bite, snapping shut on each one, and throwing crumbs. */
export const Chomper: React.FC<{bites: Bite[]; crumbs: string[]; size: number; color?: string; hole?: string; land?: boolean}> =
  ({bites, crumbs, size, color = CREAM, hole = MIDNIGHT, land}) => {
    const f = useF(), {w} = useStage();
    const first = bites[0], final = bites[bites.length - 1];
    if (f < first.at - 22 || f > final.at + 60) return null;
    const stops = [{x: first.x - w * 0.6, y: first.y - 60, at: first.at - 22}, ...bites];
    if (!land) stops.push({x: w * 1.4, y: final.y - 300, at: final.at + 18});
    let i = stops.findIndex((s) => s.at > f); if (i < 0) i = stops.length; i = Math.max(1, i);
    const a = stops[i - 1], b = stops[Math.min(i, stops.length - 1)];
    const span = Math.max(1, b.at - a.at), t = Math.min(1, Math.max(0, (f - a.at) / span)), k = inOut(t);
    const dir = b.x === a.x ? 0 : Math.atan2(b.y - a.y, b.x - a.x) * (180 / Math.PI);
    const flip = b.x < a.x - 1;
    const gone = land && f >= final.at;
    const open = 38 * Math.sin(Math.PI * Math.min(1, t * 1.02)) ** 0.7;
    const squash = f >= first.at ? 0.16 * Math.exp(-(f - a.at) / 3) : 0;
    const tilt = flip ? dir - 180 * Math.sign(dir || 1) : dir;
    return (
      <AbsoluteFill>
        {bites.map((bite, n) => f >= bite.at && f < bite.at + 55 && Array.from({length: 13}, (_, c) => {
          const q = f - bite.at, r = (key: string) => random(`${n}-${c}-${key}-${bite.at}`);
          const ang = r('a') * Math.PI * 2, sp = 9 + r('s') * 19, sz = 14 + r('z') * 34;
          return <div key={`${n}-${c}`} style={{position: 'absolute', left: bite.x + Math.cos(ang) * (bite.r * 0.5 + sp * q), top: bite.y + Math.sin(ang) * (bite.r * 0.5 + sp * q) + 0.55 * q * q, width: sz, height: sz * 0.8, borderRadius: `${30 + r('1') * 40}% ${20 + r('2') * 40}% ${30 + r('3') * 40}% ${20 + r('4') * 30}%`, background: crumbs[c % crumbs.length], transform: `rotate(${r('r') * 360 + q * 14 * (r('d') - 0.5)}deg)`}} />;
        }))}
        {!gone && (
          <div style={{position: 'absolute', left: a.x + (b.x - a.x) * k - size / 2, top: a.y + (b.y - a.y) * k - size / 2 - Math.sin(Math.PI * t) * 46, transform: `scaleX(${flip ? -1 : 1}) rotate(${flip ? -tilt : tilt}deg) scale(${1 + squash}, ${1 - squash})`}}>
            <Nib size={size} open={open} color={color} hole={hole} />
          </div>
        )}
      </AbsoluteFill>
    );
  };
