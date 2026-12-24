// One timing sheet for picture and sound. 120 BPM at 60 fps: a beat is 30 frames, a bar is 120.
export const FPS = 60;
export const BEAT = 30;
export const TOTAL = 1860;

/** Scene starts. */
export const S = {hook: 0, drop: 240, type: 480, menu: 720, cols: 960, spaces: 1140, files: 1320, cta: 1560, end: 1800};

export type Sfx =
  | 'chomp' | 'gulp' | 'pop' | 'inflate' | 'key' | 'whoosh' | 'click' | 'tick' | 'slam' | 'sparkle' | 'slice' | 'riser';

// ---- Hook -------------------------------------------------------------
export const JUNK_AT = [68, 76, 84, 92, 100, 108, 116, 124, 132];

// ---- Bites (the last one swallows the screen) --------------------------
export const BITES_HOOK = [150, 165, 180, 195, 210, 225, 240];
export const BITES_TYPE = [690, 705, 720];
export const BITES_FILES = [1530, 1545, 1560];

// ---- Markdown scene: each line finishes on a beat ----------------------
export type Line = {kind: 'title' | 'todo' | 'done' | 'bold' | 'quote' | 'code'; raw: string; from: number; snap: number};
export const LINES: Line[] = [
  {kind: 'title', raw: '# Weekend trip', from: 486, snap: 510},
  {kind: 'todo', raw: '- [ ] Pack the tent', from: 514, snap: 540},
  {kind: 'done', raw: '- [x] Buy snacks', from: 544, snap: 570},
  {kind: 'bold', raw: 'Leave **Friday** at 17:00', from: 574, snap: 600},
  {kind: 'quote', raw: '> Check the forecast', from: 604, snap: 630},
  {kind: 'code', raw: 'let snacks = 42 // each', from: 636, snap: 660},
];
/** Characters of `text` typed by frame f, when typing runs from `from` to `to`. */
export const typed = (text: string, from: number, to: number, f: number) =>
  Math.max(0, Math.min(text.length, Math.ceil(((f - from) / (to - from)) * text.length)));

// ---- Menu bar scene ----------------------------------------------------
export const MENU = {
  open: 750, newNote: 810, kept: 870,
  title: {text: 'Tiny pancakes', from: 820, to: 842},
  body: {text: 'Like cereal, but better.', from: 846, to: 868},
};

export const COL_AT = [990, 1020, 1050];
export const SPACE_AT = [1140, 1170, 1200, 1230, 1260, 1290];
export const NO_AT = [1320, 1350, 1380];
export const JUST_AT = 1440;
export const FILES_AT = [1440, 1448, 1456, 1464, 1472];
export const CTA = {title: 1590, button: 1620, small: 1650, click: 1740};

export type Event = {f: number; s: Sfx; gain?: number; pitch?: number; len?: number; pan?: number};
export const EVENTS: Event[] = [];
const add = (f: number, s: Sfx, o: Omit<Event, 'f' | 's'> = {}) => EVENTS.push({f, s, ...o});
const keys = (from: number, to: number, chars: number) => {
  const n = Math.min(chars, Math.floor((to - from) / 3));
  for (let i = 0; i < n; i++) add(from + ((to - from) * i) / n, 'key', {gain: 0.5, pitch: 0.9 + ((i * 7) % 5) * 0.07, pan: ((i * 3) % 5) / 10 - 0.2});
};

add(0, 'slam', {gain: 0.7});
add(14, 'pop'); add(26, 'pop', {pitch: 1.2});
add(36, 'inflate', {len: 100});
JUNK_AT.forEach((f, i) => add(f, 'pop', {pitch: 0.8 + i * 0.09, pan: i % 2 ? 0.4 : -0.4, gain: 0.9}));
BITES_HOOK.forEach((f, i) => add(f, 'chomp', {pitch: 0.9 + (i % 3) * 0.12, pan: [-0.6, -0.1, 0.5, 0.6, 0.1, -0.5, 0][i]}));
add(150, 'riser', {len: 84});
add(231, 'gulp');
add(240, 'slam'); add(246, 'sparkle');
[270, 274, 278, 282, 286, 290].forEach((f, i) => add(f, 'pop', {pitch: 1 + i * 0.12, gain: 0.55}));
add(352, 'whoosh', {len: 20}); add(360, 'slam', {gain: 0.6});
add(462, 'whoosh', {len: 24});
LINES.forEach((l, i) => { keys(l.from, l.snap - 2, l.raw.length); add(l.snap, 'tick', {pitch: 1 + i * 0.122}); });
BITES_TYPE.forEach((f, i) => add(f, 'chomp', {pitch: 1 + i * 0.1, pan: [0.5, -0.4, 0][i]}));
add(MENU.open, 'click'); add(MENU.open + 2, 'pop', {pitch: 0.8});
add(MENU.newNote, 'click'); add(MENU.newNote + 2, 'pop', {pitch: 1.1});
keys(MENU.title.from, MENU.title.to, 13); keys(MENU.body.from, MENU.body.to, 24);
add(MENU.kept, 'sparkle', {gain: 0.8});
add(948, 'whoosh', {len: 24});
COL_AT.forEach((f, i) => add(f, 'slice', {pitch: 1 + i * 0.25}));
SPACE_AT.forEach((f, i) => { add(f, 'click', {gain: 0.8}); add(f, 'pop', {pitch: 0.9 + i * 0.15}); });
NO_AT.forEach((f, i) => { add(f, 'slam', {gain: 0.9}); add(f + 15, 'chomp', {pitch: 0.95 + i * 0.1, pan: 0.3}); });
add(1410, 'riser', {len: 28, gain: 0.6});
FILES_AT.forEach((f, i) => add(f, 'pop', {pitch: 0.9 + i * 0.15, pan: i / 4 - 0.5}));
BITES_FILES.forEach((f, i) => add(f, 'chomp', {pitch: 1 + i * 0.1, pan: [-0.5, 0.5, 0][i]}));
add(1500, 'riser', {len: 56}); add(1560, 'slam'); add(1566, 'sparkle');
add(CTA.title, 'pop', {pitch: 0.9}); add(CTA.button, 'pop', {pitch: 1.2});
add(CTA.click, 'click'); add(CTA.click + 2, 'sparkle', {gain: 0.9});
add(S.end - 15, 'chomp', {pitch: 1.1}); add(S.end, 'slam', {gain: 0.7});
