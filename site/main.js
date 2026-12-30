const $ = selector => document.querySelector(selector);
const fa = document.documentElement.lang === 'fa';
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const field = $('.field'), replay = $('.replay');
const apps = [...document.querySelectorAll('[data-app]')];
const languages = [...document.querySelectorAll('[data-language]')];
const examples = {
  en: ['Meet me at the café at ten?', 'Pick up coffee on the way home.', 'quiet cafés near me'],
  fa: ['ساعت ده توی کافه می‌بینمت؟', 'سر راه برگشت قهوه بخرم.', 'کافه‌های دنج نزدیک من'],
  es: ['¿Nos vemos a las diez en el café?', 'Comprar café de camino a casa.', 'cafés tranquilos cerca']
};
let app = 0, language = fa ? 'fa' : 'en', preview, timer;
function stop() {
  clearTimeout(timer);
  document.dispatchEvent(new Event('gooya:stop'));
  replay.classList.remove('playing');
  replay.lastChild.textContent = fa ? 'پخش دوباره' : 'Replay';
}

function play() {
  stop();
  const text = examples[language][app];
  if (reduced.matches) {
    preview.textContent = text;
    return;
  }
  const words = text.split(' ');
  let index = 0;
  function next() {
    preview.textContent = words.slice(0, ++index).join(' ');
    // fun.js lets the face spit the word out.
    document.dispatchEvent(new CustomEvent('gooya:word', {detail: preview}));
    if (index === words.length) return stop();
    timer = setTimeout(next, 175);
  }
  replay.classList.add('playing');
  replay.lastChild.textContent = fa ? 'نمونه' : 'Demo';
  next();
}
function show() {
  stop();
  apps.forEach((el,i) => el.setAttribute('aria-pressed', String(i===app)));
  languages.forEach(el => el.setAttribute('aria-pressed', String(el.lang===language)));
  field.replaceChildren();
  field.dataset.app = app;
  if (app === 1) {
    const heading = document.createElement('small');
    heading.textContent = fa ? 'یادداشت امروز' : 'Today’s note';
    field.append(heading);
  }
  field.dir = language === 'fa' ? 'rtl' : 'ltr';
  if (app === 2) field.append(apps[2].querySelector('svg').cloneNode(true));
  preview = document.createElement('p');
  preview.lang = language;
  field.append(preview);
  play();
}
apps.forEach((button,i) => button.onclick = () => {app=i; show();});
languages.forEach(button => button.onclick = () => {language=button.lang;show();});
replay.onclick = play;

// Stop the automatic tour when the visitor interacts.
const tour = [];
function cancelTour() { tour.forEach(clearTimeout); }
for (const event of ['pointerdown','keydown','visibilitychange']) {
  document.addEventListener(event,cancelTour,{once:true});
}
reduced.addEventListener('change',cancelTour);
show();
if (!reduced.matches) {
  const original = language;
  const scenes = [[1,fa?'en':'fa'], [2,'es'], [0,original]];
  scenes.forEach(([mode,locale],i) => tour.push(setTimeout(() => {
    app = mode;
    language = locale;
    show();
  }, 3000*(i+1))));
}

const info = $('.info');
function openInfo(index) {
  info.querySelectorAll('details').forEach((detail,i) => detail.open = i===index);
  info.showModal();
  info.scrollTop = 0;
}
$('.guide').onclick = () => openInfo(0);
$('.more').onclick = () => openInfo(1);
if(location.hash==='#install') openInfo(0);
for (const panel of document.querySelectorAll('dialog')) {
  panel.querySelector('.close').onclick = () => panel.close();
  panel.onclick = event => {if(event.target === panel) panel.close();};
}
const dialog = $('.movie'), video = $('video');
$('.watch').addEventListener('click', event => {
  if (!dialog.showModal) return;
  event.preventDefault();
  dialog.showModal();
  video.play().catch(() => {});
});
dialog.onclose = () => video.pause();
$('.toggle').onclick = event => {
  const button = event.target.closest('button');
  if (!button || button.getAttribute('aria-pressed') === 'true') return;
  for (const b of button.parentElement.children) b.setAttribute('aria-pressed', String(b === button));
  const playing = !video.paused;
  video.src = button.dataset.src;
  if (playing) video.play().catch(() => {});
};
