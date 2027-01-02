// node pipeline/check.mjs: check that the page `pipeline` still shows what WgpuMakie does. `frame.js` puts 14 selections of plots together in 2D and 3D, with
// each setting, and this compares them with the frames that WgpuMakie draws of the same plots. Neither may the page name a shader that WgpuMakie doesn't have.
import { readFileSync } from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { N, drawn, empty, layerOf, order, smooth, unpack } from './frame.js'
const read = path => readFileSync(new URL(path, import.meta.url))
const plots = unpack(gunzipSync(read('../figures/pipeline/plots.bin')), 6 * N),
  checks = unpack(gunzipSync(read('../figures/pipeline/checks.bin')), 3 * N)
// A pixel is another one if a color differs by more than 3 of 255. The graphics card rounds its numbers, so `fxaa` can decide otherwise at a few pixels, and with
// `msaa` the samples of `voxels!` have slightly other colors than `figures.jl` finds.
const MOST = 24
const frame = (names, d, setting) =>
  order(names, d, setting).reduce((f, [n, pass]) => drawn(f, layerOf(plots.part(`${d} ${n} ${setting}`)), plots.plots.indexOf(n), n, pass, d), empty())
const faults = []
let worst = 0
for (const d of [2, 3])
  checks.checked.forEach((selection, i) => {
    const names = plots.plots.filter(n => selection.includes(n) && (d == 3 || `2 ${n} none` in plots.parts))
    for (const setting of ['none', 'fxaa', 'gbaa', 'both', 'msaa']) {
      let color
      if (setting == 'msaa') {
        color = new Float32Array(3 * N)
        for (const k of [1, 2, 3, 4])
          frame(names, d, `sample ${k}`).color.forEach((value, j) => {
            color[j] += value / 4
          })
      } else {
        const f = frame(names, d, setting)
        color = names.some(n => plots.smooths[`${d} ${n}`].includes(setting)) ? smooth(f) : f.color
      }
      const real = checks.part(`${d} ${i + 1} ${setting}`)
      let others = 0
      for (let p = 0; p < N; p++) others += [0, 1, 2].some(c => Math.abs(color[3 * p + c] - real[3 * p + c]) > 3)
      worst = Math.max(worst, others)
      if (process.argv.includes('--all')) console.log(others, `${d}D`, setting, names.join(' '))
      if (others > MOST) faults.push(`${others} of ${N} pixels differ in ${d}D with ${setting}: ${names.join(', ')}`)
    }
  })
for (const [name] of new Set(String(read('pipeline.js')).matchAll(/\w+\.wgsl/g))) if (!plots.shaders.includes(name)) faults.push(`WgpuMakie has no ${name}`)
if (faults.length) throw new Error(`The page pipeline no longer shows what WgpuMakie does:\n${faults.join('\n')}`)
console.log(`pipeline: ${2 * checks.checked.length * 5} frames checked, at most ${worst} of ${N} pixels differ`)
