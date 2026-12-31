// Footer strip: the app's glyphs, ordered-dithered into a coarse pixel grid with scanlines and a slow sweep,
// in the spirit of Joshua Tree's footer. Runs only on screen; still under prefers-reduced-motion.
(() => {
  const box = document.querySelector('.glyphs'), canvas = box && box.querySelector('canvas');
  if (!canvas || !window.Path2D) return;
  const G = [
    'M6 8h20a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2zM9 13l4 3-4 3M16 20h7',
    'M16 4a7 7 0 0 0-7 7v5l-3 5h20l-3-5v-5a7 7 0 0 0-7-7zM13 25a3 3 0 0 0 6 0',
    'M6 6h20v20H6zM16 6v20',
    'M12 8a3 3 0 1 0-6 0 3 3 0 1 0 6 0M12 24a3 3 0 1 0-6 0 3 3 0 1 0 6 0M26 12a3 3 0 1 0-6 0 3 3 0 1 0 6 0M9 11v10M23 15c0 5-6 4-12 7',
    'M5 16h4l3-7 5 14 3-7h7',
    'M22 14a8 8 0 1 0-16 0 8 8 0 1 0 16 0M20 20l7 7',
    'M16 4 6 8v7c0 6 4 11 10 13 6-2 10-7 10-13V8zM12 16l3 3 6-6'
  ].map(d => new Path2D(d));
  const J = [new Path2D('M18 13v9c0 4-3 6-8 5'), new Path2D('M22 6.5a4 4 0 1 0-8 0 4 4 0 1 0 8 0')];
  const BAYER = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
  const CELL = matchMedia('(max-width:734px)').matches ? 2 : 3;   // CSS px per dither cell; phones need finer ones or the glyphs turn to mush
  const dark = matchMedia('(prefers-color-scheme: dark)');
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const ink = document.createElement('canvas'), ictx = ink.getContext('2d', { willReadFrequently: true });
  const low = document.createElement('canvas'), lctx = low.getContext('2d');
  const ctx = canvas.getContext('2d');
  let W = 0, H = 0, mask = null, raf = 0, on = false, t0 = performance.now(), last = 0;

  function hex(h) { return [1, 3, 5].map(i => parseInt(h.slice(i, i + 2), 16)); }

  // Coverage of every glyph at cell resolution: red = plain ink, green = accent (the j mark).
  function layout() {
    const r = box.getBoundingClientRect();
    W = Math.max(1, Math.round(r.width / CELL)); H = Math.max(1, Math.round(r.height / CELL));
    ink.width = low.width = W; ink.height = low.height = H;
    const dpr = Math.min(devicePixelRatio || 1, 2);
    canvas.width = Math.round(r.width * dpr); canvas.height = Math.round(r.height * dpr);
    const size = H * 0.62, gap = size * 0.7;
    let fit = Math.max(3, Math.min(G.length + 1, Math.floor((W + gap) / (size + gap))));
    if (fit % 2 === 0) fit -= 1;                    // odd, so the j sits dead centre
    const half = Math.floor((fit - 1) / 2);
    const row = [];                                 // the j sits in the middle, other glyphs around it
    for (let i = 0; i < fit; i++) row.push(i === half ? 'j' : G[(i < half ? i : i - 1) % G.length]);
    const total = fit * size + (fit - 1) * gap, x0 = (W - total) / 2, y0 = (H - size) / 2;
    ictx.clearRect(0, 0, W, H);
    row.forEach((g, i) => {
      ictx.save();
      ictx.translate(x0 + i * (size + gap), y0); ictx.scale(size / 32, size / 32);
      ictx.lineCap = ictx.lineJoin = 'round';
      const paths = g === 'j' ? J : [g], col = g === 'j' ? 'rgb(0,255,0)' : 'rgb(255,0,0)';
      ictx.strokeStyle = col;
      ictx.globalAlpha = 0.22; ictx.lineWidth = 7; paths.forEach(p => ictx.stroke(p));   // soft glow
      ictx.globalAlpha = 1; ictx.lineWidth = g === 'j' ? 3.4 : 2.4; paths.forEach(p => ictx.stroke(p));
      if (g === 'j') { ictx.fillStyle = col; ictx.fill(J[1]); }
      ictx.restore();
    });
    mask = ictx.getImageData(0, 0, W, H).data;
  }

  // The pointer pushes the pixels aside and lights them; a click or tap sends a ripple across.
  let px = -1e4, py = -1e4, rings = [];
  const at = e => { const r = box.getBoundingClientRect(); return [(e.clientX - r.left) / CELL, (e.clientY - r.top) / CELL]; };
  box.addEventListener('pointermove', e => { [px, py] = at(e); });
  box.addEventListener('pointerleave', () => { px = py = -1e4; });
  box.addEventListener('pointerdown', e => { const [x, y] = at(e); rings.push({ x, y, t: performance.now() }); if (rings.length > 6) rings.shift(); });
  box.style.cursor = 'pointer'; box.style.touchAction = 'pan-y';

  function draw(now) {
    if (!mask) return;
    const t = (now - t0) / 1000;
    const isDark = dark.matches;
    const inkRGB = hex(isDark ? '#a1a1a6' : '#6e6e73'), acc = hex(isDark ? '#2997ff' : '#0071e3');
    const img = lctx.createImageData(W, H), d = img.data;
    const band = still ? -1 : ((t * 0.18) % 1.6 - 0.3) * H;             // the sweep, top to bottom
    rings = rings.filter(r => now - r.t < 1400);
    const R = H * 0.45;                                                  // how far the pointer reaches
    for (let y = 0; y < H; y++) {
      const scan = y % 2 ? 0.45 : 1;                                     // scanlines: every other row dimmer
      const sweep = band < 0 ? 0 : Math.exp(-Math.pow((y - band) / (H * 0.1), 2)) * 0.35;
      for (let x = 0; x < W; x++) {
        const i = (y * W + x) * 4;
        let sx = x, sy = y - (still ? 0 : Math.sin(x * 0.045 - t * 2.2) * H * 0.045), hot = 0;   // a slow wave
        const dx = x - px, dy = y - py, dist = Math.hypot(dx, dy);
        if (dist < R) { hot = 1 - dist / R; sx -= dx * hot * 0.6; sy -= dy * hot * 0.6; }        // a lens under the pointer
        for (const r of rings) {
          const age = (now - r.t) / 1400, d0 = Math.hypot(x - r.x, y - r.y), k = Math.exp(-Math.pow((d0 - age * W * 0.7) / 5, 2)) * (1 - age);
          if (k > 0.02) { hot = Math.max(hot, k); sy -= k * 7; }
        }
        sx = Math.round(sx); sy = Math.round(sy);
        if (sx < 0 || sy < 0 || sx >= W || sy >= H) continue;
        const m = (sy * W + sx) * 4;
        const a = mask[m + 3] / 255; if (a === 0) continue;
        const isJ = mask[m + 1] > mask[m];
        const edge = Math.min(1, x / (W * 0.12), (W - x) / (W * 0.12));   // fade at both ends
        const v = Math.min(1, a * edge + sweep * a + hot * a);
        if (v <= (BAYER[(y & 3) * 4 + (x & 3)] + 0.5) / 16) continue;
        const c = hot > 0.6 ? [61, 240, 138] : hot > 0.2 ? [255, 181, 46] : isJ ? acc : inkRGB;   // the faces' green and amber
        d[i] = c[0]; d[i + 1] = c[1]; d[i + 2] = c[2]; d[i + 3] = 255 * scan;
      }
    }
    lctx.putImageData(img, 0, 0);
    ctx.imageSmoothingEnabled = false;
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    ctx.drawImage(low, 0, 0, canvas.width, canvas.height);
  }

  function loop(now) {
    if (!on) { raf = 0; return; }
    if (now - last > 33) { draw(now); last = now; }                     // ~30 fps is plenty for a sweep
    raf = requestAnimationFrame(loop);
  }
  function start() { if (!raf && !still) raf = requestAnimationFrame(loop); }

  layout(); draw(performance.now());
  new ResizeObserver(() => { layout(); draw(performance.now()); }).observe(box);
  dark.addEventListener('change', () => draw(performance.now()));
  if ('IntersectionObserver' in window) {
    new IntersectionObserver(es => { on = es[0].isIntersecting; if (on) start(); }).observe(box);
  }
})();
