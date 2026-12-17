// The offline notebook: each cell draws the messages that `build.jl` recorded in its own
// WebAssembly viewer. Pan, zoom and ticks run in the viewer; edits and motion replay recorded frames;
// live cells compute new data for their plots and send the plots to the viewer again.
import init, { WebViewer } from "./pkg/wgpu_makie_web.js";

// The size Julia laid the figures out at, in logical pixels. Without Julia the layout cannot change,
// so a narrower screen scales the canvas and the pointer positions.
const WIDTH = 360, HEIGHT = 270;
// Zoom of one scroll step in the viewer (ZOOM_PER_STEP in wgpu-makie-scene).
const ZOOM_PER_STEP = 0.1;

// The parts of a cell that build.jl saved: one base64 text, cut at the byte sizes in cells.json.
async function partsOf(cell) {
  const text = await (await fetch(`cells/${cell.name}.txt`)).text();
  const all = Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
  let at = 0;
  return cell.sizes.map((size) => all.subarray(at, (at += size)));
}

// One viewer on one canvas, redrawn only after a change.
async function mount(slot, first) {
  const canvas = document.createElement("canvas");
  canvas.className = "plot";
  slot.replaceChildren(canvas);
  const dpr = window.devicePixelRatio || 1;
  canvas.width = Math.round(WIDTH * dpr);
  canvas.height = Math.round(HEIGHT * dpr);
  const viewer = await WebViewer.create(canvas);
  // The recorded hello message sets the pixel density that Julia used, so the screen's density comes after it.
  viewer.apply_message_bytes(first);
  viewer.resize(WIDTH, HEIGHT, dpr);
  let dirty = 0;
  const redraw = () => {
    viewer.render_frame();
    // The viewer queues messages for Julia, such as new axis limits; with no Julia they are dropped.
    viewer.drain_outbound_bytes();
    if (--dirty > 0) requestAnimationFrame(redraw);
  };
  // Some frames in a row, so that uploads that arrive one frame late still show.
  const touch = () => { if (dirty <= 0) { dirty = 3; requestAnimationFrame(redraw); } else dirty = 3; };
  // One finger pans a 2D axis, as the right button does, and rotates a 3D scene, as the left one does.
  attachPointer(canvas, viewer, touch, recorded(first).is3d ? 0 : 1);
  touch();
  return { viewer, canvas, touch };
}

// Mouse and touch input in the viewer's coordinates: logical pixels from the top left corner.
// The viewer numbers buttons 0 = left (zoom to a rectangle), 1 = right (pan), 2 = middle.
function attachPointer(canvas, viewer, touch, oneFinger) {
  const at = (ev) => {
    const r = canvas.getBoundingClientRect();
    return [(ev.clientX - r.left) * WIDTH / r.width, (ev.clientY - r.top) * HEIGHT / r.height];
  };
  const mods = (ev) => (ev.shiftKey ? 1 : 0) | (ev.ctrlKey || ev.metaKey ? 2 : 0) | (ev.altKey ? 4 : 0);
  const fingers = new Map();
  let pinch = null, tap = null, lastTap = 0;

  canvas.addEventListener("pointerdown", (ev) => {
    canvas.setPointerCapture(ev.pointerId);
    if (ev.pointerType === "mouse") {
      viewer.on_pointer_move(...at(ev));
      viewer.on_pointer_down(...at(ev), [0, 2, 1][ev.button] ?? 0, mods(ev));
      return touch();
    }
    fingers.set(ev.pointerId, at(ev));
    tap = fingers.size === 1 ? at(ev) : null;
    if (fingers.size === 1) {
      viewer.on_pointer_move(...at(ev));
      viewer.on_pointer_down(...at(ev), oneFinger, 0);
    } else if (fingers.size === 2) {
      // A second finger ends the drag and starts a pinch.
      viewer.on_pointer_up(...at(ev), oneFinger);
      pinch = spread();
    }
    touch();
  });

  canvas.addEventListener("pointermove", (ev) => {
    if (ev.pointerType === "mouse") {
      viewer.on_pointer_move(...at(ev));
      return touch();
    }
    if (!fingers.has(ev.pointerId)) return;
    fingers.set(ev.pointerId, at(ev));
    if (fingers.size === 1) {
      viewer.on_pointer_move(...at(ev));
    } else if (fingers.size === 2 && pinch) {
      // Zoom about the middle of the two fingers by the change of their distance.
      const now = spread();
      viewer.on_pointer_move(...now.middle);
      viewer.on_wheel(...now.middle, 0, Math.log(now.distance / pinch.distance) / -Math.log(1 - ZOOM_PER_STEP), 0, 0, 0);
      pinch = now;
    }
    touch();
  });

  const lift = (ev) => {
    if (ev.pointerType === "mouse") {
      viewer.on_pointer_up(...at(ev), [0, 2, 1][ev.button] ?? 0);
      return touch();
    }
    if (!fingers.delete(ev.pointerId)) return;
    if (fingers.size === 0 && !pinch) viewer.on_pointer_up(...at(ev), oneFinger);
    // A double tap resets the limits, as a ctrl-click does with the mouse.
    const p = at(ev);
    if (tap && Math.hypot(p[0] - tap[0], p[1] - tap[1]) < 8) {
      if (ev.timeStamp - lastTap < 350) {
        viewer.on_pointer_down(...p, 0, 2);
        viewer.on_pointer_up(...p, 0);
        lastTap = 0;
      } else lastTap = ev.timeStamp;
    }
    tap = null;
    if (fingers.size < 2) pinch = null;
    touch();
  };
  canvas.addEventListener("pointerup", lift);
  canvas.addEventListener("pointercancel", lift);

  canvas.addEventListener("wheel", (ev) => {
    ev.preventDefault();
    viewer.on_pointer_move(...at(ev));
    viewer.on_wheel(...at(ev), ev.deltaX / 40, -ev.deltaY / 40, -ev.deltaX, -ev.deltaY, mods(ev));
    touch();
  }, { passive: false });

  function spread() {
    const [a, b] = [...fingers.values()];
    return { distance: Math.max(1, Math.hypot(a[0] - b[0], a[1] - b[1])), middle: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2] };
  }
}

// A cell with an edit: the recorded motion from the plot to the edited plot, and back. The frames
// change the drawn scene in order, so going back to the start mounts a new viewer.
async function editCell(slot, cell, [first, ...frames], button, show) {
  let view = await mount(slot, first);
  let at = 0, playing = false;
  const half = cell.edit.half;
  button.disabled = false;
  button.addEventListener("click", async () => {
    if (playing) return;
    playing = true;
    button.disabled = true;
    if (at === frames.length) { view = await mount(slot, first); at = 0; }
    const stop = at === 0 ? half : frames.length;
    show(stop === half ? "after" : "before");
    const start = performance.now(), from = at;
    await new Promise((done) => {
      const step = (now) => {
        // Play at the 30 frames per second that build.jl recorded.
        const due = Math.min(stop, from + 1 + Math.floor((now - start) / (1000 / 30)));
        while (at < due) view.viewer.apply_message_bytes(frames[at++]);
        view.viewer.render_frame();
        view.viewer.drain_outbound_bytes();
        at < stop ? requestAnimationFrame(step) : done();
      };
      requestAnimationFrame(step);
    });
    view.touch();
    button.textContent = at === half ? "Undo the edit" : "Apply the edit";
    playing = false;
    button.disabled = false;
  });
}

// One `update_plot_buffer` message in MessagePack: it replaces the positions of the plot `id` with
// `values`, three floats (x, y, z) for each point. It is the message that Julia's streaming updates
// should send instead of the whole plot.
function positionsMessage(id, values) {
  const enc = new TextEncoder();
  const head = [];
  const str = (t) => { const b = enc.encode(t); head.push(0xa0 | b.length, ...b); };
  const be32 = (n) => head.push(n >>> 24, (n >>> 16) & 255, (n >>> 8) & 255, n & 255);
  const u32 = (n) => { head.push(0xce); be32(n); };
  head.push(0x86); // a map of six keys
  str("op"); str("update_plot_buffer");
  str("id"); head.push(0xcf); for (let k = 7n; k >= 0n; k--) head.push(Number((id >> (8n * k)) & 255n));
  str("field"); str("positions");
  str("offset_elems"); u32(0);
  str("total_elems"); u32(values.length);
  str("data"); head.push(0x83); str("dtype"); str("f32"); str("len"); u32(values.length);
  str("bytes"); head.push(0xc6); be32(values.byteLength);
  const out = new Uint8Array(head.length + values.byteLength);
  out.set(head);
  out.set(new Uint8Array(values.buffer, values.byteOffset, values.byteLength), head.length);
  return out;
}

// MessagePack, as much of it as the viewer's messages use. Unsigned 64-bit integers, the plot ids,
// read as BigInt; binary values read as Uint8Array views into `bytes`.
function decode(bytes) {
  const dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength), text = new TextDecoder();
  let at = 0;
  const take = (n) => bytes.subarray(at, (at += n));
  const u8 = () => dv.getUint8(at++), u16 = () => ((at += 2), dv.getUint16(at - 2)), u32 = () => ((at += 4), dv.getUint32(at - 4));
  const map = (n) => { const o = {}; for (let i = 0; i < n; i++) { const k = value(); o[k] = value(); } return o; };
  const list = (n) => Array.from({ length: n }, value);
  function value() {
    const b = u8();
    if (b < 0x80) return b;
    if (b < 0x90) return map(b & 15);
    if (b < 0xa0) return list(b & 15);
    if (b < 0xc0) return text.decode(take(b & 31));
    if (b >= 0xe0) return b - 256;
    switch (b) {
      case 0xc0: return null;
      case 0xc2: return false;
      case 0xc3: return true;
      case 0xc4: return take(u8());
      case 0xc5: return take(u16());
      case 0xc6: return take(u32());
      case 0xca: return ((at += 4), dv.getFloat32(at - 4));
      case 0xcb: return ((at += 8), dv.getFloat64(at - 8));
      case 0xcc: return u8();
      case 0xcd: return u16();
      case 0xce: return u32();
      case 0xcf: return ((at += 8), dv.getBigUint64(at - 8));
      case 0xd0: return ((at += 1), dv.getInt8(at - 1));
      case 0xd1: return ((at += 2), dv.getInt16(at - 2));
      case 0xd2: return ((at += 4), dv.getInt32(at - 4));
      case 0xd3: return ((at += 8), Number(dv.getBigInt64(at - 8)));
      case 0xd9: return text.decode(take(u8()));
      case 0xda: return text.decode(take(u16()));
      case 0xdb: return text.decode(take(u32()));
      case 0xdc: return list(u16());
      case 0xdd: return list(u32());
      case 0xde: return map(u16());
      case 0xdf: return map(u32());
    }
    throw new Error(`MessagePack byte 0x${b.toString(16)} is not read by the page`);
  }
  return value();
}

// The opposite of `decode`. A whole number goes as an integer and any other number as a 64-bit
// float; the viewer reads either into its float fields.
function encode(root) {
  const chunks = [], head = [], text = new TextEncoder();
  const be = (n, size) => { for (let k = size - 1; k >= 0; k--) head.push(Math.floor(n / 2 ** (8 * k)) & 255); };
  const str = (t) => { const b = text.encode(t); b.length < 32 ? head.push(0xa0 | b.length) : (head.push(0xdb), be(b.length, 4)); head.push(...b); };
  function value(v) {
    if (v === null || v === undefined) head.push(0xc0);
    else if (v === true || v === false) head.push(v ? 0xc3 : 0xc2);
    else if (typeof v === "bigint") { head.push(0xcf); for (let k = 7n; k >= 0n; k--) head.push(Number((v >> (8n * k)) & 255n)); }
    else if (typeof v === "number") {
      if (Number.isInteger(v) && v >= 0 && v < 2 ** 32) { head.push(0xce); be(v, 4); }
      else if (Number.isInteger(v) && v < 0 && v >= -(2 ** 31)) { head.push(0xd2); be(v >>> 0, 4); }
      else { head.push(0xcb); const f = new DataView(new ArrayBuffer(8)); f.setFloat64(0, v); head.push(...new Uint8Array(f.buffer)); }
    }
    else if (typeof v === "string") str(v);
    else if (v instanceof Uint8Array) { head.push(0xc6); be(v.length, 4); chunks.push(Uint8Array.from(head), v); head.length = 0; }
    else if (Array.isArray(v)) { head.push(0xdd); be(v.length, 4); v.forEach(value); }
    else { const keys = Object.keys(v); head.push(0xdf); be(keys.length, 4); for (const k of keys) { str(k); value(v[k]); } }
  }
  value(root);
  chunks.push(Uint8Array.from(head));
  const out = new Uint8Array(chunks.reduce((n, c) => n + c.length, 0));
  chunks.reduce((at, c) => (out.set(c, at), at + c.length), 0);
  return out;
}

// The recorded `upsert_plot` messages of a cell's first part, by plot id, and whether a scene is 3D.
function recorded(first) {
  const plots = new Map();
  let is3d = false;
  const dv = new DataView(first.buffer, first.byteOffset, first.byteLength);
  for (let at = 0; at < first.length;) {
    const len = dv.getUint32(at, true);
    const msg = decode(first.subarray(at + 4, at + 4 + len));
    at += 4 + len;
    for (const m of msg.op === "batch" ? msg.messages : [msg]) {
      if (m.op === "upsert_plot") plots.set(m.plot.id, m.plot);
      if (m.op === "upsert_scene" && m.scene.camera.is_3d) is3d = true;
    }
  }
  return { plots, is3d };
}

// The floats of a recorded buffer, as a copy the page can change, and back.
const floatsOf = (buf) => new Float32Array(buf.bytes.slice().buffer);
const setFloats = (buf, values) => { buf.bytes = new Uint8Array(values.buffer); buf.len = values.length; };

// Random numbers that are the same on every load.
function seeded(seed) {
  return () => ((seed = (seed * 1664525 + 1013904223) >>> 0) / 2 ** 32);
}

// The data of each live cell. `setup` takes the recorded plots and returns a function of the time in
// seconds and the slider's value, which changes the plots and returns them.
const LIVE = {
  // Three arms of points that turn around the center; the slider winds the arms into a spiral.
  points: (plot) => {
    const p = plot("points"), pos = floatsOf(p.primitive.positions), n = pos.length / 3, rand = seeded(7);
    const radius = Float32Array.from({ length: n }, () => Math.sqrt(rand()) * 1.1);
    const angle = Float32Array.from({ length: n }, () => Math.floor(rand() * 3) * (2 * Math.PI / 3) + 0.4 * (rand() - 0.5));
    setFloats(p.primitive.colors.data, radius.slice());
    return (t, twist) => {
      for (let i = 0; i < n; i++) {
        const a = angle[i] + 0.4 * t + (3 * twist) / (0.15 + radius[i]);
        pos[3 * i] = radius[i] * Math.cos(a); pos[3 * i + 1] = radius[i] * Math.sin(a);
      }
      setFloats(p.primitive.positions, pos);
      return [p];
    };
  },
  // Two wave sources on the x axis; the slider sets the distance between them.
  heatmap: (plot, cell) => {
    const h = plot("field"), tex = h.primitive.colors, w = tex.width, hh = tex.height;
    const values = new Float32Array(w * hh), [x0, x1] = cell.x, [y0, y1] = cell.y, k = 2 * Math.PI / 1.2;
    return (t, distance) => {
      for (let j = 0; j < hh; j++) for (let i = 0; i < w; i++) {
        const x = x0 + (i * (x1 - x0)) / (w - 1), y = y0 + (j * (y1 - y0)) / (hh - 1);
        const r1 = Math.hypot(x - distance / 2, y), r2 = Math.hypot(x + distance / 2, y);
        values[i + w * j] = Math.cos(k * r1 - 3 * t) + Math.cos(k * r2 - 3 * t);
      }
      setFloats(tex.data, values);
      return [h];
    };
  },
  // A ripple from the center that fades with the distance; the slider sets its wave number.
  surface: (plot) => {
    const s = plot("surface"), m = s.primitive, pos = floatsOf(m.positions), n = pos.length / 3;
    const normals = new Float32Array(3 * n), colors = new Float32Array(n);
    return (t, k) => {
      for (let v = 0; v < n; v++) {
        const x = pos[3 * v], y = pos[3 * v + 1], r = Math.hypot(x, y) || 1e-6, fade = Math.exp(-r / 3);
        const z = Math.cos(k * r - 2 * t) * fade;
        // The slope along the radius gives the normal: (-dz/dx, -dz/dy, 1), normalized.
        const slope = (-k * Math.sin(k * r - 2 * t) - Math.cos(k * r - 2 * t) / 3) * fade;
        const nx = -slope * x / r, ny = -slope * y / r, len = Math.hypot(nx, ny, 1);
        pos[3 * v + 2] = z; colors[v] = z;
        normals[3 * v] = nx / len; normals[3 * v + 1] = ny / len; normals[3 * v + 2] = 1 / len;
      }
      setFloats(m.positions, pos);
      if (m.normals) setFloats(m.normals, normals);
      if (m.colors.data && m.colors.width * m.colors.height === n) setFloats(m.colors.data, colors);
      return [s];
    };
  },
  // Each bar's height follows a wave along the channels; the slider sets its wave number.
  bars: (plot) => {
    const b = plot("bars"), start = floatsOf(b.primitive.positions), pos = start.slice(), n = pos.length / 3;
    return (t, k) => {
      // The top corners of a bar are its vertices above zero; the bar is the nearest channel.
      for (let v = 0; v < n; v++) {
        if (start[3 * v + 1] > 0) pos[3 * v + 1] = 5 + 4 * Math.sin(k * Math.round(start[3 * v]) - 2 * t);
      }
      setFloats(b.primitive.positions, pos);
      return [b];
    };
  },
};

// A live cell: Play runs the time, the slider changes the data, and each change sends the changed
// plots to the viewer again, whole.
async function liveCell(root, cell, [first]) {
  const view = await mount(root.querySelector(".slot"), first);
  const { plots } = recorded(first);
  const step = LIVE[cell.name]((key) => plots.get(BigInt("0x" + cell.live[key])), cell);
  const play = root.querySelector("button.play"), slider = root.querySelector("input[type=range]");
  const readout = root.querySelector(".readout");
  let t = 0, playing = false, last = 0, frames = 0, spent = 0, since = 0;
  const show = (now) => {
    const t0 = performance.now();
    for (const p of step(t, Number(slider.value))) view.viewer.apply_message_bytes(encode({ op: "upsert_plot", plot: p }));
    view.viewer.render_frame();
    view.viewer.drain_outbound_bytes();
    spent += performance.now() - t0; frames += 1;
    if (now - since > 500) {
      const rate = since ? (1000 * frames) / (now - since) : 0;
      readout.innerHTML = (playing ? `<span><b>${rate.toFixed(0)}</b> frames/s</span>` : "") +
        `<span>compute, send and draw <b>${(spent / frames).toFixed(1)}</b> ms</span>`;
      frames = 0; spent = 0; since = now;
    }
  };
  const frame = (now) => {
    if (!playing) return;
    t += last ? (now - last) / 1000 : 0;
    last = now;
    show(now);
    requestAnimationFrame(frame);
  };
  play.addEventListener("click", () => {
    playing = !playing; last = 0; since = 0; frames = 0; spent = 0;
    play.textContent = playing ? "Pause" : "Play";
    if (playing) requestAnimationFrame(frame);
  });
  slider.addEventListener("input", () => { if (!playing) show(performance.now()); });
  show(performance.now());
}

// The stream: the page computes two waveforms every frame, as example 07 does in Julia, and sends
// them to the viewer. The readout splits each frame into the parts that can slow it down.
async function streamCell(root, cell, [first]) {
  const view = await mount(root.querySelector(".slot"), first);
  const ids = ["a", "b"].map((key) => BigInt("0x" + cell.live[key]));
  const ui = {
    points: root.querySelector("#stream-points"),
    play: root.querySelector("#stream-play"),
    ramp: root.querySelector("#stream-ramp"),
    readout: root.querySelector(".readout"),
    limits: root.querySelector(".limits"),
    graph: root.querySelector("canvas.history"),
  };
  let n = 0, waves = [], playing = false, phase = 0, last = 0;
  const history = [];
  const sum = { compute: 0, send: 0, draw: 0, frame: 0, count: 0 };
  const resize = () => {
    n = Number(ui.points.value);
    waves = ids.map(() => new Float32Array(3 * n));
  };
  resize();
  ui.points.addEventListener("change", resize);

  // Points of both channels at this phase; the x of each point stays from 0 to 4π. Each wave turns
  // by a fixed angle from one point to the next, so a point costs a few multiplications and no sine:
  // the page stands in for Julia, and must stay cheaper than the viewer it measures.
  const compute = () => {
    const [a, b] = waves, step = (4 * Math.PI) / Math.max(1, n - 1);
    const turn = (angle) => [Math.cos(angle), Math.sin(angle)];
    const [ca, sa] = turn(step), [cb, sb] = turn(2 * step);
    let [xa, ya] = [Math.cos(phase), Math.sin(phase)], [xb, yb] = [Math.cos(1.5 * phase), -Math.sin(1.5 * phase)];
    for (let i = 0; i < n; i++) {
      const j = 3 * i, x = i * step;
      a[j] = x; a[j + 1] = ya;
      b[j] = x; b[j + 1] = 0.55 * xb - 1.5;
      const xa2 = xa * ca - ya * sa, xb2 = xb * cb - yb * sb;
      ya = xa * sa + ya * ca; yb = xb * sb + yb * cb;
      xa = xa2; xb = xb2;
    }
  };

  const frame = (now) => {
    if (!playing) return;
    const t0 = performance.now();
    phase += 0.14;
    compute();
    const t1 = performance.now();
    ids.forEach((id, k) => view.viewer.apply_message_bytes(positionsMessage(id, waves[k])));
    const t2 = performance.now();
    view.viewer.render_frame();
    const t3 = performance.now();
    view.viewer.drain_outbound_bytes();
    if (last) {
      const interval = now - last;
      history.push(interval); if (history.length > 240) history.shift();
      Object.assign(sum, { compute: sum.compute + t1 - t0, send: sum.send + t2 - t1, draw: sum.draw + t3 - t2,
        frame: sum.frame + interval, count: sum.count + 1 });
    }
    last = now;
    if (sum.count >= 20) report();
    requestAnimationFrame(frame);
  };

  const fps = () => (sum.count ? 1000 / (sum.frame / sum.count) : 0);
  let lastFps = 0;
  const report = () => {
    const c = sum.count;
    lastFps = fps();
    ui.readout.innerHTML =
      `<span><b>${lastFps.toFixed(0)}</b> frames/s</span>` +
      `<span>compute <b>${(sum.compute / c).toFixed(1)}</b> ms</span>` +
      `<span>send <b>${(sum.send / c).toFixed(1)}</b> ms</span>` +
      `<span>draw <b>${(sum.draw / c).toFixed(1)}</b> ms</span>`;
    Object.assign(sum, { compute: 0, send: 0, draw: 0, frame: 0, count: 0 });
    drawHistory();
  };

  // Time between frames for the last 240 frames; the lines mark 60 and 30 frames per second.
  const drawHistory = () => {
    const g = ui.graph, ctx = g.getContext("2d"), dpr = window.devicePixelRatio || 1;
    const w = g.clientWidth, h = g.clientHeight;
    g.width = w * dpr; g.height = h * dpr; ctx.scale(dpr, dpr);
    const css = getComputedStyle(root);
    const top = 50, y = (ms) => h - Math.min(ms, top) / top * h;
    ctx.strokeStyle = css.getPropertyValue("--line"); ctx.lineWidth = 1;
    for (const ms of [1000 / 60, 1000 / 30]) { ctx.beginPath(); ctx.moveTo(0, y(ms)); ctx.lineTo(w, y(ms)); ctx.stroke(); }
    ctx.fillStyle = css.getPropertyValue("--muted"); ctx.font = "10px sans-serif";
    ctx.fillText("60/s", 2, y(1000 / 60) - 2); ctx.fillText("30/s", 2, y(1000 / 30) - 2);
    ctx.strokeStyle = css.getPropertyValue("--accent"); ctx.lineWidth = 1.5; ctx.beginPath();
    history.forEach((ms, i) => { const x = (i / 239) * w; i ? ctx.lineTo(x, y(ms)) : ctx.moveTo(x, y(ms)); });
    ctx.stroke();
  };

  const setPlaying = (on) => {
    playing = on; last = 0;
    ui.play.textContent = on ? "Pause" : "Play";
    if (on) requestAnimationFrame(frame); else view.touch();
  };
  ui.play.addEventListener("click", () => setPlaying(!playing));

  // Double the points every two seconds, and note where the frame rate falls below 55 and 30.
  ui.ramp.addEventListener("click", async () => {
    ui.ramp.disabled = true; ui.points.disabled = true;
    const found = [];
    const options = [...ui.points.options].map((o) => Number(o.value));
    setPlaying(true);
    for (const count of options) {
      ui.points.value = String(count); resize();
      await new Promise((r) => setTimeout(r, 2000));
      const rate = lastFps;
      ui.limits.textContent = `${count.toLocaleString()} points per line: ${rate.toFixed(0)} frames/s`;
      found.push([count, rate]);
      if (rate < 20) break;
    }
    const below = (limit) => found.find(([, rate]) => rate < limit);
    const say = (limit) => below(limit) ? `below ${limit} frames/s from ${below(limit)[0].toLocaleString()} points per line` : `never below ${limit} frames/s`;
    ui.limits.textContent = `${say(55)}; ${say(30)}.`;
    ui.ramp.disabled = false; ui.points.disabled = false;
  });
}

export async function start() {
  const status = document.getElementById("status");
  try {
    await init({ module_or_path: "pkg/wgpu_makie_web_bg.wasm" });
  } catch (err) {
    status.textContent = `The viewer did not load: ${err}`;
    status.dataset.state = "error";
    return;
  }
  const cells = await (await fetch("cells/cells.json")).json();
  let failed = 0;
  await Promise.all(cells.map(async (cell) => {
    const root = document.querySelector(`[data-cell="${cell.name}"]`);
    if (!root) return;
    const slot = root.querySelector(".slot");
    try {
      const parts = await partsOf(cell);
      if (cell.name === "stream") return await streamCell(root, cell, parts);
      if (cell.live) return await liveCell(root, cell, parts);
      root.querySelector("code.before").textContent = cell.code;
      if (cell.edit) {
        root.querySelector("code.call").textContent = cell.edit.call;
        root.querySelector("code.after").textContent = cell.edit.code;
        const show = (which) => { root.dataset.showing = which; };
        await editCell(slot, cell, parts, root.querySelector("button.edit"), show);
      } else {
        await mount(slot, parts[0]);
      }
    } catch (err) {
      failed += 1;
      slot.textContent = `This plot did not draw: ${err}`;
      slot.classList.add("failed");
    }
  }));
  status.textContent = failed ? `${failed} of ${cells.length} plots did not draw` : "Drawn in this browser";
  status.dataset.state = failed ? "error" : "ready";
}
