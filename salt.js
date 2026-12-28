// Each shader compares an input with a random number, so that no saved copy of it fits, as on a first visit.
if (self.GPUDevice) {
  const make = GPUDevice.prototype.createShaderModule, random = 1e9 + Math.floor(Math.random() * 1e9)
  const isNumber = type => /^(f32|u32|i32|vec[234]([fui]|<(f32|u32|i32)>))$/.test(type)
  GPUDevice.prototype.createShaderModule = function (settings) {
    const code = settings.code.replace(/(@(?:vertex|fragment|compute)[^{;]*?\bfn\s+\w+\s*\(\s*(?:@\w+(?:\([^)]*\))?\s*)*)(\w+)(\s*:\s*)([\w<>]+)([^{]*\{)/g, (all, start, name, colon, type, rest) => {
      const fields = settings.code.match(new RegExp(`struct\\s+${type}\\s*\\{([^}]*)\\}`))?.[1] ?? ''
      const field = isNumber(type) ? ['', '', type] : [...fields.matchAll(/(\w+)\s*:\s*([\w<>]+)/g)].find(([, , type]) => isNumber(type))
      if (!field) return all
      const kind = field[2].match(/[fui](?=$|32)/)[0], place = name + (field[1] && '.' + field[1]) + (field[2].startsWith('vec') ? '.x' : '')
      return `${start}${name}_given${colon}${type}${rest} var ${name} = ${name}_given; if (${place} == ${random}${kind === 'f' ? '.0' : kind}) { ${place} = 0${kind === 'f' ? '.0' : kind}; } `
    })
    return make.call(this, { ...settings, code })
  }
}
