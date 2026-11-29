// The offline notebook: each cell draws the messages that `build.jl` recorded in its own
// WebAssembly viewer. Pan, zoom and ticks run in the viewer; edits and motion replay recorded frames.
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
  attachPointer(canvas, viewer, touch);
  touch();
  return { viewer, canvas, touch };
}

// Mouse and touch input in the viewer's coordinates: logical pixels from the bottom-left corner.
// The viewer numbers buttons 0 = left (zoom to a rectangle), 1 = right (pan), 2 = middle.
function attachPointer(canvas, viewer, touch) {
  const at = (ev) => {
    const r = canvas.getBoundingClientRect();
    return [(ev.clientX - r.left) * WIDTH / r.width, HEIGHT - (ev.clientY - r.top) * HEIGHT / r.height];
  };
  const mods = (ev) => (ev.shiftKey ? 1 : 0) | (ev.ctrlKey || ev.metaKey ? 2 : 0) | (ev.altKey ? 4 : 0);
  const fingers = new Map();
  let pinch = null, tap = null, lastTap = 0;

  canvas.addEventListener("pointerdown", (ev) => {
    canvas.setPointerCapture(ev.pointerId);
    if (ev.pointerType === "mouse") {
      viewer.on_pointer_move(...at(ev));
      viewer.on_pointer_down([0, 2, 1][ev.button] ?? 0, mods(ev));
      return touch();
    }
    fingers.set(ev.pointerId, at(ev));
    tap = fingers.size === 1 ? at(ev) : null;
    if (fingers.size === 1) {
      // One finger pans.
      viewer.on_pointer_move(...at(ev));
      viewer.on_pointer_down(1, 0);
    } else if (fingers.size === 2) {
      // A second finger ends the pan and starts a pinch.
      viewer.on_pointer_up(1);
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
      viewer.on_wheel(0, Math.log(now.distance / pinch.distance) / -Math.log(1 - ZOOM_PER_STEP), 0);
      pinch = now;
    }
    touch();
  });

  const lift = (ev) => {
    if (ev.pointerType === "mouse") {
      viewer.on_pointer_up([0, 2, 1][ev.button] ?? 0);
      return touch();
    }
    if (!fingers.delete(ev.pointerId)) return;
    if (fingers.size === 0 && !pinch) viewer.on_pointer_up(1);
    // A double tap resets the limits, as a ctrl-click does with the mouse.
    const p = at(ev);
    if (tap && Math.hypot(p[0] - tap[0], p[1] - tap[1]) < 8) {
      if (ev.timeStamp - lastTap < 350) {
        viewer.on_pointer_down(0, 2);
        viewer.on_pointer_up(0);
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
    viewer.on_wheel(ev.deltaX / 40, -ev.deltaY / 40, mods(ev));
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

// The stream: the page computes two waveforms every frame, as example 07 does in Julia, and sends
// them to the viewer. The readout splits each frame into the parts that can slow it down.
async function streamCell(root, cell, [first]) {
  const view = await mount(root.querySelector(".slot"), first);
  const ids = cell.ids.map((hex) => BigInt("0x" + hex));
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
      if (cell.ids) return await streamCell(root, cell, parts);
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
