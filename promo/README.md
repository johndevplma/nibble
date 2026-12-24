# Nibble promo video

A 31-second promo made with [Remotion](https://www.remotion.dev), in 16:9 (YouTube, X, the README) and 9:16 (Reels, TikTok, Shorts).

| Task | Command |
| --- | --- |
| Install | `npm install` |
| Make the soundtrack and copy the fonts | `npm run audio` |
| Edit with a live preview | `npm run studio` |
| Make everything, into `out/` | `npm run render` |

`src/timing.ts` sets when everything happens, for both picture and sound. After changing it, run `npm run audio` to remake the soundtrack.

The music and effects are synthesized by `scripts/make-audio.ts`, so there are no samples to license. The headline font is Bagel Fat One (SIL Open Font License).
