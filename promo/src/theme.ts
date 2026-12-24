import {createContext, useContext} from 'react';
import {continueRender, delayRender, interpolate, spring, staticFile, useVideoConfig} from 'remotion';
import {FPS} from './timing';

const handle = delayRender('fonts');
Promise.all([
  new FontFace('Bagel', `url(${staticFile('BagelFatOne.woff2')})`).load(),
  new FontFace('JBMono', `url(${staticFile('JetBrainsMonoNerdFont-Regular.ttf')})`, {weight: '400'}).load(),
  new FontFace('JBMono', `url(${staticFile('JetBrainsMonoNerdFont-Bold.ttf')})`, {weight: '700'}).load(),
  new FontFace('JBMono', `url(${staticFile('JetBrainsMonoNerdFont-Italic.ttf')})`, {weight: '400', style: 'italic'}).load(),
]).then((fonts) => { fonts.forEach((f) => (document.fonts as unknown as Set<FontFace>).add(f)); continueRender(handle); });

export const FAT = 'Bagel, sans-serif';
export const MONO = 'JBMono, monospace';
export const UI = '-apple-system, BlinkMacSystemFont, sans-serif';

/** Colors from the app icon and from Resources/Assets.xcassets (light and dark accent variants). */
export const CREAM = '#FBF6EC', MIDNIGHT = '#1E3A78', PAPER = '#FAFAF9', SIDEBAR = '#EFEFED', INK = '#111111', INK2 = '#6E6E6E';
export const ACCENT = {
  blue: ['#2C5DB0', '#86AAF2'], ember: ['#C4521A', '#F08C52'], forest: ['#2C7A4E', '#6DC290'], plum: ['#7C479C', '#C79AE6'],
  teal: ['#1C777C', '#5EC6CA'], rose: ['#B53A61', '#F08BAA'], ochre: ['#93660E', '#E2B04E'], midnight: ['#1E3A78', '#6F8EE6'],
} as const;

export const useStage = () => { const {width, height} = useVideoConfig(); return {w: width, h: height, tall: height > width}; };
export const Frame = createContext(0);
export const useF = () => useContext(Frame);

/** A springy 0 to 1 that starts at frame `from`. */
export const pop = (f: number, from: number, damping = 11, stiffness = 210, mass = 0.6) =>
  f < from ? 0 : spring({frame: f - from, fps: FPS, config: {damping, stiffness, mass}});
export const ease = (f: number, a: number, b: number, from = 0, to = 1, fn = (t: number) => 1 - (1 - t) ** 3) =>
  interpolate(f, [a, b], [from, to], {extrapolateLeft: 'clamp', extrapolateRight: 'clamp', easing: fn});
export const easeIn = (t: number) => t ** 3;
export const inOut = (t: number) => (t < 0.5 ? 4 * t ** 3 : 1 - (-2 * t + 2) ** 3 / 2);
/** A small camera bump that decays after each beat. */
export const bump = (f: number, amount = 0.014, every = 30) => 1 + amount * Math.exp(-(f % every) / 6);
