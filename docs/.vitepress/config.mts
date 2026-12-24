import {defineConfig} from 'vitepress'

// If you get your own domain: set base to '/', site to the new address, and add public/CNAME.
const base = '/nibble/'
const site = 'https://johndevplma.github.io/nibble/'
const repo = 'https://github.com/johndevplma/nibble'
const description = 'The bite-size notes app for your Mac. Plain Markdown files, no account, free and open source.'

export default defineConfig({
  title: 'Nibble',
  description,
  base,
  lang: 'en',
  cleanUrls: true,
  srcExclude: ['GUIDE.md', 'README.md'],
  sitemap: {hostname: site},
  head: [
    ['link', {rel: 'icon', href: `${base}icon.svg`, type: 'image/svg+xml'}],
    ['meta', {name: 'theme-color', content: '#1E3A78'}],
    ['meta', {property: 'og:type', content: 'website'}],
    ['meta', {property: 'og:title', content: 'Nibble: the bite-size notes app for your Mac'}],
    ['meta', {property: 'og:description', content: description}],
    ['meta', {property: 'og:image', content: `${site}social.jpg`}],
    ['meta', {name: 'twitter:card', content: 'summary_large_image'}],
  ],
  themeConfig: {
    logo: '/icon.svg',
    search: {provider: 'local'},
    nav: [
      {text: 'Guide', link: '/guide/install', activeMatch: '/guide/'},
      {text: 'Shortcuts', link: '/guide/shortcuts'},
      {text: 'Help', link: '/help/troubleshooting', activeMatch: '/help/'},
      {text: 'Download', link: `${repo}/releases/latest`},
    ],
    sidebar: [
      {text: 'Start here', items: [
        {text: 'Install Nibble', link: '/guide/install'},
        {text: 'Your first note', link: '/guide/first-note'},
      ]},
      {text: 'Using Nibble', items: [
        {text: 'Notes and folders', link: '/guide/notes'},
        {text: 'Writing', link: '/guide/writing'},
        {text: 'Columns', link: '/guide/columns'},
        {text: 'Menu bar', link: '/guide/menu-bar'},
        {text: 'Workspaces', link: '/guide/workspaces'},
        {text: 'Keyboard shortcuts', link: '/guide/shortcuts'},
        {text: 'Settings', link: '/guide/settings'},
      ]},
      {text: 'Help', items: [
        {text: 'Where your notes are saved', link: '/help/files'},
        {text: 'If something goes wrong', link: '/help/troubleshooting'},
      ]},
      {text: 'For developers', items: [{text: 'Build Nibble yourself', link: '/develop'}]},
    ],
    socialLinks: [{icon: 'github', link: repo}],
    editLink: {pattern: `${repo}/edit/main/docs/:path`, text: 'Suggest a change to this page'},
    outline: [2, 3],
  },
})
