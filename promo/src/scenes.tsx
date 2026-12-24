import React from 'react';
import {AbsoluteFill} from 'remotion';
import {ACCENT, CREAM, FAT, INK, INK2, MIDNIGHT, MONO, PAPER, UI, bump, ease, easeIn, inOut, pop, useF, useStage} from './theme';
import {COL_AT, CTA, FILES_AT, JUNK_AT, JUST_AT, LINES, MENU, NO_AT, S, SPACE_AT, typed} from './timing';
import {AppIcon, NIB_SIZE, bitePath} from './bites';
import {Big, Burst, Caret, Check, Code, Cursor, H2, Icon, Key, Line, Note, Quote, Title, Window} from './ui';

const Abs: React.FC<{x: number; y: number; w?: number; style?: React.CSSProperties; children?: React.ReactNode}> = ({x, y, w, style, children}) => <div style={{position: 'absolute', left: x, top: y, width: w, ...style}}>{children}</div>;
/** Draws a w by h layout at `s` times its size. */
const Zoom: React.FC<{s: number; w: number; h: number; children: React.ReactNode}> = ({s, w, h, children}) => <div style={{width: w * s, height: h * s}}><div style={{width: w, height: h, transform: `scale(${s})`, transformOrigin: '0 0'}}>{children}</div></div>;

const TRIP: Note[] = [
  {title: 'Weekend trip', body: 'Packing', folder: 'Notes', time: '9:41 AM'},
  {title: 'Tomato soup', body: 'Roast the tomatoes first', folder: 'Recipes', time: '9:12 AM'},
  {title: 'Garden plan', body: 'Beans along the fence', folder: 'Projects', time: '8:30 AM'},
  {title: 'Reading list', body: 'A novel', folder: 'Notes', time: '8:02 AM'},
];

// ------------------------------------------------------------------ 1. Hook
const JUNK = [
  ['Create an account', 'Continue'], ['Choose your plan', 'Upgrade'], ['Syncing… 3%', 'Retry'], ['What’s new!', 'Next (1 of 14)'],
  ['Your trial ends today', 'Add card'], ['Enjoying the app?', 'Rate us'], ['Accept invites?', 'Later'], ['Loading workspace…', 'Wait'], ['Sign in again', 'Sign in'],
];
const SPOTS_WIDE = [[.05, .07], [.71, .06], [.04, .72], [.73, .73], [.38, .03], [.02, .36], [.75, .38], [.39, .74], [.4, .38]];
const SPOTS_TALL = [[.05, .1], [.42, .18], [.08, .7], [.42, .8], [.04, .25], [.42, .64], [.44, .34], [.04, .56], [.22, .46]];
export const Hook: React.FC = () => {
  const f = useF(), {w, h, tall} = useStage();
  const size = tall ? 252 : 440, swell = ease(f, 36, 136, 0.62, 1, (t) => t) + (f > 36 ? 0.022 * Math.sin(f / 3.2) : 0);
  const lead = tall ? 116 : 128;
  return (
    <AbsoluteFill style={{background: ACCENT.ember[1]}}>
      <AbsoluteFill style={{alignItems: 'center', justifyContent: 'center', transform: `scale(${bump(f)})`}}>
        <div style={{display: 'flex', flexDirection: 'column', alignItems: 'center', gap: tall ? 20 : 0}}>
          <Big size={lead} color={MIDNIGHT} align="center" lines={tall ? [[['Your', -20], ['notes', -20]], [['app', 14], ['is', 26]]] : [[['Your', -20], ['notes', -20], ['app', 14], ['is', 26]]]} />
          <div style={{fontFamily: FAT, fontSize: size, color: CREAM, lineHeight: 1.1, whiteSpace: 'nowrap', transform: `scale(${f < 36 ? 0 : swell * pop(f, 36, 9)})`, letterSpacing: '-.02em'}}>
            {[...'bloated'].map((c, i) => <span key={i} style={{display: 'inline-block', transform: `scale(${1 + 0.09 * Math.sin(f / 5 + i * 1.3)}, ${1 + 0.09 * Math.cos(f / 5 + i * 1.3)})`}}>{c}</span>)}
          </div>
        </div>
      </AbsoluteFill>
      {JUNK.map(([t, b], i) => {
        const p = pop(f, JUNK_AT[i], 10), [x, y] = (tall ? SPOTS_TALL : SPOTS_WIDE)[i];
        return f >= JUNK_AT[i] && (
          <div key={i} style={{position: 'absolute', left: x * w, top: y * h, width: tall ? 540 : 450, background: '#fff', borderRadius: 26, padding: 28, boxSizing: 'border-box', fontFamily: UI, boxShadow: `0 0 0 5px ${MIDNIGHT}, 12px 14px 0 5px ${MIDNIGHT}`, transform: `scale(${p}) rotate(${((i * 37) % 11) - 5}deg)`}}>
            <div style={{fontSize: tall ? 42 : 36, fontWeight: 700, color: MIDNIGHT, whiteSpace: 'nowrap'}}>{t}</div>
            <div style={{display: 'flex', gap: 12, marginTop: 22}}>
              <div style={{background: ACCENT.blue[1], color: MIDNIGHT, borderRadius: 14, padding: '10px 24px', fontSize: tall ? 32 : 27, fontWeight: 600}}>{b}</div>
              <div style={{color: '#7A7F90', padding: '10px 12px', fontSize: tall ? 32 : 27}}>Not now</div>
            </div>
          </div>
        );
      })}
    </AbsoluteFill>
  );
};

// ------------------------------------------------------------------ 2. The drop: name and app
export const Drop: React.FC = () => {
  const f = useF(), {w, h, tall} = useStage();
  const up = ease(f, 350, 372, 0, 1, inOut), icon = tall ? 380 : 330, word = tall ? 270 : 330;
  const p = pop(f, S.drop, 13, 170), tile = pop(f, S.drop, 11, 420, 0.5), move = ease(f, 260, 280, 1, 0, inOut), big = NIB_SIZE(tall) / (icon * 0.862);
  const s = tall ? 1.6 : 1.42, ww = tall ? 620 : 1150, wh = tall ? 880 : 690;
  const slam = pop(f, 354, 13, 130), out = ease(f, 462, 482, 0, 1, easeIn);
  return (
    <AbsoluteFill style={{background: MIDNIGHT, overflow: 'hidden'}}>
      <AbsoluteFill style={{alignItems: 'center', justifyContent: 'center', transform: `translateY(${-up * (tall ? h * 0.3 : h * 0.388)}px) scale(${(1 - up * (tall ? 0.5 : 0.62)) * bump(f)})`}}>
        <div style={{display: 'flex', flexDirection: tall ? 'column' : 'row', alignItems: 'center', gap: tall ? 10 : 50}}>
          <div style={{opacity: f >= S.drop ? 1 : 0, transform: `translate(${tall ? 0 : move * 470}px, ${move * (tall ? 227 : 65)}px) scale(${big + (1 - big) * p})`}}><AppIcon size={icon} tile={tile} rotate={-45 * pop(f, S.drop, 9, 150)} nibColor={tile < 0.7 ? CREAM : MIDNIGHT} /></div>
          <div style={{fontFamily: FAT, fontSize: word, color: CREAM, lineHeight: 1, letterSpacing: '-.01em', display: 'flex'}}>
            {[...'Nibble'].map((c, i) => { const q = pop(f, 270 + i * 4, 8, 230); return <span key={i} style={{display: 'inline-block', opacity: q ? 1 : 0, transform: `translateY(${(1 - q) * 160}px) rotate(${(1 - q) * 25}deg)`}}>{c}</span>; })}
          </div>
        </div>
        <div style={{fontFamily: MONO, fontWeight: 700, fontSize: tall ? 50 : 54, color: ACCENT.ember[1], marginTop: tall ? 40 : 56, textAlign: 'center', whiteSpace: 'pre-line', lineHeight: 1.35, opacity: 1 - ease(f, 346, 354), transform: `scale(${pop(f, 300, 10)})`}}>{tall ? 'The bite-size notes app\nfor your Mac' : 'The bite-size notes app for your Mac'}</div>
      </AbsoluteFill>
      {f >= 352 && (
        <div style={{position: 'absolute', left: (w - ww * s) / 2, top: tall ? 600 : 250, perspective: 2400, transform: `translateY(${(1 - slam) * h}px) scale(${1 + ease(f, 372, 462, 0, 0.035, (t) => t) + out * 1.5})`, transformOrigin: '62% 30%'}}>
          <div style={{transform: `rotateX(${(1 - slam) * 40}deg)`}}>
            <Zoom s={s} w={ww} h={wh}>
              <Window w={ww} h={wh} accent={ACCENT.midnight[0]} workspace="Notes" folders={['Projects', 'Recipes']} notes={TRIP}>
                <div style={{padding: tall ? '20px 26px' : '26px 90px', fontSize: tall ? 15.5 : 17}}>
                  <Title>Weekend trip</Title><H2>Packing</H2>
                  <Check on accent={MIDNIGHT}>Tent and pegs</Check><Check on accent={MIDNIGHT}>Rain jacket</Check><Check accent={MIDNIGHT}>Camera battery</Check>
                  <Check accent={MIDNIGHT}><span>Book for the <i>train</i></span></Check>
                  <H2>Route</H2>
                  <Line><span style={{color: INK2}}>1.</span> Leave on <b>Friday</b> at 17:00</Line><Line><span style={{color: INK2}}>2.</span> Lunch by the lake</Line><Line><span style={{color: INK2}}>3.</span> Back before dark</Line>
                  <Quote>Check the <span style={{color: ACCENT.blue[0], textDecoration: 'underline'}}>forecast</span></Quote>
                </div>
              </Window>
            </Zoom>
          </div>
        </div>
      )}
    </AbsoluteFill>
  );
};

// ------------------------------------------------------------------ 3. Markdown, live
const styled = (kind: string) => {
  const a = MIDNIGHT;
  switch (kind) {
    case 'title': return <Title>Weekend trip</Title>;
    case 'todo': return <Check accent={a}>Pack the tent</Check>;
    case 'done': return <Check on accent={a}>Buy snacks</Check>;
    case 'bold': return <Line>Leave <b>Friday</b> at 17:00</Line>;
    default: return <Quote>Check the forecast</Quote>;
  }
};
export const Type: React.FC = () => {
  const f = useF(), {w, tall} = useStage(), fs = tall ? 54 : 50;
  const cw = tall ? 960 : 1010, inn = 0.94 + 0.06 * pop(f, S.type, 12);
  const card = (
    <div style={{width: cw, height: tall ? 860 : 820, background: PAPER, borderRadius: 40, padding: tall ? '46px 56px' : '46px 64px', boxSizing: 'border-box', fontFamily: MONO, fontSize: fs, color: INK, position: 'relative', boxShadow: `0 0 0 8px ${MIDNIGHT}, 18px 22px 0 8px ${MIDNIGHT}`, transform: `scale(${inn}) rotate(${tall ? 0 : -1.2}deg)`}}>
      {LINES.map((l, i) => {
        if (f < l.from) return null;
        const n = typed(l.raw, l.from, l.snap - 3, f), live = f < l.snap, q = pop(f, l.snap, 8, 300, 0.5), next = LINES[i + 1];
        const caret = f < (next ? next.from : 9999) && <Caret color={ACCENT.ember[0]} />;
        if (l.kind === 'code') return <div key={i} style={{transform: `scale(${1 + 0.05 * (live ? 0 : Math.sin(Math.min(1, (f - l.snap) / 10) * Math.PI))})`, transformOrigin: '0 50%'}}><Code text={l.raw.slice(0, n)} /></div>;
        return (
          <div key={i} style={{position: 'relative'}}>
            {live ? <Line>{l.raw.slice(0, n).split(/(\*\*|^#|^- \[.?\]?|^>)/).map((t, k) => <span key={k} style={{color: /^(\*\*|#|- |>)/.test(t) ? ACCENT.ember[0] : INK}}>{t}</span>)}{caret}</Line>
              : <div style={{transform: `scale(${0.86 + 0.14 * q})`, transformOrigin: '0 60%'}}>{styled(l.kind)}</div>}
            <Burst at={l.snap} x={i === 0 ? fs * 11.4 : fs * (l.kind === 'bold' ? 13 : 12.6)} y={fs} color={ACCENT.ember[0]} r={56} />
          </div>
        );
      })}
    </div>
  );
  const text = <Big size={tall ? 164 : 134} color={MIDNIGHT} align={tall ? 'center' : 'left'} lines={[[['Type', 480], ['it.', 492]], [['It’s', 510], ['styled.', 522]]]} />;
  return (
    <AbsoluteFill style={{background: ACCENT.ochre[1]}}>
      <AbsoluteFill style={{transform: `scale(${bump(f)})`}}>
        {tall ? <><Abs x={0} y={230} w={w}>{text}</Abs><Abs x={(w - cw) / 2 - 8} y={650}>{card}</Abs></>
          : <><Abs x={90} y={350}>{text}<div style={{fontFamily: MONO, fontWeight: 700, fontSize: 36, color: MIDNIGHT, marginTop: 36, opacity: pop(f, 570)}}>Markdown, minus the mess.</div></Abs><Abs x={805} y={125}>{card}</Abs></>}
        {tall && <Abs x={0} y={1600} w={w} style={{textAlign: 'center', fontFamily: MONO, fontWeight: 700, fontSize: 48, color: MIDNIGHT, opacity: pop(f, 570)}}>Markdown, minus the mess.</Abs>}
      </AbsoluteFill>
    </AbsoluteFill>
  );
};

// ------------------------------------------------------------------ 4. Menu bar
const Circle: React.FC<{n: string; fill?: string; c?: string}> = ({n, fill = '#EDEDEB', c = '#333'}) => <div style={{width: 34, height: 34, borderRadius: 17, background: fill, display: 'grid', placeItems: 'center', boxShadow: '0 0 0 1px rgba(0,0,0,.07)'}}><Icon n={n} s={18} c={c} /></div>;
export const Menu: React.FC = () => {
  const f = useF(), {w, h, tall} = useStage(), accent = ACCENT.teal[0];
  const s = tall ? 1.9 : 1.62, bar = tall ? 84 : 72, top = tall ? 610 : 0, left = tall ? 50 : 0;
  const glyph = tall ? w - 445 : w - 520, px = glyph - 190 * s + 26, py = top + bar + 20;
  const open = pop(f, MENU.open + 1, 12, 260), page = f >= MENU.newNote + 2;
  const sx = tall ? 700 : 900, sy = tall ? 1500 : 860, gx = glyph + 26, gy = top + bar * 0.5, nx = px + 266 * s, ny = py + 30 * s;
  const a = ease(f, 716, 744, 0, 1, inOut), b = ease(f, 774, 802, 0, 1, inOut), c = ease(f, 818, 840, 0, 1, inOut);
  const cx = sx + (gx - sx) * a + (nx - gx) * b + (tall ? 60 : 260) * c, cy = sy + (gy - sy) * a + (ny - gy) * b + 420 * c;
  const down = (f >= MENU.open - 2 && f < MENU.open + 6) || (f >= MENU.newNote - 2 && f < MENU.newNote + 6);
  const t1 = typed(MENU.title.text, MENU.title.from, MENU.title.to, f), t2 = typed(MENU.body.text, MENU.body.from, MENU.body.to, f);
  const text = <Big size={tall ? 164 : 176} color={MIDNIGHT} align={tall ? 'center' : 'left'} lines={tall ? [[['Thought?', 720]], [['Click.', MENU.open], ['Kept.', MENU.kept]]] : [[['Thought?', 720]], [['Click.', MENU.open]], [['Kept.', MENU.kept]]]} />;
  return (
    <AbsoluteFill style={{background: ACCENT.teal[1], overflow: 'hidden'}}>
      <AbsoluteFill style={{transform: `scale(${bump(f, 0.01)})`}}>
        <Abs x={tall ? 0 : 110} y={tall ? 200 : 290} w={tall ? w : undefined}>{text}</Abs>
        <Abs x={left} y={top} w={w - left * 2} style={{height: h - top + 60, background: tall ? '#BFE9EA' : 'none', borderRadius: tall ? '36px 36px 0 0' : 0, boxShadow: tall ? `0 0 0 8px ${MIDNIGHT}` : 'none'}} />
        <Abs x={left} y={top} w={w - left * 2} style={{height: bar, background: 'rgba(255,255,255,.88)', borderRadius: tall ? '36px 36px 0 0' : 0, display: 'flex', alignItems: 'center', fontFamily: UI, fontSize: tall ? 32 : 28, fontWeight: 500, color: INK, boxSizing: 'border-box', padding: '0 40px', gap: 38}}>
          <b>Finder</b>{!tall && ['File', 'Edit', 'View', 'Go'].map((x) => <span key={x}>{x}</span>)}
          <div style={{flex: 1}} /><Icon n="wifi" s={38} c={INK} /><Icon n="search" s={34} c={INK} /><span>9:41 AM</span>
        </Abs>
        <Abs x={glyph - 10} y={top + 10} style={{width: 72, height: bar - 20, borderRadius: 16, background: open ? 'rgba(20,34,74,.2)' : 'none', display: 'grid', placeItems: 'center'}}>
          <svg viewBox="0 0 18 18" width={48} height={48} style={{transform: `scale(${1 + 0.35 * Math.max(0, Math.sin((f - 720) / 4.8)) * (f < 744 ? 1 : 0)})`}}><g transform="translate(9.25 8.75) rotate(-45)" fill={INK}><path fillRule="evenodd" d="M10.2 0 Q10.2 0.55 9.7 0.7 Q5 1.9 1.3 4.35 Q0.6 4.8 -0.1 4.45 Q-2.4 3.4 -5 2.9 V-2.9 Q-2.4 -3.4 -0.1 -4.45 Q0.6 -4.8 1.3 -4.35 Q5 -1.9 9.7 -0.7 Q10.2 -0.55 10.2 0 Z M1.36 0.5 H6.2 A0.5 0.5 0 0 0 6.2 -0.5 H1.36 A1.45 1.45 0 1 0 1.36 0.5 Z" /><rect x={-8.2} y={-3.5} width={2} height={7} rx={0.7} /></g></svg>
        </Abs>
        <Burst at={MENU.open} x={gx} y={gy} color={MIDNIGHT} r={80} />
        {f > MENU.open && (
          <Abs x={px} y={py} style={{transform: `scale(${open})`, transformOrigin: `${gx - px}px -10px`}}>
            <Zoom s={s} w={380} h={540}>
              <div style={{width: 380, height: 540, background: PAPER, borderRadius: 20, overflow: 'hidden', boxShadow: '0 26px 60px rgba(10,40,50,.38), 0 0 0 1px rgba(0,0,0,.12)', fontFamily: UI, color: INK}}>
                {!page ? <>
                  <div style={{display: 'flex', gap: 8, padding: '12px 12px 10px', alignItems: 'center'}}>
                    <div style={{height: 30, borderRadius: 15, background: '#EDEDEB', display: 'flex', alignItems: 'center', gap: 6, padding: '0 11px', fontSize: 13}}><div style={{width: 9, height: 9, borderRadius: 5, background: accent}} />Notes<Icon n="down" s={11} /></div>
                    <div style={{flex: 1}} /><Circle n="compose" fill={accent} c="#fff" /><Circle n="window" /><Circle n="more" />
                  </div>
                  <div style={{padding: '4px 8px'}}>{[...TRIP, {title: 'Gift ideas', body: 'A very small teapot', time: 'Yesterday'}, {title: 'Band names', body: 'The Soft Returns', time: 'Yesterday'}, {title: 'Standup', body: 'Shipped the thing', time: 'Yesterday'}, {title: 'Bread', body: 'Fold every 30 minutes', time: 'Monday'}].map((n, i) => { const q = pop(f, MENU.open + 5 + i * 3, 14); return <div key={n.title} style={{padding: '7px 10px', borderRadius: 8, background: i === 0 ? 'rgba(28,119,124,.14)' : 'none', opacity: q, transform: `translateY(${(1 - q) * 20}px)`}}><div style={{display: 'flex', fontSize: 13.5}}><b style={{flex: 1, fontWeight: 600}}>{n.title}</b><span style={{fontSize: 11, color: INK2}}>{n.time}</span></div><div style={{fontSize: 12.5, color: INK2, marginTop: 2}}>{n.body}</div></div>; })}</div>
                </> : <>
                  <div style={{display: 'flex', gap: 10, padding: '12px 12px 10px', alignItems: 'center'}}><Circle n="back" /><b style={{flex: 1, fontSize: 14}}>{MENU.title.text.slice(0, t1) || 'New Note'}</b><Circle n="window" /></div>
                  <div style={{padding: '16px 26px', fontFamily: MONO, fontSize: 17}}>
                    <Title>{MENU.title.text.slice(0, t1)}{f < MENU.body.from && <Caret color={accent} />}</Title>
                    {f >= MENU.body.from && <div style={{lineHeight: 1.7, marginTop: 6}}>{MENU.body.text.slice(0, t2)}<Caret color={accent} /></div>}
                  </div>
                </>}
              </div>
            </Zoom>
          </Abs>
        )}
        <Burst at={MENU.newNote} x={nx} y={ny} color={ACCENT.ember[0]} r={70} />
        <Cursor x={cx} y={cy} s={tall ? 1.6 : 1.4} down={down} />
      </AbsoluteFill>
    </AbsoluteFill>
  );
};

// ------------------------------------------------------------------ 5. Columns
const COLS: {h: string; items: [boolean, string][]}[] = [
  {h: 'Pack', items: [[true, 'Tent'], [true, 'Jacket'], [false, 'Camera']]},
  {h: 'Eat', items: [[true, 'Snacks'], [false, 'Soup'], [false, 'Snacks']]},
  {h: 'See', items: [[false, 'Lake'], [false, 'Fort'], [true, 'Otters']]},
  {h: 'Bring', items: [[true, 'Alex'], [false, 'Cards'], [false, 'Dog']]},
];
export const Columns: React.FC = () => {
  const f = useF(), {w, tall} = useStage(), n = 1 + COL_AT.filter((t) => f >= t).length, accent = ACCENT.rose[0];
  const ww = tall ? 960 : 1720, wh = tall ? 760 : 560, fs = tall ? 32 : 44;
  const slide = ease(f, 948, 968, 1, 0);
  const grow = COLS.map((_, i) => (i === 0 ? 1 : pop(f, COL_AT[i - 1], 12, 240)));
  const last = COL_AT.filter((t) => f >= t).pop() ?? S.cols;
  return (
    <AbsoluteFill style={{background: ACCENT.rose[1], transform: `translateX(${slide * w}px)`}}>
      <AbsoluteFill style={{transform: `scale(${bump(f)})`}}>
        <Abs x={0} y={tall ? 270 : 85} w={w} style={{fontFamily: FAT, fontSize: tall ? 134 : 146, whiteSpace: 'nowrap', lineHeight: 1.1, color: MIDNIGHT, textAlign: 'center'}}>
          One note.{tall ? <br /> : ' '}<span style={{display: 'inline-block', color: CREAM, transform: `scale(${0.6 + 0.4 * pop(f, last, 8, 300)}) rotate(${(1 - pop(f, last, 8)) * -14}deg)`, margin: '0 .06em'}}>{['One', 'Two', 'Three', 'Four'][n - 1]}</span> {n > 1 ? 'columns.' : 'column.'}
        </Abs>
        <Abs x={(w - ww) / 2} y={tall ? 690 : 315}>
          <div style={{width: ww, height: wh, background: PAPER, borderRadius: 40, boxShadow: `0 0 0 8px ${MIDNIGHT}, 18px 22px 0 8px ${MIDNIGHT}`, overflow: 'hidden', fontFamily: MONO, color: INK, fontSize: fs}}>
            <div style={{padding: '34px 48px 0'}}><Title>Weekend trip</Title></div>
            <div style={{display: 'flex', marginTop: 24, height: '100%'}}>
              {COLS.map((c, i) => grow[i] > 0.01 && (
                <div key={i} style={{flex: `${grow[i]} 1 0`, minWidth: 0, overflow: 'hidden', borderLeft: i ? '3px solid #D9D9D6' : 'none', padding: `0 0 0 ${tall ? (i ? 22 : 48) : 48}px`, boxSizing: 'border-box'}}>
                  <div style={{opacity: Math.min(1, grow[i])}}><H2>{c.h}</H2>{c.items.map(([on, t], k) => <Check key={k} on={on} accent={accent}>{t}</Check>)}</div>
                </div>
              ))}
            </div>
          </div>
        </Abs>
        <Abs x={0} y={tall ? 1520 : 935} w={w} style={{display: 'flex', justifyContent: 'center', gap: 20}}>{['⌥', '⌘', '\\'].map((k) => <Key key={k} label={k} at={last === S.cols ? -99 : last} size={tall ? 130 : 96} />)}</Abs>
      </AbsoluteFill>
    </AbsoluteFill>
  );
};

// ------------------------------------------------------------------ 6. Workspaces
const note = (title: string, body: string, folder: string, time = '9:41 AM'): Note => ({title, body, folder, time});
const SPACES = [
  {name: 'Work', a: ACCENT.blue, folders: ['Meetings', 'Launch'], notes: [note('Launch list', 'Ship it Friday', 'Launch'), note('Standup', 'Three things', 'Meetings'), note('Ideas', 'Fewer meetings', 'Work')], items: [[true, 'Fix the build'], [true, 'Write the post'], [false, 'Ship it Friday']]},
  {name: 'Recipes', a: ACCENT.ember, folders: ['Soups', 'Baking'], notes: [note('Tomato soup', 'Roast first', 'Soups'), note('Focaccia', 'More oil', 'Baking'), note('Pancakes', 'Tiny ones', 'Recipes')], items: [[true, 'Tomatoes'], [true, 'Garlic'], [false, 'More garlic']]},
  {name: 'Garden', a: ACCENT.forest, folders: ['Beds', 'Seeds'], notes: [note('Spring plan', 'Beans by the fence', 'Beds'), note('Seeds', 'Order early', 'Seeds'), note('Slugs', 'Again', 'Garden')], items: [[true, 'Plant beans'], [false, 'Fix the fence'], [false, 'Forgive slugs']]},
  {name: 'Novel', a: ACCENT.plum, folders: ['Drafts', 'People'], notes: [note('Chapter one', 'It was a bright day', 'Drafts'), note('The keeper', 'Hates boats', 'People'), note('Ending', 'Not yet', 'Novel')], items: [[true, 'Name the hero'], [true, 'Rename the hero'], [false, 'Write the ending']]},
  {name: 'Travel', a: ACCENT.teal, folders: ['Lisbon', 'Someday'], notes: [note('Lisbon', 'Window seat', 'Lisbon'), note('Packing', 'Less than that', 'Travel'), note('Trains', 'All of them', 'Someday')], items: [[true, 'Book the train'], [false, 'Learn “hello”'], [false, 'Pack less']]},
  {name: 'Gifts', a: ACCENT.rose, folders: ['Family', 'Friends'], notes: [note('Mum', 'A small teapot', 'Family'), note('Alex', 'Socks, good ones', 'Friends'), note('Me', 'A nap', 'Gifts')], items: [[true, 'Tiny teapot'], [false, 'Good socks'], [false, 'One long nap']]},
] as const;
export const Spaces: React.FC = () => {
  const f = useF(), {w, tall} = useStage(), i = Math.max(0, SPACE_AT.filter((t) => f >= t).length - 1), sp = SPACES[i], at = SPACE_AT[i];
  const s = tall ? 1.6 : 1.4, ww = tall ? 600 : 760, wh = tall ? 520 : 610, p = pop(f, at, 9, 280);
  const win = <div style={{transform: `scale(${0.93 + 0.07 * p}) rotate(${(1 - p) * (i % 2 ? 4 : -4)}deg)`}}><Zoom s={s} w={ww} h={wh}><Window w={ww} h={wh} accent={sp.a[0]} workspace={sp.name} folders={[...sp.folders]} notes={[...sp.notes]}><div style={{padding: '30px 34px', fontSize: tall ? 19 : 23}}><Title>{sp.notes[0].title}</Title>{sp.items.map(([on, t]) => <Check key={t} on={on} accent={sp.a[0]}>{t}</Check>)}</div></Window></Zoom></div>;
  const keys = <div style={{display: 'flex', gap: 24, alignItems: 'center'}}><Key label="⌘" at={at} size={tall ? 150 : 140} /><Key label={String(i + 1)} at={at} size={tall ? 150 : 140} /><div style={{fontFamily: FAT, fontSize: tall ? 130 : 88, color: CREAM, marginLeft: 16, transform: `scale(${0.6 + 0.4 * p})`, transformOrigin: '0 50%'}}>{sp.name}</div></div>;
  const text = <Big size={tall ? 134 : 122} color={MIDNIGHT} lh={1.05} align={tall ? 'center' : 'left'} lines={tall ? [[['A', 1140], ['color', 1146], ['for', 1152]], [['every', 1158], ['corner', 1164]], [['of', 1170], ['your', 1176], ['life', 1182]]] : [[['A', 1140], ['color', 1146]], [['for', 1152], ['every', 1158]], [['corner', 1164], ['of', 1168]], [['your', 1172], ['life', 1178]]]} />;
  return (
    <AbsoluteFill style={{background: sp.a[1]}}>
      <AbsoluteFill style={{transform: `scale(${bump(f)})`}}>
        {tall ? <><Abs x={0} y={210} w={w}>{text}</Abs><Abs x={(w - ww * s) / 2} y={680}>{win}</Abs><Abs x={(w - ww * s) / 2} y={1555}>{keys}</Abs></>
          : <><Abs x={90} y={130}>{text}</Abs><Abs x={90} y={770}>{keys}</Abs><Abs x={790} y={110}>{win}</Abs></>}
      </AbsoluteFill>
    </AbsoluteFill>
  );
};

// ------------------------------------------------------------------ 7. Your files
const FILES = ['Tomato soup.md', 'Chapter one.md', 'Groceries.md', 'Launch list.md', 'Tiny pancakes.md'];
export const Files: React.FC = () => {
  const f = useF(), {w, h, tall} = useStage(), size = tall ? 168 : 235, bg = CREAM;
  const swap = f >= JUST_AT;
  return (
    <AbsoluteFill style={{background: swap ? ACCENT.blue[1] : bg}}>
      <AbsoluteFill style={{transform: `scale(${bump(f)})`}}>
        {!swap && <AbsoluteFill style={{justifyContent: 'center', alignItems: tall ? 'flex-start' : 'center'}}>
          <div style={{paddingLeft: tall ? 60 : 0}}>
            {(tall ? ['No\naccount.', 'No\ncloud.', 'No fees.'] : ['No account.', 'No cloud.', 'No fees.']).map((t, i) => {
              const at = NO_AT[i], p = pop(f, at, 10, 300), bitten = f >= at + 15, r = size * 0.42;
              return (
                <div key={t} style={{position: 'relative', width: 'fit-content', fontFamily: FAT, fontSize: size, lineHeight: tall ? 0.98 : 1.12, marginBottom: tall ? 46 : 0, whiteSpace: 'pre-line', color: [ACCENT.ember[0], ACCENT.plum[0], ACCENT.forest[0]][i], opacity: f >= at ? 1 : 0, transform: `scale(${2.2 - 1.2 * Math.min(1.05, p)})`, transformOrigin: '30% 50%'}}>
                  {t}
                  {bitten && <svg style={{position: 'absolute', right: 0, top: 0, overflow: 'visible'}} width={1} height={1}><path d={bitePath(size * 0.02, size * (tall && i < 2 ? 1.14 : 0.12), r * (0.75 + 0.25 * pop(f, at + 15, 9, 320, 0.4)), i)} fill={bg} /></svg>}
                </div>
              );
            })}
          </div>
        </AbsoluteFill>}
        {swap && <>
          <Abs x={0} y={tall ? 250 : 95} w={w} style={{zIndex: 10}}><Big size={tall ? 168 : 190} color={MIDNIGHT} align="center" lines={tall ? [[['Just', 1440]], [['your', 1448], ['files.', 1456]]] : [[['Just', 1440], ['your', 1448], ['files.', 1456]]]} /></Abs>
          {FILES.map((name, i) => {
            const p = pop(f, FILES_AT[i], 10, 170), k = i - 2, cw = tall ? 290 : 350, ch = cw * 1.22;
            const x = w / 2 + k * (tall ? 158 : 300) - cw / 2, y = (tall ? h * 0.47 : 440) + Math.abs(k) * (tall ? 46 : 34);
            return (
              <Abs key={name} x={x} y={y - (1 - p) * h} w={cw} style={{height: ch, background: PAPER, borderRadius: 30, zIndex: 5 - Math.abs(k), boxShadow: `0 0 0 7px ${MIDNIGHT}, 10px 14px 0 7px ${MIDNIGHT}`, transform: `rotate(${k * 7 + Math.sin(f / 14 + i) * 1.6}deg)`, padding: 34, boxSizing: 'border-box'}}>
                <div style={{fontFamily: FAT, fontSize: cw * 0.27, color: [ACCENT.ember, ACCENT.plum, ACCENT.forest, ACCENT.blue, ACCENT.rose][i][0], lineHeight: 1}}>.md</div>
                {[1, 0.82, 0.92, 0.55].map((q, j) => <div key={j} style={{height: 13, borderRadius: 7, width: `${q * 100}%`, background: '#DEDEDA', marginTop: 24}} />)}
                <div style={{position: 'absolute', bottom: 26, left: 30, right: 20, fontFamily: MONO, fontWeight: 700, fontSize: cw * 0.072, color: INK, whiteSpace: 'nowrap'}}>{name}</div>
              </Abs>
            );
          })}
          <Abs x={0} y={tall ? 1500 : 965} w={w} style={{textAlign: 'center', fontFamily: MONO, fontWeight: 700, fontSize: tall ? 46 : 42, color: MIDNIGHT, opacity: pop(f, 1476)}}>Plain Markdown, on your Mac.</Abs>
        </>}
      </AbsoluteFill>
    </AbsoluteFill>
  );
};

// ------------------------------------------------------------------ 8. Call to action
export const Cta: React.FC = () => {
  const f = useF(), {tall} = useStage(), icon = tall ? 400 : 300;
  const beat = f < S.end ? Math.exp(-(f % 30) / 6) : 0, press = f >= CTA.click - 1 && f < CTA.click + 7;
  const a = ease(f, 1704, 1734, 0, 1, inOut), btn = pop(f, CTA.button, 9), bw = tall ? 800 : 820;
  const tile = pop(f, S.cta, 11, 420, 0.5), move = ease(f, 1574, 1592, 1, 0, inOut), big = NIB_SIZE(tall) / (icon * 0.862);
  const munch = f >= 1590 && f < S.end ? 24 * Math.max(0, Math.sin(((f % 30) / 30) * Math.PI * 2)) * (f > 1620 ? 0.55 : 1) : 0;
  return (
    <AbsoluteFill style={{background: MIDNIGHT, alignItems: 'center', justifyContent: 'center'}}>
      <div style={{display: 'flex', flexDirection: 'column', alignItems: 'center'}}>
        <div style={{opacity: f >= S.cta ? 1 : 0, transform: `translateY(${move * (tall ? 503 : 297)}px) scale(${(big + (1 - big) * pop(f, S.cta, 13, 170)) * (1 + beat * 0.05)})`}}><AppIcon size={icon} tile={tile} rotate={-45 * pop(f, S.cta, 9, 150)} open={munch} nibColor={tile < 0.7 ? CREAM : MIDNIGHT} /></div>
        <div style={{marginTop: tall ? 60 : 34}}><Big size={tall ? 250 : 230} color={CREAM} align="center" lh={0.98} lines={tall ? [[['Take', 1590], ['a', 1596]], [['nibble.', 1602]]] : [[['Take', 1590], ['a', 1596], ['nibble.', 1602]]]} /></div>
        <div style={{position: 'relative', marginTop: tall ? 70 : 44, transform: `scale(${btn * (press ? 0.93 : 1 + beat * 0.025)})`}}>
          <div style={{width: bw, height: tall ? 158 : 134, borderRadius: 80, background: ACCENT.ember[1], color: '#14224A', fontFamily: FAT, fontSize: tall ? 76 : 72, display: 'grid', placeItems: 'center'}}>Free on GitHub</div>
          <Burst at={CTA.click} x={bw * 0.88} y={72} color={CREAM} r={62} />
          {f > 1700 && <Cursor x={bw * 0.87 + (1 - a) * 700} y={70 + (1 - a) * 460} s={1.6} down={press} />}
        </div>
        <div style={{fontFamily: MONO, fontWeight: 700, fontSize: tall ? 42 : 42, color: CREAM, marginTop: tall ? 60 : 40, opacity: pop(f, CTA.small)}}>github.com/johndevplma/nibble</div>
        <div style={{fontFamily: MONO, fontSize: tall ? 33 : 30, color: '#B9C6EA', marginTop: 18, textAlign: 'center', whiteSpace: 'pre-line', lineHeight: 1.45, opacity: pop(f, CTA.small + 8)}}>{tall ? 'Open source\nApple silicon Mac, macOS 26 or later' : 'Open source. Apple silicon Mac, macOS 26 or later.'}</div>
      </div>
    </AbsoluteFill>
  );
};
