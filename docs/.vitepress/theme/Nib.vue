<script setup lang="ts">
// The nib from the app icon. Its halves turn around the ink hole, so it can open like a beak.
const half = 'M540 -15 H62.2 A64 64 0 0 0 -64 0 V4 H-301 V-156 Q-152.5 -179.4 -5 -246.5 Q28 -262 64 -238 Q289.1 -92.9 514.5 -44.2 Q540 -39 540 -22 Z'
</script>
<template>
  <svg class="nib" viewBox="-500 -500 1100 1000" aria-hidden="true" fill="currentColor">
    <g class="jaw top"><path :d="half" /></g>
    <g transform="scale(1 -1)"><g class="jaw"><path :d="half" /></g></g>
    <rect x="-446" y="-190" width="108" height="380" rx="26" />
  </svg>
</template>
<style scoped>
.nib { overflow: visible; }
.jaw { transform-origin: 0 0; animation: chomp 1.6s ease-in-out infinite; }
@keyframes chomp { 0%, 52%, 72%, 100% { transform: rotate(0) } 62%, 84% { transform: rotate(-26deg) } }
@media (prefers-reduced-motion: reduce) { .jaw { animation: none; transform: rotate(-14deg); } }
</style>
