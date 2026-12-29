// Time the ways of `ways.mjs`, or save frames of them.
//   node run.mjs times <width> <height> <frames>      prints a line of JSON for each case and way
//   node run.mjs pictures <folder>                    writes raw RGBA frames and a list of them
import { create, globals } from 'webgpu'
import { writeFileSync, mkdirSync } from 'node:fs'
import { openWays, knots } from './ways.mjs'
Object.assign(globalThis, globals)
const GPU = create([]), gpu = () => GPU
const [, , what, ...rest] = process.argv

if (what === 'times') {
  const [width, height, frames] = rest.map(Number), ways = (process.env.WAYS ?? 'rectangles,thin-coarse,thin-tiles,parts-1,parts-2').split(',')
  const cases = (process.env.CASES ?? '1:1000,1:1000000,1:10000000,10:1000000').split(',').map(c => c.split(':').map(Number))
  for (const lineWidth of (process.env.WIDTHS ?? '3').split(',').map(Number)) for (const [lines, perLine] of cases) {
    const p = await openWays(gpu(), { points: knots(lines, perLine, 0.003), perLine, width, height, lineWidth, ways, neighbours: +(process.env.NEIGHBOURS ?? 0), period: +(process.env.PERIOD ?? 0) })
    // Each way twice, in turns, so that a busy moment of the machine shows.
    for (const round of [1, 2]) for (const way of ways) {
      p.use(way)
      const times = []
      for (let k = -5; k < frames; k++) { p.look(0.4 + 0.01 * Math.max(k, 0)); const t = performance.now(); p.draw(); await p.done(); if (k >= 0) times.push(performance.now() - t) }
      times.sort((a, b) => a - b)
      console.log(JSON.stringify({ lines, perLine, lineWidth, way, round, median: +times[times.length >> 1].toFixed(2), best: +times[0].toFixed(2), errors: p.errors.slice(0, 2) }))
    }
    p.close()
  }
} else {
  const [folder] = rest, list = []
  mkdirSync(folder, { recursive: true })
  // Two figures of 480 x 300 units, at one and two pixels per unit: a line 6 units wide, and ten lines of 2 units that cross.
  const figures = { wide: { lines: 1, perLine: 400, lineWidth: 6, mode: 1, noise: 0 }, crossing: { lines: 10, perLine: 300, lineWidth: 2, mode: 0, noise: 0 }, noisy: { lines: 1, perLine: 200000, lineWidth: 2, mode: 1, noise: 0.01 }, dashed: { lines: 3, perLine: 300, lineWidth: 3, mode: 0, noise: 0, period: 0.15 } }
  for (const [name, f] of Object.entries(figures)) for (const px of [1, 2]) {
    const points = knots(f.lines, f.perLine, f.noise)
    // The reference has 16 samples for each pixel: rectangles with hard edges at four times the size.
    for (const [way, scale, neighbours] of [['thin', 1, 0], ['thin-tiles', 1, 0], ['thin', 1, 2], ['rectangles', 1, 0], ['rectangles', 4, 0]]) {
      const width = 480 * px * scale, height = 300 * px * scale
      const p = await openWays(gpu(), { points, perLine: f.perLine, width, height, lineWidth: f.lineWidth * px * scale, mode: f.mode, ways: [way], neighbours, period: f.period ?? 0 })
      p.use(way); p.look(0.4); p.draw(); await p.done()
      const file = `${name}-${px}-${way}${neighbours || ''}-${scale}.rgba`
      writeFileSync(`${folder}/${file}`, await p.read()); list.push({ file, width, height, name, px, way: way + (neighbours || ''), scale, errors: p.errors.slice(0, 2) })
      p.close()
    }
  }
  writeFileSync(`${folder}/list.json`, JSON.stringify(list))
  console.log(JSON.stringify(list.filter(l => l.errors.length)))
}
process.exit(0)
