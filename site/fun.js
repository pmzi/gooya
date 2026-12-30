/* Gooya's face: the logo's two quote marks with eyes and a mouth. It types the demo, and stars in the recap.
   The recap follows Sources/Gooya/RecapScene.swift, so keep the two alike. */
const calm = matchMedia('(prefers-reduced-motion: reduce)');
const red = '#ff4757';
const mark = new Path2D('M0 6.6C0 3.6 1.4 1.2 4 0L4.7 1.5C3.5 2.1 2.7 3 2.4 4.1 3.8 4 5 5.2 5 6.7 5 8.2 3.9 9.4 2.500 9.400 1 9.400 0 8.200 0 6.600Z');
const smile = new Path2D('M3.6 10.9H7.6C7.6 14.2 3.6 14.2 3.6 10.9Z');
const crown = new Path2D('M2.6-.4 2.1-4 4.1-2.4 5.6-4.8 7.1-2.4 9.1-4 8.6-.4Z');

/** Draws the face standing on (x, y). `mouth` goes from 0 to 1; without it, the face smiles. */
function drawFace(c, x, y, unit, {mouth, angle = 0, look = [0, 0], blink, asleep, king, cursor, red: color = red} = {}) {
  const dot = (cx, cy, r, fill) => { c.fillStyle = fill; c.beginPath(); c.arc(cx, cy, r, 0, 7); c.fill(); };
  c.save();
  c.translate(x, y); c.rotate(angle); c.scale(unit, unit); c.translate(-7.1, -13.8);
  for (const left of [0, 6.2]) {
    c.save(); c.translate(left, 0);
    c.fillStyle = color; c.fill(mark);
    if (asleep || blink) {
      c.strokeStyle = '#fff'; c.lineWidth = .45; c.lineCap = 'round';
      c.beginPath(); c.moveTo(1.2, 6.6); c.quadraticCurveTo(2.5, 7.9, 3.8, 6.6); c.stroke();
    } else {
      const ex = 2.5 + look[0] * .7, ey = 6.75 + look[1] * .7;
      dot(2.5, 6.75, 1.65, '#fff'); dot(ex, ey, .85, '#000'); dot(ex + .3, ey - .35, .25, '#fff');
    }
    c.restore();
  }
  c.fillStyle = color;
  if (mouth !== undefined) {
    const h = .5 + 2.8 * mouth, w = 3.6 - mouth;
    c.save(); c.beginPath(); c.ellipse(5.6, 11.9, w / 2, h / 2, 0, 0, 7); c.fill(); c.clip();
    dot(5.6, 12.3 + h / 2, 1.3, '#ffa8ad'); c.restore();
  } else if (asleep) dot(5.6, 11.6, .55, color);
  else c.fill(smile);
  if (cursor) { c.fillStyle = cursor; c.beginPath(); c.roundRect(12.9, .4, 1.3, 9.2, .65); c.fill(); }
  if (king) { c.fillStyle = '#ffc74d'; c.fill(crown); }
  c.restore();
}

/** Fits a canvas to its box on sharp screens, and clears it. Drawing uses `width` units across. */
function prepare(canvas, width) {
  const box = canvas.clientWidth, scale = Math.min(devicePixelRatio || 1, 3);
  const w = Math.round(box * scale), h = Math.round(canvas.clientHeight * scale);
  if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
  const c = canvas.getContext('2d');
  c.setTransform(1, 0, 0, 1, 0, 0); c.clearRect(0, 0, w, h);
  c.scale(w / width, w / width);
  return c;
}

/** Calls `frame` only while `element` is on screen. With reduced motion it runs once per `redraw`. */
function animate(element, frame) {
  let visible = false, request = 0;
  const tick = now => { request = 0; frame(now); if (visible && !calm.matches) request = requestAnimationFrame(tick); };
  const wake = () => { if (!request) request = requestAnimationFrame(tick); };
  new IntersectionObserver(([entry]) => { visible = entry.isIntersecting; if (visible) wake(); }).observe(element);
  calm.addEventListener('change', wake);
  addEventListener('resize', wake);
  return wake;
}

/* The face on the typing demo. It looks at the pointer and spits out every word. */
{
  const canvas = document.querySelector('.perch');
  let talking = false, pointer, blinkAt = 2000, hop = -1e4;
  animate(canvas, now => {
    const c = prepare(canvas, 96);
    if (now > blinkAt + 130) blinkAt = now + 1800 + Math.random() * 3200;
    let look = [0, .5];
    if (pointer && !talking) {
      const box = canvas.getBoundingClientRect();
      const dx = pointer[0] - box.left - box.width / 2, dy = pointer[1] - box.top - box.height / 2;
      const far = Math.max(Math.hypot(dx, dy), 60);
      look = [dx / far, dy / far];
    }
    const h = (now - hop) / 420, up = h < 1 ? 14 * 4 * h * (1 - h) : 0;
    drawFace(c, 52, 84 - up - (talking ? 2.5 * Math.abs(Math.sin(now / 110)) : 0), 4.4, {
      look, blink: now > blinkAt, red: '#ed4237', cursor: '#22211f',
      mouth: talking ? Math.abs(Math.sin(now / 75)) * .9 : undefined,
      angle: talking ? .07 * Math.sin(now / 140) : 0,
    });
  });
  addEventListener('pointermove', e => { pointer = [e.clientX, e.clientY]; }, {passive: true});
  document.addEventListener('gooya:stop', () => { talking = false; });
  document.addEventListener('gooya:word', ({detail: text}) => {
    talking = true;
    const range = document.createRange();
    range.selectNodeContents(text); range.collapse(false);
    const paper = canvas.parentElement, from = canvas.getBoundingClientRect(), base = paper.getBoundingClientRect();
    const end = range.getClientRects()[0] || text.getBoundingClientRect();
    const start = [from.left + from.width * .45 - base.left, from.top + from.height * .8 - base.top];
    const stop = [end.left - base.left, end.top + end.height / 2 - base.top];
    const word = document.createElement('i');
    word.className = 'spit';
    word.style.width = 14 + Math.random() * 18 + 'px';
    paper.append(word);
    const at = (p, lift) => `translate(${start[0] + (stop[0] - start[0]) * p}px,${start[1] + (stop[1] - start[1]) * p - lift}px)`;
    word.animate([
      {transform: at(0, 0) + ' scale(.3) rotate(0)', opacity: 1},
      {transform: at(.5, 34) + ' scale(1) rotate(-160deg)', opacity: 1, offset: .5},
      {transform: at(1, 0) + ' scale(.7) rotate(-360deg)', opacity: 0},
    ], {duration: 380, easing: 'linear'}).onfinish = () => word.remove();
  });
  canvas.onclick = () => { hop = performance.now(); document.querySelector('.replay').click(); };
}

/* The daily recap, with a slider for the words. */
{
  const card = document.querySelector('.recap-card'), canvas = card.querySelector('canvas');
  const slider = document.querySelector('#words'), output = document.querySelector('.amount');
  const part = name => card.querySelector('.' + name);
  const locale = document.documentElement.lang === 'fa' ? 'fa' : 'en';
  const DURATION = 10, GROUND = 398, ROW = 14, FLIGHT = .75, FROM = .7, TO = 4.2;
  const number = n => n.toLocaleString('en-US');
  const clamp = x => Math.min(Math.max(x, 0), 1);
  const noise = (i, salt) => { const x = Math.sin(i * 12.9898 + salt * 78.233) * 43758.5453; return x - Math.floor(x); };
  let words = 0, pile = [], started, frozen = 0;

  part('date').textContent = new Date().toLocaleDateString('en-US', {weekday: 'long', month: 'long', day: 'numeric'});

  function buildPile() {
    const count = words <= 12 ? words : Math.min(Math.floor(12 + 16 * Math.log10(words / 12)), 52);
    const rows = [[]];
    for (let i = 0; i < count; i++) {
      const width = 16 + 30 * noise(i, 1), row = rows.at(-1);
      if (row.length && row.reduce((a, b) => a + b + 5, width) > 440 - 40 * (rows.length - 1)) rows.push([width]);
      else row.push(width);
    }
    pile = rows.flatMap((row, level) => {
      let x = 270 - (row.reduce((a, b) => a + b, 0) + 5 * (row.length - 1)) / 2;
      return row.map((width, i) => {
        const block = {x: x + width / 2, y: GROUND - ROW * (level + .5), width, first: i === 0};
        x += width + 5;
        return block;
      });
    });
  }

  function time(seconds) {
    const total = Math.round(seconds);
    if (total < 60) return total + ' s';
    if (total < 3600) return Math.floor(total / 60) + ' min';
    const min = Math.floor(total % 3600 / 60);
    return Math.floor(total / 3600) + ' h' + (min && total < 36000 ? ` ${min} min` : '');
  }

  function joke() {
    if (words === 0) return 'Not a word. The cursor blinked alone.';
    if (words === 1) return 'One word. It had better be a good one.';
    if (words < 50) return 'Your keyboard didn’t even notice.';
    if (words < 272) return 'Enough for one very passive-aggressive email.';
    if (words < 1000) return 'Your keyboard has filed a missing person report.';
    if (words < 5000) return `That’s ${(words / 272).toFixed(1).replace('.0', '')} Gettysburg Addresses.\nLincoln stopped at one.`;
    return words < 12000 ? 'Your jaw is asking about overtime pay.' : 'Your keyboard has moved out. It took the mouse.';
  }

  function setWords() {
    const v = +slider.value;
    words = v === 0 ? 0 : Math.round(20000 ** (v / 100));
    if (words > 1000) words = Math.round(words / 50) * 50;
    buildPile();
    const shown = words.toLocaleString(locale);
    output.textContent = shown;
    slider.setAttribute('aria-valuetext', shown);
    slider.style.setProperty('--at', v + '%');
    part('unit').textContent = words === 1 ? 'word' : 'words';
    part('joke').textContent = joke();
    const talk = words / 2.4, saved = words * 1.5 - talk, takes = Math.max(1, Math.round(words / 38));
    const facts = words ? [[number(takes), takes === 1 ? 'dictation' : 'dictations'], [time(talk), 'talking']] : [];
    if (saved >= 60) facts.push(['~' + time(saved), 'typing skipped']);
    part('facts-row').replaceChildren(...facts.map(([value, label]) => {
      const fact = document.createElement('span'), bold = document.createElement('b');
      bold.textContent = value; fact.append(bold, ' ' + label);
      return fact;
    }));
  }

  function draw(t) {
    const ramp = (a, b) => { const x = clamp((t - a) / (b - a)); return x * x * (3 - 2 * x); };
    const pop = (a, b) => { const x = clamp((t - a) / (b - a)) - 1; return Math.max(.001, 1 + 2.7 * x ** 3 + 1.7 * x ** 2); };
    part('count').textContent = number(Math.round(words * ramp(FROM, TO)));
    part('joke').style.transform = `scale(${pop(4.4, 4.9)})`;
    [...part('facts-row').children].forEach((el, i) => {
      const shown = ramp(4.9 + i * .2, 5.3 + i * .2);
      el.style.opacity = shown; el.style.transform = `translateY(${12 * (1 - shown)}px)`;
    });

    const c = prepare(canvas, 540);
    const talking = words > 0 && t >= FROM && t <= TO;
    const step = pile.length ? (TO - FROM - FLIGHT) / pile.length : 0, landing = i => FROM + step * i + FLIGHT;
    let height = 0;
    pile.forEach((b, i) => { if (b.first) height += ROW * ramp(landing(i) - .15, landing(i) + .1); });
    const grown = Math.min(Math.log10(words + 1) / 4, 1), king = words >= 5000;
    const unit = (6 + (king ? 1 : 3) * grown * ramp(.7, 4.2)) * pop(0, .6) * (1 + .12 * Math.sin(ramp(4.1, 4.7) * Math.PI));
    const idle = words ? ramp(4.7, 5.3) * (1 - ramp(9.3, 9.9)) : 0;
    const bounce = talking ? 5 * Math.abs(Math.sin(t * 9)) : 5 * idle * Math.abs(Math.sin(t * 3));
    const x = 270, y = GROUND - height - 4 - bounce;
    drawFace(c, x, y, unit, {
      asleep: words === 0, king,
      mouth: talking ? Math.abs(Math.sin(t * 13)) * (.6 + .4 * Math.sin(t * 5)) : undefined,
      blink: [.45, 5.3, 7.4, 7.7].some(at => t >= at && t <= at + .12),
      look: talking ? [Math.sin(t * 3), .4 * Math.cos(t * 4)] : [idle * Math.sin(t * 1.7), .3 * idle * Math.cos(t * 2.3)],
      angle: (talking ? 5 * Math.sin(t * 7) : 5 * idle * Math.sin(t * 3)) * Math.PI / 180,
      cursor: (talking || Math.floor((DURATION - t) * 2) % 2 === 0) && '#fff',
    });
    if (words === 0) for (let i = 0; i < 3; i++) {
      const rise = (t * .3 + i / 3) % 1;
      c.globalAlpha = Math.sin(rise * Math.PI); c.fillStyle = '#8e8e93';
      c.font = `800 ${18 + 22 * rise}px ui-rounded, system-ui, sans-serif`;
      c.fillText('z', x + 55 + 45 * rise + 6 * Math.sin(rise * 9), y - 72 - 70 * rise);
      c.globalAlpha = 1;
    }
    pile.forEach((b, i) => {
      const p = Math.min((t - landing(i) + FLIGHT) / FLIGHT, 1);
      if (p <= 0) return;
      const side = b.x < 270 ? -1 : 1, arc = 4 * p * (1 - p), mx = x - 1.5 * unit, my = y - 2 * unit;
      c.save();
      c.translate(mx + (b.x - mx) * p + side * 70 * arc, my + (b.y - my) * p - (60 + 50 * noise(i, 2)) * arc);
      c.rotate(2 * Math.PI * side * (1 - p)); c.scale(.3 + .7 * p, .3 + .7 * p);
      c.fillStyle = noise(i, 3) < .3 ? red : `rgba(255,255,255,${.35 + .6 * noise(i, 4)})`;
      c.beginPath(); c.roundRect(-b.width / 2, -4.5, b.width, 9, 4.5); c.fill();
      c.restore();
    });
  }

  setWords();
  // Starts from the beginning the first time it is seen.
  const wake = animate(card, now => {
    started ??= now;
    if (frozen) { started = now - frozen * 1000; frozen = 0; }
    draw(calm.matches ? DURATION : (now - started) / 1000 % DURATION);
  });
  // While dragging, show the finished pile at once.
  slider.oninput = () => { setWords(); frozen = 5.4; wake(); };
}
