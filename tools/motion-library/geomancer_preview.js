'use strict';

const geomancerFx = (() => {
  const tau = Math.PI * 2;
  const clamp = value => Math.max(0, Math.min(1, value));
  const smooth = value => { const x = clamp(value); return x * x * (3 - 2 * x); };
  const rgba = (rgb, opacity) => 'rgba(' + rgb + ',' + clamp(opacity) + ')';
  let seed = 2435;
  function random() {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return seed / 4294967296;
  }
  const ground = Array.from({length: 190}, () => {
    const yaw = random() * tau, radius = .15 + 1.15 * Math.sqrt(random());
    return {yaw, radius, height: .035 + random() * .12, drift: random() * tau, color: random()};
  });
  const debris = Array.from({length: 50}, (_, i) => ({
    yaw: i * 2.39996, radius: .45 + random() * .78, height: .12 + random() * 1.03,
    rate: 1.72 + random() * .88, phase: random() * tau, size: .035 + random() * .055,
    delay: random() * .52, grass: i % 3 !== 0,
  }));
  const butterflies = Array.from({length: 4}, (_, i) => ({
    yaw: i * tau / 4, radius: .83 + random() * .29, height: .60 + .20 * i,
    rate: 1.13 + .07 * i, phase: random() * tau, delay: .24 + .08 * i, variant: i % 2,
  }));
  const birds = Array.from({length: 3}, (_, i) => ({
    yaw: .3 + i * tau / 3, radius: 1.11 + random() * .13, height: 1.4 + random() * .32,
    rate: .95 + random() * .17, phase: random() * tau, delay: i * .14 + .26,
  }));
  const glitter = Array.from({length: 3}, (_, i) => ({
    yaw: .55 + i * tau / 3, radius: .66 + .11 * i, rate: 2.5 + .16 * i,
    height: .65 + .28 * i, phase: i * 2.1, delay: .12 + i * .15,
  }));

  function fill(ctx, project, points, rgb, alpha) {
    ctx.beginPath();
    points.forEach((point, index) => index ? ctx.lineTo(...project(point)) : ctx.moveTo(...project(point)));
    ctx.closePath();
    ctx.fillStyle = rgba(rgb, alpha);
    ctx.fill();
  }

  function flight(origin, entry, t, disperse) {
    const yaw = entry.yaw + entry.rate * t + .18 * Math.sin(t * 3.4 + entry.phase);
    const r = entry.radius + .09 * Math.sin(t * 3 + entry.phase) + disperse * .27;
    const y = Math.max(.035, entry.height + .12 * Math.sin(t * 4.5 + entry.phase) - disperse * .13);
    return {yaw, point: [origin[0] + Math.cos(yaw) * r, y, origin[2] + Math.sin(yaw) * r]};
  }

  function wildlife(ctx, project, depth, point, yaw, mesh, variant, opacity, size, center) {
    const cos = Math.cos(yaw), sin = Math.sin(yaw);
    const posed = mesh.points.map(([x, y, z]) =>
      [point[0] + size * (x * cos - z * sin), point[1] + size * (y - center), point[2] + size * (x * sin + z * cos)]);
    const depths = posed.map(depth);
    const colors = mesh.colors[variant] || mesh.colors[0];
    const visible = mesh.faces.map((indices, i) => ({indices, i, depth: indices.reduce((d, j) => d + depths[j], 0)}))
      .sort((a, b) => a.depth - b.depth);
    const projected = posed.map(project);
    for (const {indices: [a, b, c], i} of visible) {
      ctx.beginPath();
      ctx.moveTo(...projected[a]);
      ctx.lineTo(...projected[b]);
      ctx.lineTo(...projected[c]);
      ctx.closePath();
      ctx.fillStyle = rgba(colors?.[i]?.join(',') || '132,104,62', opacity);
      ctx.fill();
    }
  }

  function leaf(ctx, project, scale, point, entry, t, alpha, images) {
    const [x, y] = project(point);
    const image = images[entry.grass ? 0 : 1];
    const size = entry.size * scale;
    const roll = Math.cos(t * 8.7 + entry.phase);
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(entry.phase + t * (entry.grass ? 4.4 : -3.5));
    ctx.scale(.24 + .76 * Math.abs(roll), 1);
    ctx.globalAlpha = alpha;
    if (image?.naturalWidth) {
      if (!entry.grass) ctx.rotate(Math.PI / 2);
      const width = entry.grass ? size * .52 : size * 1.4;
      const height = entry.grass ? size * 1.5 : size * .76;
      ctx.drawImage(image, -width / 2, -height / 2, width, height);
    } else {
      ctx.fillStyle = entry.grass ? '#a8cf60' : '#6b9f60';
      ctx.beginPath();
      ctx.ellipse(0, 0, size * .26, size * .61, 0, 0, tau);
      ctx.fill();
    }
    ctx.restore();
  }

  function render(ctx, project, depth, scale, origin, seconds, timing, images, rear) {
    const t = seconds - timing.start;
    const release = timing.release - timing.start;
    const end = timing.end - timing.start;
    const disperse = smooth((t - release) / .74);
    const out = 1 - smooth((t - release) / Math.max(.10, end - release));
    const windEnd = timing.wind_end - timing.start;
    const wind = smooth(t / .29) * (1 - smooth((t - (windEnd - .9)) / .9));
    const half = point => (depth(point) < 0) === rear;
    if (rear) {
      const outer = Array.from({length: 65}, (_, i) => {
        const k = i * tau / 64, r = 1.28 + .029 * Math.cos(k * 7) + .045 * Math.sin(k * 4);
        return [origin[0] + Math.cos(k) * r, 0, origin[2] + Math.sin(k) * r];
      });
      fill(ctx, project, outer, '44,59,35', .65);
      for (const blade of ground) {
        const {yaw, radius, height, drift, color} = blade;
        const x = origin[0] + radius * Math.cos(yaw), z = origin[2] + radius * Math.sin(yaw);
        const gust = wind * (.62 + .38 * Math.cos(t * 9.5 - radius * 5.6 + yaw * 2)) * height;
        const dx = -Math.sin(yaw) * gust + .014 * Math.cos(drift), dz = Math.cos(yaw) * gust + .014 * Math.sin(drift);
        const w = .008 + color * .009;
        fill(ctx, project, [[x - w, 0, z], [x + w, 0, z],
          [x + dx * .55, height * .66, z + dz * .45], [x + dx, height * (1 - .25 * wind), z + dz]],
        color > .58 ? '132,155,73' : color < .28 ? '62,100,60' : '97,125,59', .43 + color * .4);
      }
      for (let i = 0; i < 7; i += 1) {
        const a = i * tau / 7 + 1.5 * t, radius = .71 + (i % 4) * .14;
        ctx.beginPath();
        for (let j = 0; j <= 12; j += 1) {
          const angle = a - j * .039;
          const point = project([origin[0] + radius * Math.cos(angle), .033, origin[2] + radius * Math.sin(angle)]);
          j === 0 ? ctx.moveTo(...point) : ctx.lineTo(...point);
        }
        ctx.lineWidth = Math.max(.65, .007 * scale);
        ctx.strokeStyle = rgba('180,219,149', wind * .36);
        ctx.stroke();
      }
    }
    if (t <= 0 || t >= end || out <= .001) return;
    for (const entry of debris) {
      const f = flight(origin, entry, t, disperse);
      const lift = smooth((t - entry.delay) / .48);
      f.point[1] *= lift;
      if (half(f.point)) leaf(ctx, project, scale, f.point, entry, t, lift * out * .91, images.leaves);
    }
    for (const entry of birds) {
      const {point, yaw} = flight(origin, entry, t, disperse);
      const opacity = out * smooth((t - entry.delay) / .4);
      if (opacity > .01 && half(point) && timing.bird.length) {
        const flap = Math.floor(t * 26 + entry.phase * 2) % timing.bird.length;
        wildlife(ctx, project, depth, point, yaw, timing.bird[flap], 0, opacity, .48, .06);
      }
    }
    for (const entry of butterflies) {
      const {point, yaw} = flight(origin, entry, t, disperse);
      const opacity = out * smooth((t - entry.delay) / .4);
      if (opacity <= .01 || !half(point) || !timing.butterfly.length) continue;
      const flap = Math.floor(t * 34 + entry.phase * 2) % timing.butterfly.length;
      wildlife(ctx, project, depth, point, yaw, timing.butterfly[flap], entry.variant, opacity, 1, .045);
    }
    ctx.save();
    ctx.globalCompositeOperation = 'lighter';
    for (const entry of glitter) {
      const palette = ['231,255,215', '255,198,123', '232,181,255', '133,241,220'];
      for (let i = 1; i <= 24; i += 1) {
        const at = t - .029 * i;
        if (at < entry.delay) continue;
        const point = flight(origin, entry, at, disperse).point;
        const seed = at * 91 + entry.phase;
        point[0] += .032 * Math.sin(seed * 2.3);
        point[1] += .035 * Math.cos(seed * 1.3) - i * .003;
        point[2] += .032 * Math.sin(seed);
        if (!half(point)) continue;
        const [x, y] = project(point);
        const alpha = out * (1 - smooth(i / 24)) * (.6 + .34 * Math.sin(t * 51 + seed));
        const color = palette[(i + Math.floor(entry.phase)) % palette.length];
        const r = Math.max(.7, scale * (.0045 + .003 * Math.abs(Math.sin(seed))));
        ctx.fillStyle = rgba(color, alpha * .18);
        ctx.beginPath();
        ctx.arc(x, y, r * 2.1, 0, tau);
        ctx.fill();
        ctx.fillStyle = rgba(color, alpha);
        ctx.beginPath();
        ctx.arc(x, y, r, 0, tau);
        ctx.fill();
      }
    }
    ctx.restore();
  }
  return {render};
})();
