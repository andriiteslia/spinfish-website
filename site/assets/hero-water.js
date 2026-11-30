/* Hero water: a ripple surface over a lit bottom with fish — a pike, zanders and a school of perch.
   The pointer (mouse or finger) draws rings and scares the fish; a tap is a cast: the curious ones come to look at it.
   The sun's light runs over the bottom (caustics) and bends with the ripples. */
(function () {
  // 30.11 (redesign E): bright water; it runs in every [data-water] block — the hero and «Скоро в сторах» at the bottom
  const blocks = document.querySelectorAll('[data-water]');
  blocks.forEach((hero, nth) => water(hero, nth));
  function water(hero, nth) {
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;

  const cv = document.createElement('canvas');
  cv.className = 'hero__water';
  cv.setAttribute('aria-hidden', 'true');
  hero.prepend(cv);
  const ctx = cv.getContext('2d');
  const bgc = document.createElement('canvas');             // the bottom with the fish (refracted by the surface)
  const bg = bgc.getContext('2d', { willReadFrequently: true });

  let CELL = 3, w = 0, h = 0, cur, prev, out, base, lit, bgData, fish = [], T0 = performance.now();

  // ---- the light on the bottom: a tileable cell pattern, two layers drifting apart ----
  const TS = 96, tile = new Float32Array(TS * TS);
  (function makeTile() {
    const pts = Array.from({ length: 7 }, () => [Math.random() * TS, Math.random() * TS]);
    for (let y = 0; y < TS; y++) for (let x = 0; x < TS; x++) {
      let d1 = 1e9, d2 = 1e9;
      for (const [px, py] of pts) for (let oy = -TS; oy <= TS; oy += TS) for (let ox = -TS; ox <= TS; ox += TS) {
        const d = Math.hypot(x - px - ox, y - py - oy);
        if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) d2 = d;
      }
      const e = Math.max(0, 1 - (d2 - d1) / 9);
      tile[y * TS + x] = e * e;
    }
  })();
  // smooth (bilinear) sampling: a light that drifts by a fraction of a cell does not jump — no flicker
  const tl = (x, y) => {
    const fx = Math.floor(x), fy = Math.floor(y), ax = x - fx, ay = y - fy;
    const x0 = ((fx % TS) + TS) % TS, y0 = ((fy % TS) + TS) % TS, x1 = (x0 + 1) % TS, y1 = (y0 + 1) % TS;
    const a = tile[y0 * TS + x0], b = tile[y0 * TS + x1], c = tile[y1 * TS + x0], d = tile[y1 * TS + x1];
    return (a + (b - a) * ax) * (1 - ay) + (c + (d - c) * ax) * ay;
  };

  // ---- the fish ----
  // half-width of the body (× length) from the snout (0) to the tail root (1), seen from above
  const SP = {
    pike:   { w: [.034, .05, .062, .066, .064, .058, .048, .036, .024], tail: .16, fin: .05, bars: 0, spots: true, col: [70, 92, 58], speed: .07, burst: 40, shy: 1.1, curious: .9, snap: true },   // the pike: a sharp dart away
    zander: { w: [.012, .04, .066, .08, .08, .07, .052, .034, .02], tail: .17, fin: .055, bars: 6, col: [84, 98, 98], speed: .1, burst: 13, shy: .9, curious: .6, snap: true, kick: .6 },   // the zander: a dart like the pike's, half as strong
    perch:  { w: [.03, .085, .125, .145, .14, .12, .085, .05, .028], tail: .2, fin: .065, bars: 5, col: [86, 100, 56], speed: .16, burst: 6, shy: 1, curious: .55 },
  };
  function width(sp, s) {
    const a = SP[sp].w, f = s * (a.length - 1), i = Math.min(a.length - 2, f | 0), k = f - i;
    return a[i] + (a[i + 1] - a[i]) * k;
  }
  function makeFish() {
    const k = Math.min(1.15, Math.max(.7, w / 380)) * 3 / CELL * .85;         // smaller on a phone
    const list = [{ sp: 'pike', len: 62 * k }, { sp: 'zander', len: 44 * k }];
    if (w > 260) list.push({ sp: 'zander', len: 38 * k });
    const school = w > 260 ? 6 : 4, sx = w * (.55 + Math.random() * .3), sy = h * (.55 + Math.random() * .3), sa = Math.random() * 6.28;
    for (let i = 0; i < school; i++) list.push({ sp: 'perch', len: (20 + Math.random() * 6) * k, x: sx + (Math.random() - .5) * 30, y: sy + (Math.random() - .5) * 20, a: sa });
    return list.map((f) => Object.assign({
      x: Math.random() * w, y: h * (.25 + Math.random() * .7), a: Math.random() * 6.28, v: SP[f.sp].speed,
      depth: Math.random() * .5, ph: Math.random() * 6.28, turn: 0, mode: 'cruise', till: 0, tx: 0, ty: 0, rest: 0,
    }, f));
  }
  // the body bends: a wave runs from the head to the tail, stronger at the tail and when the fish swims faster
  function spine(f, n) {
    const L = f.len, amp = L * (.035 + (SP[f.sp].snap ? .11 * (SP[f.sp].kick || 1) * (f.big || 0) + Math.min(.02, f.v * .05) : Math.min(.06, f.v * .12))), pts = [];
    for (let i = 0; i <= n; i++) {
      const s = i / n, x = L * (.5 - s), y = amp * Math.sin(f.ph - s * 4.2) * (s * s + .08);
      pts.push([x, y]);
    }
    return pts;
  }
  function drawOne(f, shadow) {
    const S = SP[f.sp], L = f.len, n = 14, p = spine(f, n), left = [], right = [];
    for (let i = 0; i <= n; i++) {
      const a = p[Math.max(0, i - 1)], b = p[Math.min(n, i + 1)], dx = b[0] - a[0], dy = b[1] - a[1], d = Math.hypot(dx, dy) || 1;
      const nx = -dy / d, ny = dx / d, hw = width(f.sp, i / n) * L;
      left.push([p[i][0] + nx * hw, p[i][1] + ny * hw]); right.push([p[i][0] - nx * hw, p[i][1] - ny * hw]);
    }
    const c = S.col, depthFade = 1 - f.depth * .45;
    bg.save();
    bg.translate(f.x + (shadow ? 4 + f.depth * 6 : 0), f.y + (shadow ? 6 + f.depth * 9 : 0));
    bg.rotate(f.a);
    bg.fillStyle = shadow ? `rgba(0,30,60,${.3 * depthFade})` : `rgba(${c[0] * depthFade + 36 * (1 - depthFade)},${c[1] * depthFade + 112 * (1 - depthFade)},${c[2] * depthFade + 170 * (1 - depthFade)},.95)`;
    // the body
    bg.beginPath(); bg.moveTo(left[0][0] + L * .012, 0);
    for (const q of left) bg.lineTo(q[0], q[1]);
    for (let i = right.length - 1; i >= 0; i--) bg.lineTo(right[i][0], right[i][1]);
    bg.closePath(); bg.fill();
    // the tail: two lobes, swinging with the end of the spine
    const e = p[n], e2 = p[n - 1], ta = Math.atan2(e[1] - e2[1], e[0] - e2[0]), tl2 = S.tail * L;
    bg.beginPath(); bg.moveTo(e[0], e[1]);
    bg.lineTo(e[0] + Math.cos(ta + .5) * tl2, e[1] + Math.sin(ta + .5) * tl2);
    bg.lineTo(e[0] + Math.cos(ta) * tl2 * .55, e[1] + Math.sin(ta) * tl2 * .55);
    bg.lineTo(e[0] + Math.cos(ta - .5) * tl2, e[1] + Math.sin(ta - .5) * tl2);
    bg.closePath(); bg.fill();
    // the pectoral fins — they paddle
    const fi = Math.round(n * .22), fl = S.fin * L, fp = Math.sin(f.ph * .7) * .25;
    for (const side of [1, -1]) {
      const q = side > 0 ? left[fi] : right[fi];
      bg.beginPath(); bg.moveTo(q[0], q[1]);
      bg.lineTo(q[0] - fl, q[1] + side * fl * (.5 + fp));
      bg.lineTo(q[0] - fl * .6, q[1]);
      bg.closePath(); bg.fill();
    }
    if (!shadow) {
      // the back's pattern: the perch's and the zander's dark bars, the pike's light spots
      bg.globalAlpha = depthFade;
      if (S.bars) {
        // a bar is a soft band across the back, wider in the middle of the body
        bg.fillStyle = f.sp === 'perch' ? 'rgba(14,26,12,.5)' : 'rgba(20,30,34,.32)';
        for (let b = 0; b < S.bars; b++) {
          const s = .22 + b * (.56 / S.bars), u = s * n, i = Math.floor(u), k2 = .45;
          const at = (arr, v) => { const a = arr[Math.floor(v)], c2 = arr[Math.min(n, Math.floor(v) + 1)], r = v - Math.floor(v); return [a[0] + (c2[0] - a[0]) * r, a[1] + (c2[1] - a[1]) * r]; };
          const l1 = at(left, u - k2), l2 = at(left, u + k2), r1 = at(right, u - k2), r2 = at(right, u + k2), m1 = at(p, u - k2 * .4), m2 = at(p, u + k2 * .4);
          bg.beginPath(); bg.moveTo(l1[0], l1[1]); bg.lineTo(l2[0], l2[1]); bg.lineTo(m2[0], m2[1]); bg.lineTo(r2[0], r2[1]); bg.lineTo(r1[0], r1[1]); bg.lineTo(m1[0], m1[1]); bg.closePath(); bg.fill();
        }
      }
      if (S.spots) {
        bg.fillStyle = 'rgba(120,150,90,.35)';
        for (let b = 0; b < 7; b++) {
          const i = 3 + ((b * 5) % (n - 5)), side = b % 2 ? .35 : -.35, q = p[i], hw = width(f.sp, i / n) * L;
          bg.beginPath(); bg.ellipse(q[0], q[1] + side * hw, L * .022, L * .012, 0, 0, 6.28); bg.fill();
        }
      }
      // the dark back line
      bg.strokeStyle = 'rgba(0,0,0,.25)'; bg.lineWidth = Math.max(.8, L * .018);
      bg.beginPath(); bg.moveTo(p[1][0], p[1][1]); for (let i = 2; i < n; i++) bg.lineTo(p[i][0], p[i][1]); bg.stroke();
      bg.globalAlpha = 1;
    }
    bg.restore();
  }

  // ---- the fish's minds ----
  const ptr = { x: -1e4, y: -1e4, on: false, lx: null, ly: null, speed: 0 };
  function steer(f, want, rate, dt) {
    const da = ((want - f.a + Math.PI * 3) % (Math.PI * 2)) - Math.PI;
    f.a += Math.max(-rate, Math.min(rate, da)) * (dt / 16);
  }
  function think(f, now, dt) {
    const S = SP[f.sp], px = ptr.x / CELL, py = ptr.y / CELL;
    let want = f.a, speed = S.speed, rate = .035;
    // the pointer scares — the closer and the faster, the more; the pike is the boldest
    if (ptr.on) {
      const d = Math.hypot(f.x - px, f.y - py), R = (26 + Math.min(40, ptr.speed * 3)) * S.shy;
      if (d < R) {
        // the pike's dart leaves a swirl; still near the pointer after the glide — one more dart
        if (S.snap && (f.mode !== 'flee' || now - (f.dart || 0) > 650)) { splash(f.x, f.y, 260, 2); f.dart = now; }
        f.mode = 'flee'; f.till = now + (S.snap ? 450 : 700) + Math.random() * 500; f.fx = px; f.fy = py;
      }
    }
    if (f.mode === 'flee' && now > f.till) { f.mode = 'cruise'; f.rest = now + 400 + Math.random() * 900; }
    if (f.mode === 'look' && now > f.till) f.mode = 'cruise';
    if (f.mode === 'flee') {
      want = escape(f, Math.atan2(f.y - f.fy, f.x - f.fx)); rate = S.snap ? .45 : .22;
      const left = (f.till - now) / 1000; speed = S.speed * (1 + S.burst * Math.min(1, left * 1.6));
      if (S.snap) speed = now - f.dart < 320 ? S.speed * (1 + S.burst) : S.speed;   // the pike: two strokes, then it glides
    } else if (f.mode === 'look' && now > f.start) {
      const d = Math.hypot(f.tx - f.x, f.ty - f.y);
      want = Math.atan2(f.ty - f.y, f.tx - f.x); rate = .06;
      speed = d < f.len * .9 ? S.speed * .15 : S.speed * 2.2;     // comes close and stops, nose to the ring
    } else {
      // cruise: a slow wandering turn; the perch keep together
      f.turn += ((Math.random() - .5) * .5 - f.turn) * .02;
      want = f.a + f.turn;
      if (now < f.rest) speed = S.speed * .35;
      if (f.sp === 'pike' && Math.sin(now / 2600 + f.ph) > .7) speed = S.speed * .2;   // a pike stands still now and then
      if (f.sp === 'perch') {
        let cx = 0, cy = 0, ax = 0, ay = 0, n = 0, sx = 0, sy = 0;
        for (const o of fish) {
          if (o === f || o.sp !== 'perch') continue;
          const dx = o.x - f.x, dy = o.y - f.y, d = Math.hypot(dx, dy);
          if (d > 60) continue;
          n++; cx += o.x; cy += o.y; ax += Math.cos(o.a); ay += Math.sin(o.a);
          if (d < f.len * .9) { sx -= dx / (d || 1); sy -= dy / (d || 1); }
        }
        if (n) {
          const tx = (cx / n - f.x) * .02 + ax / n + sx * 1.5 + Math.cos(f.a) * 1.5, ty = (cy / n - f.y) * .02 + ay / n + sy * 1.5 + Math.sin(f.a) * 1.5;
          want = Math.atan2(ty, tx) + f.turn * .5;
        }
      }
    }
    // the edges: turn back softly (the fish never leave the water for long)
    const m = f.len * .6;
    if (f.mode !== 'flee') {
      if (f.x < m) want = blend(want, 0, (m - f.x) / m);
      else if (f.x > w - m) want = blend(want, Math.PI, (f.x - w + m) / m);
      if (f.y < h * .12 + m) want = blend(want, Math.PI / 2, (h * .12 + m - f.y) / m);
      else if (f.y > h - m) want = blend(want, -Math.PI / 2, (f.y - h + m) / m);
    }
    steer(f, want, rate, dt);
    const gl = S.snap && f.mode === 'flee' && now - f.dart >= 320;
    f.v += (speed - f.v) * Math.min(1, (f.mode === 'flee' ? (S.snap ? (gl ? .035 : .6) : .25) : .05) * (dt / 16));
    f.x += Math.cos(f.a) * f.v * (dt / 16) * 1.6; f.y += Math.sin(f.a) * f.v * (dt / 16) * 1.6;
    f.x = Math.max(-f.len, Math.min(w + f.len, f.x)); f.y = Math.max(-f.len, Math.min(h + f.len, f.y));
    if (S.snap) {
      // the pike does not flutter: on a dart — two wide strokes of the tail (one cycle in 320 ms), then a glide with a still tail
      const k = now - (f.dart || -1e9);
      if (f.mode === 'flee' && k < 320) { f.ph += (dt / 320) * Math.PI * 2; f.big = 1; }
      else { f.ph += (.03 + Math.min(.15, f.v) * .25) * (dt / 16); f.big = (f.big || 0) * Math.pow(.9, dt / 16); }
    } else f.ph += (.06 + f.v * .9) * (dt / 16);              // the tail beats faster when the fish hurries
    if (f.mode === 'flee' && Math.random() < .04) splash(f.x, f.y, 70, 1);   // a startled fish stirs the surface
  }
  // where to flee: away from the pointer, but towards open water — a fish in a corner slips out along the wall, it does not spin
  function escape(f, away) {
    const top = h * .12, M = f.len * .5;
    let best = away, bestS = -1e9;
    for (let i = 0; i < 24; i++) {
      const a = (i / 24) * Math.PI * 2, cx = Math.cos(a), cy = Math.sin(a);
      // how far the fish can swim this way before a wall
      let room = 1e9;
      if (cx > 1e-3) room = Math.min(room, (w - M - f.x) / cx); else if (cx < -1e-3) room = Math.min(room, (M - f.x) / cx);
      if (cy > 1e-3) room = Math.min(room, (h - M - f.y) / cy); else if (cy < -1e-3) room = Math.min(room, (top + M - f.y) / cy);
      room = Math.max(0, Math.min(room, f.len * 3)) / (f.len * 3);
      const s = Math.cos(a - away) + room * 1.6 - (room < .15 ? 2 : 0);
      if (s > bestS) { bestS = s; best = a; }
    }
    return best;
  }
  function blend(a, b, k) {
    k = Math.max(0, Math.min(1, k));
    const da = ((b - a + Math.PI * 3) % (Math.PI * 2)) - Math.PI;
    return a + da * k;
  }
  function cast(x, y) {                                    // a tap: the curious ones come to look at the ring
    const now = performance.now();
    for (const f of fish) {
      const d = Math.hypot(f.x - x, f.y - y);
      if (d < f.len * 1.2) { f.mode = 'flee'; f.till = now + 900; f.fx = x; f.fy = y; continue; }
      if (d < Math.max(w, h) * .55 && Math.random() < SP[f.sp].curious) {
        f.mode = 'look'; f.start = now + 250 + Math.random() * 700; f.till = f.start + 2600 + Math.random() * 1500;
        const a = Math.random() * 6.28; f.tx = x + Math.cos(a) * 3; f.ty = y + Math.sin(a) * 3;
      }
    }
  }

  // ---- sizes ----
  function size() {
    const r = hero.getBoundingClientRect();
    CELL = r.width >= 900 ? 2 : 2.5;
    w = Math.max(40, Math.ceil(r.width / CELL)); h = Math.max(40, Math.ceil(r.height / CELL));
    cv.width = bgc.width = w; cv.height = bgc.height = h;
    cur = new Float32Array(w * h); prev = new Float32Array(w * h);
    out = ctx.createImageData(w, h); lit = bg.createImageData(w, h);
    // the water's own colour: lighter near the far side, deep near us
    base = new Uint8ClampedArray(w * h * 3);
    for (let y = 0; y < h; y++) {
      const t = y / h, r0 = 44 - 22 * t, g0 = 150 - 62 * t, b0 = 214 - 72 * t;   // bright: sky-blue far, deeper near us
      for (let x = 0; x < w; x++) { const i = (y * w + x) * 3, v = 1 - .12 * Math.abs(x / w - .6); base[i] = r0 * v; base[i + 1] = g0 * v; base[i + 2] = b0 * v; }
    }
    fish = makeFish();
  }

  // ---- the bottom: water + light + shadows + fish ----
  function paintBg(now) {
    const t = (now - T0) / 1000, d = lit.data, q = .9 / CELL;
    for (let y = 0; y < h; y++) {
      const fade = 1 - .55 * (y / h);
      for (let x = 0; x < w; x++) {
        const a = tl(x * q * .9 + t * 1.1, y * q * .9 + t * .45), b = tl(x * q * 1.15 - t * .85 + 37, y * q * 1.15 + t * .65 + 11);
        const c = (Math.min(a, b) * 22 + (a + b) * 2) * fade;
        const i = y * w + x, j = i * 3, o = i * 4;
        d[o] = base[j] + c * .75; d[o + 1] = base[j + 1] + c * .95; d[o + 2] = base[j + 2] + c * .9; d[o + 3] = 255;
      }
    }
    bg.putImageData(lit, 0, 0);
    // deeper fish first; shadows blurred on the bottom, bodies sharper
    const order = fish.slice().sort((p, q) => q.depth - p.depth);
    for (const f of order) drawOne(f, true);
    for (const f of order) drawOne(f, false);
    bgData = bg.getImageData(0, 0, w, h).data;
  }

  // ---- the surface ----
  function splash(cx, cy, force, r = 2) {
    cx |= 0; cy |= 0;
    for (let y = -r; y <= r; y++) for (let x = -r; x <= r; x++) {
      const X = cx + x, Y = cy + y;
      if (X < 1 || Y < 1 || X >= w - 1 || Y >= h - 1 || x * x + y * y > r * r) continue;
      cur[Y * w + X] += force * (1 - (x * x + y * y) / (r * r + 1));
    }
  }
  function step() {
    const dmp = 0.975;
    for (let y = 1; y < h - 1; y++) for (let x = 1, i = y * w + 1; x < w - 1; x++, i++) {
      prev[i] = ((cur[i - 1] + cur[i + 1] + cur[i - w] + cur[i + w]) * 0.5 - prev[i]) * dmp;
    }
    const t = cur; cur = prev; prev = t;
  }
  function render() {
    const o = out.data, k = 0.1;
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const i = y * w + x;
      const dx = x > 0 && x < w - 1 ? cur[i + 1] - cur[i - 1] : 0, dy = y > 0 && y < h - 1 ? cur[i + w] - cur[i - w] : 0;
      // the bottom seen through the surface: sampled smoothly between cells, so a weak wave does not make pixels jump
      let fx = x + dx * k, fy = y + dy * k;
      fx = fx < 0 ? 0 : fx > w - 1.001 ? w - 1.001 : fx; fy = fy < 0 ? 0 : fy > h - 1.001 ? h - 1.001 : fy;
      const x0 = fx | 0, y0 = fy | 0, ax = fx - x0, ay = fy - y0;
      const j00 = (y0 * w + x0) * 4, j10 = j00 + 4, j01 = j00 + w * 4, j11 = j01 + 4;
      const w00 = (1 - ax) * (1 - ay), w10 = ax * (1 - ay), w01 = (1 - ax) * ay, w11 = ax * ay;
      const sh = (dx - dy) * .9, p = i * 4;
      o[p] = bgData[j00] * w00 + bgData[j10] * w10 + bgData[j01] * w01 + bgData[j11] * w11 + sh;
      o[p + 1] = bgData[j00 + 1] * w00 + bgData[j10 + 1] * w10 + bgData[j01 + 1] * w01 + bgData[j11 + 1] * w11 + sh;
      o[p + 2] = bgData[j00 + 2] * w00 + bgData[j10 + 2] * w10 + bgData[j01 + 2] * w01 + bgData[j11 + 2] * w11 + sh * 1.1;
      o[p + 3] = 255;
    }
    ctx.putImageData(out, 0, 0);
  }

  // ---- the pointer ----
  function local(e) { const r = hero.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top, r]; }
  addEventListener('pointermove', (e) => {
    const [x, y, r] = local(e);
    if (x < 0 || y < 0 || x > r.width || y > r.height) { ptr.on = false; ptr.lx = null; return; }
    ptr.on = true; ptr.x = x; ptr.y = y;
    if (ptr.lx != null) {
      const dist = Math.hypot(x - ptr.lx, y - ptr.ly), n = Math.min(8, Math.ceil(dist / (CELL * 3)));
      ptr.speed = ptr.speed * .7 + (dist / CELL) * .3;
      for (let s = 1; s <= n; s++) splash((ptr.lx + (x - ptr.lx) * s / n) / CELL, (ptr.ly + (y - ptr.ly) * s / n) / CELL, Math.min(90, 18 + dist * 0.6), 2);
    }
    ptr.lx = x; ptr.ly = y;
  }, { passive: true });
  addEventListener('pointerdown', (e) => {
    const [x, y, r] = local(e);
    if (x < 0 || y < 0 || x > r.width || y > r.height || e.target.closest('a,button')) return;
    splash(x / CELL, y / CELL, 600, 4); cast(x / CELL, y / CELL);
  }, { passive: true });
  addEventListener('pointerup', (e) => { if (e.pointerType !== 'mouse') { ptr.on = false; ptr.lx = null; } }, { passive: true });
  hero.addEventListener('pointerleave', () => { ptr.on = false; ptr.lx = null; });

  // ---- the loop ----
  let last = performance.now(), nextDrop = 0, seen = true;
  new IntersectionObserver((es) => { seen = es[0].isIntersecting; }).observe(hero);
  function frame(now) {
    const dt = Math.min(50, now - last); last = now;
    if (seen && !document.hidden) {
      ptr.speed *= .92;
      if (now > nextDrop) { splash(Math.random() * w, h * 0.15 + Math.random() * h * 0.85, 200, 2); nextDrop = now + 2500 + Math.random() * 3500; }
      for (const f of fish) think(f, now, dt);
      paintBg(now); step(); step(); render();
    }
    requestAnimationFrame(frame);
  }
  size();
  addEventListener('resize', () => { clearTimeout(size.t); size.t = setTimeout(size, 150); });
  paintBg(performance.now());
  if (still) { render(); if (!nth) window.__heroWater = { fish: () => fish, cell: () => CELL }; return; }
  for (let i = 0; i < 3; i++) splash(Math.random() * w, Math.random() * h, 400, 3);
  requestAnimationFrame(frame);

  if (!nth) window.__heroWater = { fish: () => fish, cell: () => CELL };   // for the site's checks
  }
})();
