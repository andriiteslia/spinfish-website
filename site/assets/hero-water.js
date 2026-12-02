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
    pike:   { w: [.034, .05, .062, .066, .064, .058, .048, .036, .024], tail: .16, fin: .05, bars: 0, spots: true, col: [70, 92, 58], speed: .07, burst: 34, shy: 1.1, curious: .9, snap: true, kick: .55 },   // the pike: a sharp dart away
    zander: { w: [.012, .04, .066, .08, .08, .07, .052, .034, .02], tail: .17, fin: .055, bars: 6, col: [84, 98, 98], fins: [120, 130, 125], speed: .1, burst: 13, shy: .9, curious: .6, snap: true, kick: .6 },   // the zander: a dart like the pike's, half as strong
    perch:  { w: [.03, .085, .125, .145, .14, .12, .085, .05, .028], tail: .2, fin: .065, bars: 5, col: [86, 100, 56], fins: [196, 92, 46], speed: .16, burst: 6, shy: 1, curious: .55 },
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
    const bendk = 1 - Math.min(.6, Math.abs(f.kap || 0) * f.len * .7);   // a fish bent into a turn waves its tail less
    const L = f.len, amp = bendk * L * (.035 + (SP[f.sp].snap ? .11 * (SP[f.sp].kick || 1) * (f.big || 0) + Math.min(.02, f.v * .05) : Math.min(.06, f.v * .12))), pts = [];
    for (let i = 0; i <= n; i++) {
      const s = i / n, x = L * (.5 - s), y = amp * Math.sin(f.ph - s * 4.2) * (s * s + .08) + (f.kap || 0) * x * x * .5;
      pts.push([x, y]);
    }
    return pts;
  }
  // 2.12: a more lifelike fish seen from above — a smooth outline, a darker back fading to lighter flanks,
  // see-through fins (forked tail, pectoral and pelvic fins; the perch's and the zander's dorsal fins along the back); no eyes — calm (variant A)
  function outline(left, right, L) {
    const pts = left.concat(right.slice().reverse());
    bg.beginPath();
    bg.moveTo((left[0][0] + right[0][0]) / 2 + L * .014, (left[0][1] + right[0][1]) / 2);
    for (let i = 0; i < pts.length; i++) {
      const a = pts[i], b = pts[(i + 1) % pts.length];
      bg.quadraticCurveTo(a[0], a[1], (a[0] + b[0]) / 2, (a[1] + b[1]) / 2);
    }
    bg.closePath();
  }
  function sides(f, p, n, scale) {
    const L = f.len, left = [], right = [];
    for (let i = 0; i <= n; i++) {
      const a = p[Math.max(0, i - 1)], b = p[Math.min(n, i + 1)], dx = b[0] - a[0], dy = b[1] - a[1], d = Math.hypot(dx, dy) || 1;
      const nx = -dy / d, ny = dx / d, hw = width(f.sp, i / n) * L * scale;
      left.push([p[i][0] + nx * hw, p[i][1] + ny * hw]); right.push([p[i][0] - nx * hw, p[i][1] - ny * hw]);
    }
    return [left, right];
  }
  const mix = (c, k, to) => c.map((v, i) => Math.round(v * k + to[i] * (1 - k)));
  const rgba = (c, a) => `rgba(${c[0]},${c[1]},${c[2]},${a})`;
  function drawOne(f, shadow) {
    const S = SP[f.sp], L = f.len, n = 22, p = spine(f, n), [left, right] = sides(f, p, n, 1);
    const fade = 1 - f.depth * .45, WATER = [36, 112, 170];
    const flank = mix(S.col, fade, WATER), back = mix(S.col.map((v) => v * .72), fade, WATER), ridge = mix(S.col.map((v) => v * .5), fade, WATER);
    const finC = mix(S.fins || S.col, fade, WATER);
    bg.save();
    bg.translate(f.x + (shadow ? 4 + f.depth * 6 : 0), f.y + (shadow ? 6 + f.depth * 9 : 0));
    bg.rotate(f.a);
    // the tail: two curved lobes with a fork, swinging with the end of the spine
    const e = p[n], e2 = p[n - 2], ta = Math.atan2(e[1] - e2[1], e[0] - e2[0]), tl2 = S.tail * L, spread = .42;
    const tip = (da, k) => [e[0] + Math.cos(ta + da) * tl2 * k, e[1] + Math.sin(ta + da) * tl2 * k];
    const u1 = tip(spread, 1), u2 = tip(-spread, 1), fork = tip(0, .5), c1 = tip(spread * .35, .75), c2 = tip(-spread * .35, .75);
    const tw = width(f.sp, 1) * L;
    const tailPath = () => {
      bg.beginPath(); bg.moveTo(right[n][0], right[n][1]);
      bg.quadraticCurveTo(e[0] + Math.cos(ta - .9) * tw, e[1] + Math.sin(ta - .9) * tw, u2[0], u2[1]);
      bg.quadraticCurveTo(c2[0], c2[1], fork[0], fork[1]);
      bg.quadraticCurveTo(c1[0], c1[1], u1[0], u1[1]);
      bg.quadraticCurveTo(e[0] + Math.cos(ta + .9) * tw, e[1] + Math.sin(ta + .9) * tw, left[n][0], left[n][1]);
      bg.closePath();
    };
    // the paired fins: pectoral (behind the head) and pelvic (mid-body), rounded, they paddle
    const fins = [[.2, S.fin * 1.7, .55 + Math.sin(f.ph * .7) * .3], [.47, S.fin * 1.15, .45 + Math.sin(f.ph * .7 + 1.2) * .2]];
    const finPath = (s, len, open, side) => {
      const i = Math.round(n * s), q = side > 0 ? left[i] : right[i], back2 = p[Math.min(n, i + 2)], fwd = p[Math.max(0, i - 2)];
      const ax = back2[0] - fwd[0], ay = back2[1] - fwd[1], d = Math.hypot(ax, ay) || 1, bx = ax / d, by = ay / d, ox = -by * side, oy = bx * side;
      const tx = q[0] + (bx * .8 + ox * open) * len, ty = q[1] + (by * .8 + oy * open) * len;
      bg.beginPath(); bg.moveTo(q[0] - bx * len * .15, q[1] - by * len * .15);
      bg.quadraticCurveTo(q[0] + ox * len * open * 1.1, q[1] + oy * len * open * 1.1, tx, ty);
      bg.quadraticCurveTo(q[0] + bx * len * .7, q[1] + by * len * .7, q[0] + bx * len * .45, q[1] + by * len * .45);
      bg.closePath();
    };
    if (shadow) {
      // a soft shadow on the bottom: the same outline twice, a little apart
      for (const [o, a] of [[0, .16], [1.2, .12]]) {
        bg.save(); bg.translate(o, o * .6); bg.fillStyle = `rgba(0,30,60,${a * fade})`;
        outline(left, right, L); bg.fill(); tailPath(); bg.fill();
        for (const [s, len, open] of fins) for (const side of [1, -1]) { finPath(s, len * L, open, side); bg.fill(); }
        bg.restore();
      }
      bg.restore(); return;
    }
    // fins and tail under the body, see-through
    bg.fillStyle = rgba(finC, .6);
    for (const [s, len, open] of fins) for (const side of [1, -1]) { finPath(s, len * L, open, side); bg.fill(); }
    bg.fillStyle = rgba(flank, .72); tailPath(); bg.fill();
    bg.strokeStyle = rgba(back, .35); bg.lineWidth = Math.max(.5, L * .006);
    for (const k of [-.5, -.2, .2, .5]) { const r = tip(k * spread, .92); bg.beginPath(); bg.moveTo(e[0], e[1]); bg.lineTo(r[0], r[1]); bg.stroke(); }   // the tail's rays
    // the body: lighter flanks, a darker back, a dark ridge — a round body seen from above
    bg.fillStyle = rgba(mix(flank.map((v) => Math.min(255, v * 1.12)), 1, flank), .97); outline(left, right, L); bg.fill();
    bg.save(); outline(left, right, L); bg.clip();
    const [l2, r2] = sides(f, p, n, .66); bg.fillStyle = rgba(back, .6); outline(l2, r2, L); bg.fill();
    const [l3, r3] = sides(f, p, n, .26); bg.fillStyle = rgba(ridge, .55); outline(l3, r3, L); bg.fill();
    // the pattern
    if (S.bars) {
      bg.fillStyle = f.sp === 'perch' ? 'rgba(10,20,8,.42)' : 'rgba(16,24,28,.28)';
      for (let b = 0; b < S.bars; b++) {
        const s = .2 + b * (.6 / S.bars), i = Math.round(s * n), q = p[i], q2 = p[Math.min(n, i + 1)], an = Math.atan2(q2[1] - q[1], q2[0] - q[0]);
        const hw = width(f.sp, s) * L, bw = L * (f.sp === 'perch' ? .045 : .03) * (1 - Math.abs(s - .45));
        bg.save(); bg.translate(q[0], q[1]); bg.rotate(an);
        bg.beginPath(); bg.ellipse(0, 0, bw, hw * 1.1, 0, 0, 6.28); bg.fill(); bg.restore();
      }
    }
    if (S.spots) {
      bg.fillStyle = rgba(mix([170, 190, 120], fade, WATER), .42);
      for (let b = 0; b < 16; b++) {
        const s = .14 + (b % 8) * .1, side = b < 8 ? .62 : -.62, i = Math.round(s * n), q = p[i], hw = width(f.sp, s) * L;
        bg.beginPath(); bg.ellipse(q[0] + ((b * 7) % 3 - 1) * L * .01, q[1] + side * hw * (.75 + ((b * 5) % 3) * .1), L * .016, L * .008, 0, 0, 6.28); bg.fill();
      }
    }
    // light on the flanks — the scales catch the sun
    bg.strokeStyle = `rgba(255,255,240,${.1 * fade})`; bg.lineWidth = Math.max(.6, L * .01);
    bg.beginPath(); for (let i = 3; i < n - 2; i++) { const q = left[i]; i === 3 ? bg.moveTo(q[0], q[1]) : bg.lineTo(q[0], q[1]); } bg.stroke();
    bg.restore();
    // the dorsal fin along the back (perch and zander: a spiny one, then a soft one)
    if (S.bars) {
      bg.strokeStyle = rgba(mix([20, 26, 22], fade, WATER), .55); bg.lineCap = 'round';
      for (const [a, b2, wd] of [[.24, .46, .028], [.5, .7, .02]]) {
        bg.lineWidth = Math.max(.7, L * wd); bg.beginPath();
        for (let i = Math.round(a * n); i <= Math.round(b2 * n); i++) i === Math.round(a * n) ? bg.moveTo(p[i][0], p[i][1]) : bg.lineTo(p[i][0], p[i][1]);
        bg.stroke();
      }
    }
    bg.restore();
  }

  // ---- the fish's minds ----
  const ptr = { x: -1e4, y: -1e4, on: false, lx: null, ly: null, speed: 0 };
  // 2.12: the aquarium — the block's width, and from the header's line down to the block's bottom or the screen's, whichever is higher
  const B = { x0: 0, x1: 0, y0: 0, y1: 0 };
  function bounds() {
    const r = hero.getBoundingClientRect(), vh = innerHeight || document.documentElement.clientHeight;
    B.x0 = 0; B.x1 = w;
    B.y0 = Math.max(h * .12, -r.top / CELL); B.y1 = Math.min(h, (vh - r.top) / CELL);
    if (B.y1 - B.y0 < h * .35) { B.y0 = h * .12; B.y1 = h; }   // the block is nearly scrolled away — the fish have the whole block
  }
  function steer(f, want, rate, dt) {
    const da = ((want - f.a + Math.PI * 3) % (Math.PI * 2)) - Math.PI;
    const turn = Math.max(-rate, Math.min(rate, da)) * (dt / 16);
    f.a += turn;
    return turn;
  }
  function think(f, now, dt) {
    const S = SP[f.sp], px = ptr.x / CELL, py = ptr.y / CELL;
    let want = f.a, speed = S.speed, rate = .035;
    // the pointer scares — the closer and the faster, the more; the pike is the boldest
    if (ptr.on) {
      const d = Math.hypot(f.x - px, f.y - py), R = (26 + Math.min(40, ptr.speed * 3)) * S.shy;
      if (d < R) {
        // the pike's dart leaves a swirl; still near the pointer after the glide — one more dart
        const fresh = f.mode !== 'flee';
        if (S.snap && (fresh || now - (f.dart || 0) > 1100)) { splash(f.x, f.y, 260, 2); f.dart = now; f.fa = null; }
        f.mode = 'flee'; f.till = now + (S.snap ? 650 : 700) + Math.random() * 500; f.fx = px; f.fy = py;
        if (fresh) f.fa = null;
      }
    }
    if (f.mode === 'flee' && now > f.till) { f.mode = 'cruise'; f.rest = now + 400 + Math.random() * 900; }
    if (f.mode === 'look' && now > f.till) f.mode = 'cruise';
    if (f.mode === 'flee') {
      // 2.12: the way out is chosen once per dart and the fish turns along an arc while it speeds up — it does not spin on the spot
      if (f.fa == null) f.fa = escape(f, Math.atan2(f.y - f.fy, f.x - f.fx));
      want = f.fa; rate = S.snap ? (now - f.dart < 420 ? .1 : .05) : .1;
      const left = (f.till - now) / 1000; speed = S.speed * (1 + S.burst * Math.min(1, left * 1.6));
      if (S.snap) speed = now - f.dart < 420 ? S.speed * (1 + S.burst) : S.speed;   // the pike: a stroke, then it glides
    } else if (f.mode === 'look' && now > f.start) {
      const d = Math.hypot(f.tx - f.x, f.ty - f.y);
      want = Math.atan2(f.ty - f.y, f.tx - f.x); rate = .06;
      speed = d < f.len * .9 ? S.speed * .15 : S.speed * 2.2;     // comes close and stops, nose to the ring
    } else {
      // cruise: a slow wandering turn; the perch keep together
      f.turn += ((Math.random() - .5) * .5 - f.turn) * .02;
      want = f.a + f.turn;
      if (now < f.rest) speed = S.speed * .35;
      if (f.sp === 'pike') {
        // 2.12: a calm pike is an ambusher — it hangs still (only the fins scull), then two or three slow strokes of the tail
        // with a gentle turn, then a long straight glide that slowly dies away, and it hangs again
        if (!f.pst || now > f.pnext) {
          const st = f.pst === 'hold' ? 'stroke' : f.pst === 'stroke' ? 'glide' : 'hold';
          f.pst = st; f.pnext = now + (st === 'hold' ? 1500 + Math.random() * 2500 : st === 'stroke' ? 900 + Math.random() * 600 : 1800 + Math.random() * 1800);
          if (st === 'stroke') f.pwant = f.a + (Math.random() - .5) * 1.2;
        }
        if (f.pst === 'hold') { want = f.a; speed = S.speed * .04; rate = 0; }
        else if (f.pst === 'stroke') { want = f.pwant; speed = S.speed * 2.2; rate = .012; }
        else { want = f.a; speed = S.speed * .25; rate = 0; }
      }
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
    // 2.12: the edges are an aquarium's glass — the block's sides and the part of it seen on the screen;
    // a fish turns back softly, and a scared one heading into the glass picks a new way out along it
    const m = f.len * .8;
    if (f.x < B.x0 + m || f.x > B.x1 - m || f.y < B.y0 + m || f.y > B.y1 - m) rate = Math.max(rate, .015);   // even a hanging pike turns from the glass
    if (f.x < B.x0 + m) want = blend(want, 0, (B.x0 + m - f.x) / m);
    else if (f.x > B.x1 - m) want = blend(want, Math.PI, (f.x - B.x1 + m) / m);
    if (f.y < B.y0 + m) want = blend(want, Math.PI / 2, (B.y0 + m - f.y) / m);
    else if (f.y > B.y1 - m) want = blend(want, -Math.PI / 2, (f.y - B.y1 + m) / m);
    if (f.mode === 'flee' && f.fa != null) {
      const ax = Math.cos(f.a), ay = Math.sin(f.a), e2 = f.len * .7;
      if ((ax < 0 && f.x < B.x0 + e2) || (ax > 0 && f.x > B.x1 - e2) || (ay < 0 && f.y < B.y0 + e2) || (ay > 0 && f.y > B.y1 - e2)) { if (now - (f.faAt || 0) > 400) { f.fa = escape(f, f.a); f.faAt = now; } }
    }
    const turned = steer(f, want, rate, dt);
    const gl = S.snap && f.mode === 'flee' && now - f.dart >= 420;
    {   // the glass ahead: slow down before it
      const cx = Math.cos(f.a), cy = Math.sin(f.a); let room = 1e9;
      if (cx > 1e-3) room = Math.min(room, (B.x1 - f.x) / cx); else if (cx < -1e-3) room = Math.min(room, (B.x0 - f.x) / cx);
      if (cy > 1e-3) room = Math.min(room, (B.y1 - f.y) / cy); else if (cy < -1e-3) room = Math.min(room, (B.y0 - f.y) / cy);
      const near = f.len * 1.3; if (room < near) speed *= Math.max(.2, room / near);
    }
    const calm = f.sp === 'pike' && f.mode === 'cruise' ? (f.pst === 'stroke' ? .04 : .012) : .05;
    f.v += (speed - f.v) * Math.min(1, (f.mode === 'flee' ? (S.snap ? (gl ? .035 : .3) : .25) : calm) * (dt / 16));
    f.x += Math.cos(f.a) * f.v * (dt / 16) * 1.6; f.y += Math.sin(f.a) * f.v * (dt / 16) * 1.6;
    // the body bends into the turn (a C-shape): the curvature of the path, softened, at most a strong C
    const step2 = Math.max(S.speed, f.v) * (dt / 16) * 1.6, kmax = .9 / f.len;   // at most ≈ a tenth of the length off the line at the ends
    f.kap = (f.kap || 0) + (Math.max(-kmax, Math.min(kmax, turned / step2 * .5)) - (f.kap || 0)) * Math.min(1, .15 * (dt / 16));
    // the glass: the whole fish stays inside the block; the part off the screen (scrolled away) pushes the fish back gently
    const g = f.len * .45;
    f.x = Math.max(g, Math.min(w - g, f.x)); f.y = Math.max(h * .12 + g * .5, Math.min(h - g, f.y));
    if (f.y < B.y0 + g) f.y += Math.min(B.y0 + g - f.y, 2 * (dt / 16));
    else if (f.y > B.y1 - g) f.y -= Math.min(f.y - B.y1 + g, 2 * (dt / 16));
    if (S.snap) {
      // the pike does not flutter: on a dart — two wide strokes of the tail (one cycle in 320 ms), then a glide with a still tail
      const k = now - (f.dart || -1e9);
      if (f.mode === 'flee' && k < 420) { f.ph += (dt / 420) * Math.PI * 2; f.big = (f.big || 0) + (Math.sin(Math.PI * k / 420) - (f.big || 0)) * Math.min(1, .35 * (dt / 16)); }
      else if (f.sp === 'pike' && f.mode === 'cruise' && f.pst) {
        const beat = f.pst === 'stroke';
        f.ph += (beat ? .1 : .004) * (dt / 16);
        f.big = (f.big || 0) + ((beat ? .3 : 0) - (f.big || 0)) * Math.min(1, .06 * (dt / 16));
      }
      else { f.ph += (.03 + Math.min(.15, f.v) * .25) * (dt / 16); f.big = (f.big || 0) * Math.pow(.95, dt / 16); }
    } else f.ph += (.06 + f.v * .9) * (dt / 16);              // the tail beats faster when the fish hurries
    if (f.mode === 'flee' && Math.random() < .04) splash(f.x, f.y, 70, 1);   // a startled fish stirs the surface
  }
  // where to flee: away from the pointer, but towards open water — a fish in a corner slips out along the wall, it does not spin
  function escape(f, away) {
    const M = f.len * .6;
    let best = away, bestS = -1e9;
    for (let i = 0; i < 24; i++) {
      const a = (i / 24) * Math.PI * 2, cx = Math.cos(a), cy = Math.sin(a);
      // how far the fish can swim this way before a wall
      let room = 1e9;
      if (cx > 1e-3) room = Math.min(room, (B.x1 - M - f.x) / cx); else if (cx < -1e-3) room = Math.min(room, (B.x0 + M - f.x) / cx);
      if (cy > 1e-3) room = Math.min(room, (B.y1 - M - f.y) / cy); else if (cy < -1e-3) room = Math.min(room, (B.y0 + M - f.y) / cy);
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
      if (d < f.len * 1.2) { f.mode = 'flee'; f.till = now + 900; f.fx = x; f.fy = y; f.fa = null; continue; }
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
      bounds();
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
