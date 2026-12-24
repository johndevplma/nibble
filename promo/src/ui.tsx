import React from 'react';
import {FAT, INK, INK2, MONO, PAPER, SIDEBAR, UI, ease, pop, useF} from './theme';

const ICONS: Record<string, React.ReactNode> = {
  compose: <><path d="M11 3H5a2 2 0 0 0-2 2v10a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V9" /><path d="M8 12l1-3 7.5-7.5 2 2L11 11z" /></>,
  folder: <path d="M2 15.5V5a1.5 1.5 0 0 1 1.5-1.5H7l2 2h7.5A1.5 1.5 0 0 1 18 7v8.5A1.5 1.5 0 0 1 16.5 17h-13A1.5 1.5 0 0 1 2 15.5zM2 8h16" />,
  sidebar: <><rect x="2" y="3.5" width="16" height="13" rx="2.5" /><path d="M8 3.5v13M4.3 6.5h1.5M4.3 9h1.5" /></>,
  columns: <><rect x="2" y="3.5" width="16" height="13" rx="1.5" /><path d="M7.3 3.5v13M12.7 3.5v13" /></>,
  expand: <path d="M4 9V4h5M4 4l5 5M16 11v5h-5M16 16l-5-5" />,
  search: <><circle cx="8.5" cy="8.5" r="5.5" /><path d="M13 13l4.5 4.5" /></>,
  note: <><rect x="2" y="3.5" width="16" height="13" rx="2" /><path d="M5 7.5h10M5 10.5h10M5 13.5h6" /></>,
  trash: <path d="M3 5h14M8 5V3h4v2M5 5l.8 12h8.4L15 5M8.3 8v6M11.7 8v6" />,
  sort: <path d="M7 17V4M3.5 7.5L7 4l3.5 3.5M13 3v13M9.8 12.5L13 16l3.5-3.5" />,
  updown: <path d="M6 8l4-4 4 4M6 12l4 4 4-4" />,
  down: <path d="M5 8l5 5 5-5" />,
  back: <path d="M12.5 4l-6 6 6 6" />,
  window: <><rect x="2" y="3.5" width="16" height="13" rx="2.5" /><path d="M2 7h16" /></>,
  more: <path d="M4 10h.01M10 10h.01M16 10h.01" strokeWidth={3} />,
  wifi: <path d="M2 8a12 12 0 0 1 16 0M5 11.3a7.5 7.5 0 0 1 10 0M8 14.5a3 3 0 0 1 4 0" />,
};
export const Icon: React.FC<{n: string; s?: number; c?: string}> = ({n, s = 18, c = '#555'}) => (
  <svg width={s} height={s} viewBox="0 0 20 20" fill="none" stroke={c} strokeWidth={1.4} strokeLinecap="round" strokeLinejoin="round" style={{flex: 'none', display: 'block'}}>{ICONS[n]}</svg>
);
const Pill: React.FC<{children: React.ReactNode; grow?: boolean}> = ({children, grow}) => (
  <div style={{height: 36, borderRadius: 18, background: '#E9E9E7', border: '1px solid #DCDCDA', display: 'flex', alignItems: 'center', gap: 18, padding: '0 11px', flex: grow ? 1 : 'none', minWidth: 0, boxSizing: 'border-box'}}>{children}</div>
);

export type Note = {title: string; body: string; folder: string; time: string};
/** Nibble's main window, redrawn at any size (compare docs/images/nibble.png). */
export const Window: React.FC<{w: number; h: number; accent: string; workspace: string; notes: Note[]; folders: string[]; sidebar?: boolean; selected?: number; children: React.ReactNode}> =
  ({w, h, accent, workspace, notes, folders, sidebar = true, selected = 0, children}) => (
    <div style={{width: w, height: h, borderRadius: 22, overflow: 'hidden', background: PAPER, display: 'flex', fontFamily: UI, color: INK, fontSize: 13, boxShadow: '0 34px 70px rgba(15,20,50,.32), 0 0 0 1px rgba(15,20,50,.16)'}}>
      {sidebar && (
        <div style={{width: 240, background: SIDEBAR, padding: '8px 10px', boxSizing: 'border-box', flex: 'none'}}>
          <div style={{display: 'flex', alignItems: 'center', gap: 7, height: 36}}>
            <Lights /><div style={{flex: 1}} />
            <Pill><Icon n="compose" /><Icon n="folder" /></Pill><Pill><Icon n="sidebar" /></Pill>
          </div>
          <div style={{display: 'flex', alignItems: 'center', gap: 8, padding: '14px 8px 10px', fontWeight: 600}}>
            <div style={{width: 10, height: 10, borderRadius: 5, background: accent}} />{workspace}<div style={{flex: 1}} /><Icon n="updown" s={14} />
          </div>
          <Row icon="note" label="All Notes" on={accent} count={notes.length} />
          <Row icon="trash" label="Trash" />
          {folders.map((x) => <Row key={x} icon="folder" label={x} />)}
          <div style={{display: 'flex', alignItems: 'center', padding: '14px 8px 8px 20px', gap: 10}}><b style={{fontSize: 15, flex: 1}}>All Notes</b><span style={{color: INK2}}>{notes.length} notes</span><Icon n="sort" s={16} c={accent} /></div>
          {notes.map((n, i) => (
            <div key={n.title} style={{padding: '8px 20px', borderRadius: 8, marginBottom: 2, background: i === selected ? accent : 'none', color: i === selected ? '#fff' : INK, whiteSpace: 'nowrap', overflow: 'hidden'}}>
              <div style={{fontWeight: 600, fontSize: 13.5}}>{n.title}</div>
              <div style={{fontSize: 12.5, margin: '3px 0', opacity: i === selected ? 0.95 : 0.6}}><b style={{fontWeight: 500}}>{n.time}</b>&nbsp; {n.body}</div>
              <div style={{fontSize: 11, opacity: i === selected ? 0.9 : 0.55}}>{n.folder}</div>
            </div>
          ))}
        </div>
      )}
      <div style={{flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column'}}>
        <div style={{display: 'flex', gap: 7, padding: 8, height: 52, flex: 'none', alignItems: 'center'}}>
          {!sidebar && <Lights />}
          <Pill><Icon n="columns" /><Icon n="expand" /></Pill>
          <div style={{width: 330, minWidth: 0, flexShrink: 1, display: 'flex'}}><Pill grow><Icon n="search" s={16} /><span style={{color: '#777', fontSize: 14, marginLeft: -8}}>Search</span></Pill></div>
        </div>
        <div style={{flex: 1, minHeight: 0, fontFamily: MONO, position: 'relative'}}>{children}</div>
      </div>
    </div>
  );
const Lights = () => <div style={{display: 'flex', gap: 8, padding: '0 6px 0 8px'}}>{['#FF5F57', '#FEBC2E', '#28C840'].map((c) => <div key={c} style={{width: 14, height: 14, borderRadius: 7, background: c}} />)}</div>;
const Row: React.FC<{icon: string; label: string; on?: string; count?: number}> = ({icon, label, on, count}) => (
  <div style={{display: 'flex', alignItems: 'center', gap: 9, height: 31, padding: '0 8px 0 18px', borderRadius: 8, background: on ?? 'none', color: on ? '#fff' : INK}}><Icon n={icon} c={on ? '#fff' : '#666'} />{label}<div style={{flex: 1}} />{count}</div>
);

// ---- Editor text, sized relative to the parent font size -----------------
export const Title: React.FC<{children: React.ReactNode}> = ({children}) => <div style={{fontWeight: 700, fontSize: '1.5em', lineHeight: 1.5}}>{children}</div>;
export const H2: React.FC<{children: React.ReactNode}> = ({children}) => <div style={{fontWeight: 700, fontSize: '1.18em', lineHeight: 1.7, marginTop: '.5em'}}>{children}</div>;
export const Line: React.FC<{children: React.ReactNode}> = ({children}) => <div style={{lineHeight: 1.85, whiteSpace: 'nowrap'}}>{children}</div>;
export const Check: React.FC<{on?: boolean; accent: string; children: React.ReactNode}> = ({on, accent, children}) => (
  <div style={{lineHeight: 1.85, display: 'flex', alignItems: 'center', gap: '.5em', color: on ? INK2 : INK, whiteSpace: 'nowrap'}}>
    <span style={{width: '.82em', height: '.82em', borderRadius: '.2em', boxSizing: 'border-box', border: on ? 'none' : '.09em solid #888', background: on ? accent : 'none', display: 'grid', placeItems: 'center', flex: 'none'}}>
      {on && <svg viewBox="0 0 10 10" width="72%" fill="none" stroke="#fff" strokeWidth={1.8} strokeLinecap="round" strokeLinejoin="round"><path d="M1.8 5.3l2.2 2.2 4.2-5" /></svg>}
    </span>{children}
  </div>
);
export const Quote: React.FC<{children: React.ReactNode}> = ({children}) => <div style={{lineHeight: 1.6, margin: '.35em 0', paddingLeft: '.8em', borderLeft: '.2em solid #BDBDBB', whiteSpace: 'nowrap'}}>{children}</div>;
export const Code: React.FC<{text: string}> = ({text}) => (
  <div style={{background: '#EDEDEC', borderRadius: '.4em', padding: '.75em .8em', marginTop: '.5em', fontSize: '.9em', whiteSpace: 'pre', minHeight: '1.4em', lineHeight: 1.4}}>
    {(text.match(/\/\/.*|let|"[^"]*"?|\d+|[^\d"/l]+|./g) ?? []).map((t, i) => <span key={i} style={{color: t.startsWith('//') ? '#777' : t === 'let' ? '#8E3F98' : /^\d/.test(t) ? '#A2611B' : t[0] === '"' ? '#3F7D2E' : INK}}>{t}</span>)}
  </div>
);
export const Caret: React.FC<{color: string}> = ({color}) => <span style={{display: 'inline-block', width: '.1em', height: '1.15em', background: color, verticalAlign: '-.2em', marginLeft: '.04em'}} />;

export const Cursor: React.FC<{x: number; y: number; s?: number; down?: boolean}> = ({x, y, s = 1, down}) => (
  <svg viewBox="0 0 24 34" width={44 * s} height={62 * s} style={{position: 'absolute', left: x, top: y, transformOrigin: '10% 6%', transform: `scale(${down ? 0.8 : 1})`, filter: 'drop-shadow(0 5px 6px rgba(0,0,0,.35))', overflow: 'visible'}}>
    <path d="M2 2v23l5.7-5.2 3.7 9 4.2-1.8-3.7-8.7H20z" fill="#000" stroke="#fff" strokeWidth={2} strokeLinejoin="round" />
  </svg>
);
export const Key: React.FC<{label: string; at: number; size: number; wide?: boolean}> = ({label, at, size, wide}) => {
  const f = useF(), press = f >= at && f < at + 9 ? 1 : 0;
  return (
    <div style={{width: size * (wide ? 1.15 : 1), height: size, borderRadius: size * 0.2, background: '#fff', color: INK, fontFamily: UI, fontWeight: 600, fontSize: size * 0.46, display: 'grid', placeItems: 'center', transform: `translateY(${press * size * 0.09}px)`, boxShadow: `0 ${size * (press ? 0.03 : 0.12)}px 0 #C9C4BA, 0 ${size * 0.2}px ${size * 0.3}px rgba(15,20,50,.25)`}}>{label}</div>
  );
};
/** Fat headline; each word drops in on its own frame. */
export const Big: React.FC<{lines: [string, number][][]; size: number; color: string; align?: 'left' | 'center'; lh?: number}> = ({lines, size, color, align = 'left', lh = 1.02}) => {
  const f = useF();
  return (
    <div style={{fontFamily: FAT, fontSize: size, lineHeight: lh, color, textAlign: align, letterSpacing: '-.01em'}}>
      {lines.map((l, i) => (
        <div key={i} style={{whiteSpace: 'nowrap'}}>
          {l.map(([word, at], j) => { const p = pop(f, at); return <span key={j} style={{display: 'inline-block', marginRight: j < l.length - 1 ? '.24em' : 0, opacity: f >= at ? 1 : 0, transform: `translateY(${(1 - p) * 0.55}em) rotate(${(1 - p) * (j % 2 ? 9 : -9)}deg) scale(${0.55 + 0.45 * p})`}}>{word}</span>; })}
        </div>
      ))}
    </div>
  );
};
export const Burst: React.FC<{at: number; x: number; y: number; color: string; r?: number}> = ({at, x, y, color, r = 90}) => {
  const f = useF(); if (f < at || f > at + 22) return null;
  const a = ease(f, at, at + 20), b = ease(f, at + 5, at + 22);
  return <svg style={{position: 'absolute', left: x, top: y, overflow: 'visible'}} width={1} height={1}>{Array.from({length: 8}, (_, i) => { const t = (i / 8) * Math.PI * 2 + 0.3; return <line key={i} x1={Math.cos(t) * r * (0.4 + b * 0.8)} y1={Math.sin(t) * r * (0.4 + b * 0.8)} x2={Math.cos(t) * r * (0.4 + a * 0.8)} y2={Math.sin(t) * r * (0.4 + a * 0.8)} stroke={color} strokeWidth={r * 0.1 * (1 - b * 0.9)} strokeLinecap="round" />; })}</svg>;
};
