// Run the compiled functions of `test.jl` in Chromium, and compare what they write with what they write in Julia. Playwright has to be
// installed.
import { readFileSync, readdirSync } from 'node:fs'
import { createRequire } from 'node:module'
const { chromium } = createRequire(process.cwd() + '/')('playwright')

const folder = process.argv[2]
const names = readdirSync(folder).filter(file => file.endsWith('.txt')).map(file => file.slice(0, -4))

// This runs in the page. An error ends one calculation, and the next one works again.
const run = async ({ name, file, cases }) => {
  const { instance } = await WebAssembly.instantiate(Uint8Array.from(atob(file), byte => byte.charCodeAt(0)))
  const { memory, take_memory, free_all, [name]: f } = instance.exports
  let equal = 0, milliseconds = 0
  for (const [low, high, expected] of cases) {
    const limits = new Float64Array(new BigUint64Array([BigInt(low), BigInt(high)]).buffer)
    const start = performance.now()
    let bytes = 0, out = 0
    try {
      free_all()
      out = take_memory(1 << 16)
      bytes = f(limits[0], limits[1], out)
    } catch (error) {
      if (!(error instanceof WebAssembly.RuntimeError)) throw error
    }
    milliseconds += performance.now() - start
    const found = Array.from(new Uint8Array(memory.buffer, out, bytes), byte => byte.toString(16).padStart(2, '0')).join('')
    if (found === expected) equal++
  }
  return { equal, milliseconds: milliseconds / cases.length, memory: memory.buffer.byteLength }
}

const browser = await chromium.launch()
const page = await browser.newPage()
let failed = false
for (const name of names) {
  const cases = readFileSync(`${folder}/${name}.txt`, 'utf8').slice(0, -1).split('\n').map(line => line.split(' '))
  for (const file of [name, 'together']) {
    const result = await page.evaluate(run, { name, cases, file: readFileSync(`${folder}/${file}.wasm`).toString('base64') })
    console.log(`${name} in ${file}.wasm: ${result.equal} of ${cases.length} equal, ${result.milliseconds.toFixed(2)} ms each, ${result.memory / 1024} KiB of memory`)
    failed ||= result.equal !== cases.length
  }
}
await browser.close()
process.exit(failed ? 1 : 0)
