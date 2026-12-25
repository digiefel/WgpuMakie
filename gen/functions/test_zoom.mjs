// Run the compiled functions of `test_zoom.jl` or `test_layout.jl` in Chromium, and compare the results with those of Makie. Playwright has to be installed.
import { readFileSync, readdirSync } from 'node:fs'
import { createRequire } from 'node:module'
const { chromium } = createRequire(process.cwd() + '/')('playwright')

const folder = process.argv[2]
const names = readdirSync(folder).filter(file => file.endsWith('.txt')).map(file => file.slice(0, -4))

// This runs in the page.
const run = async ({ name, file, cases }) => {
  const { instance } = await WebAssembly.instantiate(Uint8Array.from(atob(file), byte => byte.charCodeAt(0)))
  const { memory, take_memory, free_all, [name]: f } = instance.exports
  const bytes = hex => Uint8Array.from(hex.match(/../g), byte => parseInt(byte, 16))
  return cases.filter(([limits, expected]) => {
    free_all()
    const input = take_memory(limits.length / 2), out = take_memory(1 << 12)
    new Uint8Array(memory.buffer).set(bytes(limits), input)
    const length = f(input, out) // This can replace `memory.buffer` by a larger one.
    const found = new Uint8Array(memory.buffer, out, length)
    return bytes(expected).every((byte, i) => byte === found[i]) && found.length === expected.length / 2
  }).length
}

const browser = await chromium.launch()
const page = await browser.newPage()
let failed = false
for (const name of names) {
  const cases = readFileSync(`${folder}/${name}.txt`, 'utf8').trim().split('\n').map(line => line.split(' '))
  const equal = await page.evaluate(run, { name, cases, file: readFileSync(`${folder}/${name}.wasm`).toString('base64') })
  console.log(`${name}: ${equal} of ${cases.length} equal`)
  failed ||= equal !== cases.length
}
await browser.close()
process.exit(failed ? 1 : 0)
