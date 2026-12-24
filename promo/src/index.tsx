import React from 'react';
import {AbsoluteFill, Audio, Composition, registerRoot, staticFile, useCurrentFrame} from 'remotion';
import {BITES_FILES, BITES_HOOK, BITES_TYPE, FPS, S, TOTAL} from './timing';
import {ACCENT, CREAM, Frame, MIDNIGHT, PAPER, useStage} from './theme';
import {Bite, Bitten, Chomper, NIB_SIZE} from './bites';
import {Columns, Cta, Drop, Files, Hook, Menu, Spaces, Type} from './scenes';

const place = (at: number[], spots: number[][], w: number, h: number, r: number): Bite[] =>
  at.map((t, i) => ({at: t, x: spots[i][0] * w, y: spots[i][1] * h, r, last: i === at.length - 1}));

const Promo: React.FC = () => {
  const f = useCurrentFrame(), {w, h, tall} = useStage(), nib = NIB_SIZE(tall);
  const hook = place(BITES_HOOK, tall
    ? [[.2, .15], [.8, .2], [.75, .46], [.2, .48], [.22, .8], [.8, .82], [.5, .5]]
    : [[.12, .24], [.42, .2], [.76, .2], [.88, .72], [.6, .8], [.2, .78], [.5, .5]], w, h, tall ? 400 : 390);
  const type = place(BITES_TYPE, tall ? [[.85, .2], [.15, .5], [.6, .75]] : [[.88, .25], [.25, .75], [.6, .5]], w, h, 420);
  const files = place(BITES_FILES, tall ? [[.15, .25], [.85, .55], [.5, .5]] : [[.12, .3], [.86, .7], [.5, .5]], w, h, 440);
  return (
    <Frame.Provider value={f}>
      <AbsoluteFill style={{background: MIDNIGHT}}>
        {f < S.drop + 14 && <Hook />}
        {f < S.type && <Bitten bites={hook} crust={CREAM}><Drop /></Bitten>}
        {f >= S.type && f < S.menu + 14 && <Type />}
        {f < S.cols + 10 && <Bitten bites={type} crust={CREAM}><Menu /></Bitten>}
        {f >= 948 && f < S.spaces && <Columns />}
        {f >= S.spaces && f < S.files && <Spaces />}
        {f >= S.files && f < S.cta + 14 && <Files />}
        <Bitten bites={files} crust={CREAM}><Cta /></Bitten>
        <Chomper bites={hook} size={nib} crumbs={[ACCENT.ember[1], '#fff', ACCENT.blue[1]]} land />
        <Chomper bites={type} size={nib} color={MIDNIGHT} hole={CREAM} crumbs={[ACCENT.ochre[1], PAPER, ACCENT.ember[1]]} />
        <Chomper bites={files} size={nib} crumbs={[ACCENT.blue[1], PAPER, ACCENT.rose[1]]} land />
      </AbsoluteFill>
      <Audio src={staticFile('soundtrack.wav')} />
    </Frame.Provider>
  );
};

registerRoot(() => (
  <>
    <Composition id="Wide" component={Promo} width={1920} height={1080} fps={FPS} durationInFrames={TOTAL} />
    <Composition id="Tall" component={Promo} width={1080} height={1920} fps={FPS} durationInFrames={TOTAL} />
  </>
));
