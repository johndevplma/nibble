<script setup lang="ts">
import {computed, ref} from 'vue'
import {withBase} from 'vitepress'
import Nib from './Nib.vue'
import shot from '../../images/nibble.jpg'

const release = 'https://github.com/johndevplma/nibble/releases/latest'
const repo = 'https://github.com/johndevplma/nibble'

// Click a line to see its Markdown, as the editor does when the cursor is on it.
const lines = [
  {raw: '# Weekend trip', html: 'Weekend trip', kind: 'title'},
  {raw: '- [x] Buy snacks', html: 'Buy snacks', kind: 'done'},
  {raw: '- [ ] Pack the tent', html: 'Pack the tent', kind: 'todo'},
  {raw: 'Leave **Friday** at *17:00*', html: 'Leave <b>Friday</b> at <i>17:00</i>', kind: ''},
  {raw: '> Check the forecast', html: 'Check the forecast', kind: 'quote'},
]
const editing = ref(3)

const recent = [
  ['Weekend trip', 'Packing', '9:41 AM'], ['Tomato soup', 'Roast the tomatoes first', '9:12 AM'],
  ['Gift ideas', 'A very small teapot', 'Yesterday'], ['Band names', 'The Soft Returns', 'Yesterday'],
]

const count = ref(3)
const words = ['One column', 'Two columns', 'Three columns', 'Four columns']
const columns = [['Pack', 'Tent', 'Jacket', 'Camera'], ['Eat', 'Snacks', 'Soup', 'Snacks'], ['See', 'Lake', 'Fort', 'Otters'], ['Bring', 'Alex', 'Cards', 'Dog']]

const spaces = [
  {name: 'Work', dark: '#2C5DB0', light: '#86AAF2', title: 'Launch list', items: ['Fix the build', 'Write the post', 'Ship it Friday']},
  {name: 'Recipes', dark: '#C4521A', light: '#F08C52', title: 'Tomato soup', items: ['Tomatoes', 'Garlic', 'More garlic']},
  {name: 'Garden', dark: '#2C7A4E', light: '#6DC290', title: 'Spring plan', items: ['Plant beans', 'Fix the fence', 'Forgive slugs']},
  {name: 'Novel', dark: '#7C479C', light: '#C79AE6', title: 'Chapter one', items: ['Name the hero', 'Rename the hero', 'Write the ending']},
  {name: 'Travel', dark: '#1C777C', light: '#5EC6CA', title: 'Lisbon', items: ['Book the train', 'Learn “hello”', 'Pack less']},
]
const at = ref(2)
const space = computed(() => spaces[at.value])
</script>

<template>
  <main class="l">
    <section class="hero">
      <div class="wrap hero-in">
        <div>
          <h1>The bite-size notes app for your Mac</h1>
          <p class="lead">Write in Markdown that looks finished as you type. Every note is a plain file you own.</p>
          <div class="acts">
            <a class="btn" :href="release">Download free</a>
            <a class="btn ghost" href="#video">Watch the video</a>
          </div>
          <p class="fine">For Macs with Apple silicon and macOS 26 or later. Open source.</p>
        </div>
        <Nib class="hero-nib" />
      </div>
      <img class="shot" :src="shot" width="1100" height="700" alt="Nibble’s main window, with a list of notes beside an open note about a weekend trip">
    </section>

    <section class="ochre bite">
      <div class="wrap two">
        <div>
          <h2>Type it. It’s styled.</h2>
          <p>Headings, checkboxes, quotes and code take shape right where you write them. The symbols step aside, and come back when you return to edit.</p>
          <p><b>Try it:</b> click a line.</p>
        </div>
        <div class="card note">
          <button v-for="(l, i) in lines" :key="l.raw" type="button" :class="['line', editing === i ? 'raw' : l.kind]" :aria-pressed="editing === i" @click="editing = i">
            <span v-if="editing === i">{{ l.raw }}<i class="caret" /></span>
            <span v-else v-html="l.html" />
          </button>
        </div>
      </div>
    </section>

    <section class="teal bite">
      <div class="wrap two flip">
        <div>
          <h2>Thought? Click. Kept.</h2>
          <p>Nibble also lives in your menu bar. Click the nib to jot something down or open a recent note, without leaving what you’re doing.</p>
          <p><a :href="withBase('/guide/menu-bar')">More about the menu bar</a></p>
        </div>
        <div class="desk" aria-hidden="true">
          <div class="bar"><b>Finder</b><span class="sp" /><span class="glyph"><Nib /></span><span>9:41 AM</span></div>
          <div class="pop">
            <div class="pop-top"><span class="chip"><i />Notes</span><span class="sp" /><span class="new">+</span></div>
            <div v-for="(n, i) in recent" :key="n[0]" :class="['row', {on: i === 0}]"><b>{{ n[0] }}</b><small>{{ n[2] }}</small><span>{{ n[1] }}</span></div>
          </div>
        </div>
      </div>
    </section>

    <section class="rose bite">
      <div class="wrap center">
        <h2>One note. {{ words[count - 1] }}.</h2>
        <p>Split a note side by side for lists, plans and comparisons.</p>
        <div class="picks" role="group" aria-label="Number of columns">
          <button v-for="n in 4" :key="n" type="button" class="key" :aria-pressed="count === n" @click="count = n">{{ n }}</button>
        </div>
        <div class="card cols">
          <div class="title">Weekend trip</div>
          <div class="grid">
            <div v-for="(c, i) in columns" v-show="i < count" :key="c[0]" class="col"><b>{{ c[0] }}</b><span v-for="(t, k) in c.slice(1)" :key="k" :class="k ? 'todo' : 'done'">{{ t }}</span></div>
          </div>
        </div>
      </div>
    </section>

    <section class="bite spaces" :style="{'--bg': space.light, '--a': space.dark}">
      <div class="wrap two">
        <div>
          <h2>A color for every corner of your life</h2>
          <p>Keep work, recipes and that novel apart. Each workspace is its own folder with its own color, one shortcut away.</p>
          <div class="picks" role="group" aria-label="Workspace">
            <button v-for="(s, i) in spaces" :key="s.name" type="button" class="key" :aria-pressed="at === i" :aria-label="s.name" @click="at = i">⌘{{ i + 1 }}</button>
          </div>
        </div>
        <div class="card app">
          <div class="side"><b><i />{{ space.name }}</b><span class="on">All Notes</span><span>Trash</span></div>
          <div class="body"><div class="title">{{ space.title }}</div><span v-for="(t, k) in space.items" :key="t" :class="k ? 'todo' : 'done'">{{ t }}</span></div>
        </div>
      </div>
    </section>

    <section class="cream bite">
      <div class="wrap two">
        <div class="nos"><span>No account.</span><span>No cloud.</span><span>No fees.</span></div>
        <div>
          <h2>Just your files.</h2>
          <p>Every note is a Markdown file in a folder you choose. Open it in any other app, back it up your way, and keep it even if you stop using Nibble.</p>
          <p><a :href="withBase('/help/files')">Where your notes are saved</a></p>
        </div>
      </div>
    </section>

    <section id="video" class="night bite">
      <div class="wrap center">
        <h2>Nibble in 31 seconds</h2>
        <video controls playsinline preload="none" :poster="withBase('/promo-poster.jpg')" :src="withBase('/nibble-promo.mp4')" width="1280" height="720">Your browser can’t play this video.</video>
      </div>
    </section>

    <section class="ember bite">
      <div class="wrap two">
        <div>
          <h2>Take a nibble.</h2>
          <p>Free, open source, and small enough to try right now.</p>
          <div class="acts"><a class="btn dark" :href="release">Download free</a><a class="btn line-dark" :href="withBase('/guide/install')">Read the guide</a></div>
        </div>
        <ol class="steps">
          <li>Download the zip, open it, and drag <b>Nibble</b> to Applications.</li>
          <li>Open it. macOS will say it can’t verify the app, because Apple hasn’t checked this version. Close the message.</li>
          <li>In System Settings → Privacy &amp; Security, click <b>Open Anyway</b>. You do this once per version.</li>
        </ol>
      </div>
    </section>

    <footer><div class="wrap"><span>Nibble is free under the MIT License.</span><nav aria-label="Footer"><a :href="withBase('/guide/install')">Guide</a><a :href="withBase('/help/troubleshooting')">Help</a><a :href="repo">GitHub</a></nav></div></footer>
  </main>
</template>

<style scoped>
.l { --night: #1e3a78; --cream: #fbf6ec; --mono: var(--vp-font-family-mono); color: var(--night); font-size: 19px; line-height: 1.55; overflow-x: clip; background: var(--night); }
.wrap { max-width: 1120px; margin: 0 auto; padding: 0 28px; }
section { position: relative; background: var(--bg); padding: 120px 0 150px; scroll-margin-top: 40px; }
/* Each section takes a bite out of the one above it. */
.bite::before { content: ''; position: absolute; left: 0; right: 0; bottom: calc(100% - 1px); height: 44px; background: radial-gradient(circle at 50% 100%, var(--bg) 43px, transparent 44px) 50% 0 / 80px 44px repeat-x; }
.ochre { --bg: #e2b04e } .teal { --bg: #5ec6ca } .rose { --bg: #f08baa } .cream { --bg: #fbf6ec } .night, .hero { --bg: #1e3a78; color: var(--cream) } .ember { --bg: #f08c52 }
.spaces, .spaces::before { transition: background-color .3s; }
h1, h2, .btn, .nos { font-family: Bagel, var(--vp-font-family-base); font-weight: 400; }
h1 { font-size: clamp(50px, 7.4vw, 96px); line-height: .98; text-wrap: balance; }
h2 { font-size: clamp(42px, 5.4vw, 68px); line-height: 1.02; text-wrap: balance; }
p { margin-top: 20px; max-width: 34em; } p a { font-weight: 600; text-decoration: underline; text-underline-offset: 4px; }
.lead { margin-top: 32px; font-size: 23px; line-height: 1.45; } .fine { font-size: 16px; color: #c9d4f0; }

.hero { padding: 84px 0 130px; }
.hero-in { display: grid; grid-template-columns: 1.75fr 1fr; gap: 40px; align-items: center; }
.hero-nib { width: 100%; color: #f08c52; transform: rotate(-24deg); }
.shot { display: block; width: min(1000px, calc(100% - 40px)); height: auto; margin: 72px auto 0; border-radius: 20px; box-shadow: 0 40px 90px rgba(5, 14, 40, .5); }
.acts { display: flex; flex-wrap: wrap; gap: 14px; margin-top: 34px; }
.btn { font-size: 25px; line-height: 1; padding: 19px 32px 21px; border-radius: 40px; background: #f08c52; color: #14224a; transition: transform .16s ease-out; }
.btn:active { transform: scale(.96); } @media (hover: hover) { .btn:hover { transform: translateY(-3px) rotate(-1deg); } }
.ghost { background: none; color: var(--cream); box-shadow: inset 0 0 0 3px #6f8ee6; } .dark { background: var(--night); color: var(--cream); } .line-dark { background: none; color: var(--night); box-shadow: inset 0 0 0 3px var(--night); }
a:focus-visible, button:focus-visible { outline: 4px solid #fff; outline-offset: 3px; box-shadow: 0 0 0 3px #14224a; }

.two { display: grid; grid-template-columns: 1fr 1.1fr; gap: 72px; align-items: center; } .two > * { min-width: 0; } .flip > :first-child { order: 2; }
.center { text-align: center; } .center p { margin-inline: auto; }
.card { background: #fafaf9; color: #111; border-radius: 28px; box-shadow: 0 0 0 5px var(--night), 11px 14px 0 5px var(--night); font-family: var(--mono); text-align: left; }
.note { padding: 26px 22px; font-size: clamp(16px, 2vw, 21px); }
.line { display: block; width: 100%; min-height: 2.3em; text-align: left; padding: .3em .6em; border-radius: 10px; font-family: inherit; color: inherit; } .line.title, .title { font-size: 1.5em; font-weight: 700; }
@media (hover: hover) { .line:hover { background: #efefec; } } .raw { background: #f6e9cc; color: #a3410f; }
.caret { display: inline-block; width: 2px; height: 1.1em; margin-left: 2px; background: currentColor; vertical-align: -.18em; animation: blink 1.1s steps(2) infinite; } @keyframes blink { 50% { opacity: 0 } }
.quote > span { border-left: 4px solid #bdbdbb; padding-left: .7em; }
.todo::before, .done::before { content: ''; display: inline-block; width: .85em; height: .85em; margin-right: .55em; vertical-align: -.08em; border: 2px solid #888; border-radius: .22em; box-sizing: border-box; } .done { color: #6e6e6e; }
.done::before { border: 0; background: var(--a, #1e3a78) url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 10' fill='none' stroke='white' stroke-width='1.8' stroke-linecap='round' stroke-linejoin='round'%3E%3Cpath d='M2 5.2l2.2 2.2L8 2.8'/%3E%3C/svg%3E") center / 86% no-repeat; }

.desk { background: #bfe9ea; border-radius: 28px; box-shadow: 0 0 0 5px var(--night); overflow: hidden; color: #111; font-size: 15px; line-height: 1.4; padding-bottom: 34px; }
.bar { display: flex; align-items: center; gap: 14px; background: #f4fbfb; padding: 7px 20px; font-weight: 500; } .sp { flex: 1; }
.glyph { width: 40px; height: 32px; padding: 4px 8px; border-radius: 8px; background: #cbd6da; } .glyph .nib { width: 100%; height: 100%; transform: rotate(-45deg); }
.pop { width: min(350px, calc(100% - 32px)); margin: 10px 16px 0 auto; background: #fafaf9; border-radius: 20px; padding: 12px 10px 16px; box-shadow: 0 20px 44px rgba(10, 40, 50, .32); }
.pop-top { display: flex; align-items: center; padding: 0 4px 10px; } .chip { background: #ededeb; border-radius: 20px; padding: 5px 13px; } .chip i, .side i { display: inline-block; width: 9px; height: 9px; border-radius: 9px; background: #1c777c; margin-right: 7px; }
.new { width: 32px; height: 32px; border-radius: 16px; background: #1c777c; color: #fff; display: grid; place-items: center; font-size: 22px; line-height: 1; }
.row { display: grid; grid-template-columns: 1fr auto; padding: 8px 11px; border-radius: 9px; } .row span, .row small { color: #63666a; } .row.on { background: #dbe8e8; }

.picks { display: flex; flex-wrap: wrap; gap: 14px; margin-top: 30px; } .center .picks { justify-content: center; }
.key { min-width: 62px; height: 60px; padding: 0 14px; border-radius: 14px; background: #fff; color: #111; font-weight: 600; font-size: 22px; box-shadow: 0 7px 0 #c9c4ba; transition: transform .1s, box-shadow .1s; } .key:active, .key[aria-pressed=true] { transform: translateY(5px); box-shadow: 0 2px 0 #c9c4ba; } .key[aria-pressed=true] { background: var(--night); color: #fff; }
.cols { margin-top: 44px; padding: 30px 0 34px; font-size: 18px; min-height: 290px; } .cols .title { padding: 0 32px 20px; } .cols { --a: #b53a61; }
.grid { display: flex; } .col { flex: 1; min-width: 0; padding: 0 0 0 32px; border-left: 2px solid #d9d9d6; animation: in .28s ease-out; } .col:first-child { border: 0; } .col > * { display: block; line-height: 2; } @keyframes in { from { opacity: 0; transform: translateX(24px) } }
.app { display: grid; grid-template-columns: 170px 1fr; overflow: hidden; min-height: 300px; font-size: 18px; } .side { background: #efefed; padding: 26px 12px; font: 15px var(--vp-font-family-base); } .side > * { display: block; padding: 7px 12px; } .side i { background: var(--a); } .side .on { background: var(--a); color: #fff; border-radius: 9px; }
.body { padding: 26px 28px; } .body > * { display: block; line-height: 2.1; }

.nos { font-size: clamp(54px, 6.6vw, 84px); line-height: 1.08; } .nos span { display: block; white-space: nowrap; } .nos :nth-child(1) { color: #c4521a } .nos :nth-child(2) { color: #7c479c } .nos :nth-child(3) { color: #2c7a4e }
video { display: block; width: 100%; height: auto; margin-top: 44px; border-radius: 24px; background: #14224a; box-shadow: 0 0 0 5px #6f8ee6; }
.steps { counter-reset: s; display: grid; gap: 22px; } .steps li { counter-increment: s; position: relative; padding-left: 70px; min-height: 48px; } .steps li::before { content: counter(s); position: absolute; left: 0; top: 0; width: 48px; height: 48px; border-radius: 24px; background: var(--night); color: var(--cream); display: grid; place-items: center; font: 25px/1 Bagel, sans-serif; }
footer { background: #14224a; color: #c9d4f0; padding: 34px 0; font-size: 16px; } footer .wrap { display: flex; flex-wrap: wrap; gap: 14px 30px; justify-content: space-between; } footer nav { display: flex; gap: 26px; } footer a { color: var(--cream); text-decoration: underline; text-underline-offset: 4px; }

@media (max-width: 820px) {
  section { padding: 80px 0 120px; } .hero { padding: 48px 0 100px; }
  .two { grid-template-columns: minmax(0, 1fr); gap: 48px; } .flip > :first-child { order: 0; }
  .hero-in { grid-template-columns: minmax(0, 1fr); gap: 0; } .hero-nib { width: 190px; order: -1; margin: -10px 0 -10px -14px; } .shot { margin-top: 52px; border-radius: 12px; }
  .picks { gap: 10px; } .key { min-width: 54px; height: 54px; padding: 0 8px; font-size: 19px; }
  .cols { font-size: 13px; min-height: 0; } .cols .title { padding-left: 18px; } .col { padding-left: 10px; } .col:first-child { padding-left: 18px; } .app { grid-template-columns: 120px minmax(0, 1fr); font-size: 14px; } .body { padding: 26px 16px; }
}
@media (prefers-reduced-motion: reduce) { .btn, .key, .spaces, .spaces::before { transition: none; } .col, .caret { animation: none; } }
</style>
