{
  const $ = (tag, attrs = {}, ...inside) => { const e = document.createElement(tag); for (const k in attrs) k in e && k != "style" ? e[k] = attrs[k] : e.setAttribute(k, attrs[k]); e.append(...inside); return e };
  const names = Object.keys(SETTINGS), shown = new Set(names), color = s => `var(--${s == "ftbc" ? "none" : s.split("+")[0]})`, dash = s => s.includes("ftbc"), redraw = [];
  const short = n => n >= 1e6 ? +(n / 1e6).toPrecision(2) + "M" : n >= 1e3 ? +(n / 1e3).toPrecision(3) + "k" : String(n);
  const three = n => n == null ? "" : n >= 1000 ? Math.round(n).toLocaleString("en") : String(+n.toPrecision(3));
  const label = (grows, v) => grows == "pixels" ? short(v) + " px" : grows == "markersize" || grows == "linewidth" ? String(v) : short(v);
  // build.py puts the pictures of a plot under each other in one file, in the order of the values.
  const row = (values, v) => `${100 * values.indexOf(v) / (values.length - 1)}%`;
  GROUPS.flatMap(g => g.plots).forEach((p, i) => p.number = i);

  for (const s of names) {
    const i = $("i", { className: dash(s) ? "dashed" : "" }); i.style.setProperty("--c", color(s));
    const b = $("button", { type: "button", id: "show-" + s, "aria-pressed": "true" }, i, SETTINGS[s]);
    b.onclick = () => { shown.has(s) ? shown.delete(s) : shown.add(s); b.setAttribute("aria-pressed", shown.has(s)); redraw.forEach(f => f()) };
    document.getElementById("key").append(b);
  }

  // One chart: a curve for each setting. `log` is for times, which span a factor of a thousand; memory starts at zero.
  function chart(svg, values, of, { own, log, unit, grows, picked, pick }) {
    const W = svg.clientWidth, H = 270, L = 44, R = own.includes("aaa+ftbc") ? 72 : 46, T = 10, B = 42, all = own.filter(s => shown.has(s));
    const lx = Math.log(values[0]), x = v => L + (W - L - R) * (Math.log(v) - lx) / (Math.log(values.at(-1)) - lx);
    const ys = own.flatMap(s => values.map(v => of(s, v))).filter(y => y != null);
    const top = log ? Math.max(20, Math.max(...ys) * 1.15) : Math.max(...ys) * 1.08, low = log ? Math.min(1, Math.min(...ys) * .9) : 0;
    const y = log ? v => T + (H - T - B) * (1 - Math.log(v / low) / Math.log(top / low)) : v => T + (H - T - B) * (1 - v / top);
    const step = [20, 50, 100, 200, 500].find(s => top / s <= 6) ?? 1000;
    const ticks = log ? [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000].filter(t => t >= low && t <= top).filter((t, i, a) => a.length < 7 || /^1/.test(t)) : Array.from({ length: Math.floor(top / step) + 1 }, (_, i) => i * step);
    let out = ticks.map(t => `<path d="M${L} ${y(t)}H${W - R}" stroke="var(--line)"/><text x="${L - 7}" y="${y(t) + 4}" text-anchor="end">${t}</text>`).join("");
    if (log) out += `<path d="M${L} ${y(1000 / 120)}H${W - R}" stroke="var(--soft)" stroke-dasharray="4 4"/><text x="${L + 4}" y="${y(1000 / 120) - 5}">120 FPS</text>`;
    let last = -99;
    values.forEach((v, i) => { const at = x(v), end = i == values.length - 1; if (at - last > 46 || v == picked) { } if (at - last > 46 && (end || x(values.at(-1)) - at > 42)) { last = at; out += `<text x="${at}" y="${H - B + 18}" text-anchor="middle">${label(grows, v)}</text>` } });
    out += `<text x="${(L + W - R) / 2}" y="${H - 4}" text-anchor="middle">${grows == "pixels" ? "pixels of the figure" : grows}</text>`;
    out += `<path d="M${x(picked)} ${T}V${H - B}" stroke="var(--soft)"/>`;
    const ends = [];
    for (const s of all) {
      const at = values.filter(v => of(s, v) != null).map(v => [x(v), y(of(s, v)), v]);
      if (!at.length) continue;
      out += `<path d="M${at.map(p => p[0] + " " + p[1]).join("L")}" fill="none" stroke="${color(s)}" stroke-width="2" stroke-linejoin="round" ${dash(s) ? 'stroke-dasharray="5 4"' : ""}/>` + at.map(p => `<circle cx="${p[0]}" cy="${p[1]}" r="${p[2] == picked ? 5 : 3}" fill="${color(s)}" stroke="var(--bg)" stroke-width="1"/>`).join("");
      ends.push([at.at(-1)[1], s, at.at(-1)[0]]);
    }
    ends.sort((a, b) => a[0] - b[0]); ends.forEach((e, i) => e[3] = i ? Math.max(e[0], ends[i - 1][3] + 15) : e[0]);
    for (let i = ends.length - 1, most = H - B; i >= 0; i--) { ends[i][3] = Math.min(ends[i][3], most); most = ends[i][3] - 15 }
    out += ends.map(e => `<text class="end" x="${e[2] + 8}" y="${e[3] + 4}">${e[1] == "none" ? "off" : e[1]}</text>`).join("");
    svg.innerHTML = out;
    svg.onpointermove = svg.onpointerdown = e => { const at = e.clientX - svg.getBoundingClientRect().left; pick(values.reduce((a, b) => Math.abs(x(b) - at) < Math.abs(x(a) - at) ? b : a)) };
  }

  function card(p, rows) {
    const mine = rows.filter(r => r.plot == p.plot && r.grows == p.grows), values = [...new Set(mine.map(r => r.value))].sort((a, b) => a - b);
    if (!values.length) return "";
    const own = names.filter(s => mine.some(r => r.setting == s));
    const of = key => (s, v) => mine.find(r => r.setting == s && r.value == v)?.[key], ms = of("ms"), mb = of("mb");
    let picked = values.includes(1e5) ? 1e5 : values[Math.floor(values.length / 2)];
    const svg = title => { const e = document.createElementNS("http://www.w3.org/2000/svg", "svg"); e.setAttribute("role", "img"); e.setAttribute("aria-label", title + ", " + p.name); return e };
    const time = svg("Time of a frame"), memory = svg("Graphics memory"), readT = $("div", { className: "read" }), readM = $("div", { className: "read" });
    const whole = $("div", { className: "whole", role: "img", "aria-label": p.name });
    const sizes = $("div", { className: "sizes", role: "group", "aria-label": p.grows }, $("span", { className: "soft" }, (p.grows == "pixels" ? "figure" : p.grows) + ": "));
    const buttons = values.map(v => { const b = $("button", { type: "button", onclick: () => pick(v) }, label(p.grows, v)); sizes.append(b); return b });
    const close = own.map(s => $("div", { role: "img", "aria-label": SETTINGS[s] }));
    const strip = $("div", { className: "close", style: `--n: ${own.length}` }, ...own.map((s, i) => $("figure", {}, close[i], $("figcaption", {}, SETTINGS[s] + (s == "aaa" && /surface|cubes|spheres|band/.test(p.plot) ? " (no effect here)" : "")))));
    const read = (box, of, unit) => box.replaceChildren(...own.filter(s => shown.has(s)).map(s => { const i = $("i", { className: dash(s) ? "dashed" : "" }); i.style.setProperty("--c", color(s)); return $("span", {}, i, `${SETTINGS[s]} ${three(of(s, picked))}`) }), $("span", { className: "soft" }, unit));
    const draw = () => {
      chart(time, values, ms, { own, log: true, grows: p.grows, picked, pick }); chart(memory, values, mb, { own, log: false, grows: p.grows, picked, pick });
      read(readT, ms, "ms"); read(readM, mb, "MB");
      own.forEach((s, i) => close[i].parentNode.hidden = !shown.has(s));
    };
    const show = () => { whole.style.background = `url(w${p.number}.webp) 0 ${row(values, picked)} / 100% ${100 * values.length}%`; close.forEach((e, i) => e.style.background = `url(c${p.number}.webp) ${100 * i / (own.length - 1)}% ${row(values, picked)} / ${100 * own.length}% ${100 * values.length}%`); buttons.forEach((b, i) => b.setAttribute("aria-pressed", values[i] == picked)) };
    const pick = v => { if (v == picked) return; picked = v; show(); draw() };
    const table = $("div", { className: "scroll" }, $("table", {}, $("tr", {}, $("th", {}, p.grows), ...own.map(s => $("th", {}, SETTINGS[s]))), ...values.map(v => $("tr", {}, $("td", {}, label(p.grows, v)), ...own.map(s => $("td", {}, `${three(ms(s, v))} ms, ${mb(s, v)} MB`))))));
    const box = $("article", {}, $("h3", {}, p.name), p.text ? $("p", {}, p.text) : "", $("div", { className: "top" },
      $("div", {}, whole, sizes), $("figure", {}, $("figcaption", {}, "Time of a frame, ms (logarithmic)"), time, readT), $("figure", {}, $("figcaption", {}, "Graphics memory, MB"), memory, readM)),
      strip, $("details", {}, $("summary", {}, "All numbers"), table));
    redraw.push(draw);
    new IntersectionObserver((seen, me) => { if (seen.some(e => e.isIntersecting)) { show(); me.disconnect() } }, { rootMargin: "800px" }).observe(box);
    const resized = new ResizeObserver(draw); resized.observe(time);
    return box;
  }

  fetch("data.json").then(r => r.json()).then(rows => {
    document.getElementById("main").replaceChildren(...GROUPS.flatMap(g => { const cards = g.plots.map(p => card(p, rows)).filter(Boolean); return cards.length ? [$("h2", {}, g.title), g.text ? $("p", {}, g.text) : "", ...cards] : [] }));
  }).catch(e => document.getElementById("main").textContent = "Failed to load the measurements: " + e.message);
}
