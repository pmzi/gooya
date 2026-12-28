const RATE = 16000;
// The whole file is read into memory to decode its audio, so very large files cannot work.
const MAX_BYTES = 2e9;
const RTL = ['fa', 'ar', 'he', 'ur', 'ku-Sorani'];
const $ = id => document.getElementById(id);
const drop = $('drop'), input = $('file'), picker = $('language'), player = $('player');
const transcript = $('transcript'), timeline = $('timeline'), progress = $('progress');
const names = {};

// job changes whenever a new run starts or one is cancelled, so late results of an older one are dropped.
let job = 0, worker = null, running = false;
let file = null, peaks = [], duration = 0, done = 0, words = [], current = -1, detected = '', unsure = false;

fetch('catalog.json').then(r => r.json()).then(catalog => {
  const languages = catalog.packs.flatMap(p => p.languages).sort((a, b) => a.name.localeCompare(b.name));
  for (const {id, name} of languages) {
    names[id] = name;
    picker.add(new Option(name, id));
  }
}).catch(() => fail('Could not load the language list. Reload the page.'));

function fail(message) {
  $('error').textContent = message;
  $('error').hidden = false;
}

function stop() {
  job++;
  if (running) {
    worker.terminate();
    worker = null;
  }
  running = false;
  progress.hidden = $('cancel').hidden = true;
}

function reset() {
  stop();
  player.pause();
  if (player.src) URL.revokeObjectURL(player.src);
  player.removeAttribute('src');
  file = null;
  input.value = '';
  $('result').hidden = $('error').hidden = true;
  drop.hidden = false;
}

function clearTranscript() {
  words = [];
  current = -1;
  done = 0;
  transcript.replaceChildren();
  for (const id of ['copy', 'txt', 'srt']) $(id).disabled = true;
}

// Whether the browser can play the file as a video, to tell a silent video apart from a file it cannot read.
function hasPicture(url) {
  return new Promise(resolve => {
    const probe = document.createElement('video');
    probe.preload = 'metadata';
    probe.onloadedmetadata = () => resolve(probe.videoWidth > 0);
    probe.onerror = () => resolve(false);
    probe.src = url;
  });
}

// The file's sound as 16 kHz mono.
async function decode(source) {
  const data = await source.arrayBuffer();
  const audio = await new OfflineAudioContext(1, 1, RATE).decodeAudioData(data);
  const mono = new Float32Array(audio.length);
  for (let c = 0; c < audio.numberOfChannels; c++) {
    const channel = audio.getChannelData(c);
    for (let i = 0; i < mono.length; i++) mono[i] += channel[i] / audio.numberOfChannels;
  }
  return mono;
}

async function open(picked) {
  if (!picked) return;
  reset();
  if (picked.size > MAX_BYTES) return fail('This file is over 2 GB, too large to open in a browser. Export just its audio and try that.');
  file = picked;
  clearTranscript();
  peaks = [];
  drop.hidden = true;
  $('result').hidden = false;
  $('name').textContent = file.name;
  player.src = URL.createObjectURL(file);
  player.classList.toggle('audio', !file.type.startsWith('video'));
  timeline.hidden = true;
  run();
}

let samples = null;
async function run() {
  stop();
  const mine = job;
  clearTranscript();
  $('error').hidden = true;
  $('cancel').hidden = progress.hidden = false;
  progress.removeAttribute('value');
  status('Reading the audio');
  try {
    // Kept between runs of one file, so changing the language does not decode it again.
    if (samples?.file !== file) samples = {file, data: await decode(file)};
  } catch (error) {
    if (mine !== job) return;
    const picked = file.size;
    const video = await hasPicture(player.src);
    if (mine !== job) return;
    reset();
    // A decoder that runs out of memory fails the same way as a missing track.
    return fail(video
      ? picked > 5e8 ? 'Could not read the audio: it may be too large for this browser. Export just the audio and try that.'
        : 'This video has no audio track that the browser can read.'
      : error.name === 'RangeError' || error.name === 'NotReadableError'
        ? 'Could not read this file into memory. Try a smaller one.'
        : 'Unsupported file. Choose a video or audio file such as MP4, MOV, WebM, MP3, M4A, WAV or OGG.');
  }
  if (mine !== job) return;
  duration = samples.data.length / RATE;
  draw();
  if (!samples.data.some(v => Math.abs(v) > 0.001)) return finish('No speech found: the audio is silent.');
  if (!worker) worker = new Worker('worker.js');
  worker.onmessage = ({data}) => mine === job && receive(data);
  worker.onerror = () => {
    if (mine !== job) return;
    stop();
    fail('The speech engine could not start. Reload the page and try again.');
    status('');
  };
  running = true;
  const copy = samples.data.slice();
  worker.postMessage({samples: copy, language: picker.value}, [copy.buffer]);
}

function status(message) {
  $('status').textContent = message;
}

function finish(message) {
  running = false;
  progress.hidden = $('cancel').hidden = true;
  status(message);
  done = duration;
  draw();
}

function receive(message) {
  const {type} = message;
  if (type === 'status') {
    status(message.text + '…');
    progress.removeAttribute('value');
  } else if (type === 'download') {
    const mb = n => (n / 1e6).toFixed(1);
    status(`Downloading the ${message.label}: ${mb(message.done)} of ${mb(message.total)} MB`);
    progress.value = message.done / message.total;
  } else if (type === 'language') {
    const code = message.language;
    detected = names[code] || code;
    unsure = message.p !== null && message.p < 0.5;
    if (message.p !== null) detected += ` (detected, ${Math.round(100 * message.p)}% sure)`;
    transcript.lang = code.split(/[-_]/)[0];
    transcript.dir = RTL.includes(code) || RTL.includes(code.split('-')[0]) ? 'rtl' : 'ltr';
  } else if (type === 'words') {
    add(message.words);
  } else if (type === 'progress') {
    done = message.seconds;
    progress.value = duration ? Math.min(1, done / duration) : 0;
    status(`Transcribing ${detected}: ${Math.floor(100 * progress.value)}%`);
    draw();
  } else if (type === 'done') {
    if (!message.words) return finish(picker.value === 'auto' ? 'No speech found in this file.'
      : `No words recognized in ${detected}. Check the language, or use Auto-detect.`);
    const speed = duration / message.seconds;
    finish(`${detected}. ${clock(duration)} of audio in ${message.seconds.toFixed(1)} s (${speed.toFixed(0)}× real time). ${unsure ? 'Wrong language? Choose it above.' : 'Click a word to play from it.'}`);
  } else if (type === 'error') {
    stop();
    status('');
    fail(message.text);
  }
}

const clock = seconds => {
  const s = Math.floor(seconds), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60;
  return (h ? `${h}:${String(m).padStart(2, '0')}` : m) + ':' + String(s % 60).padStart(2, '0');
};
const ENDS = /[.!?…؟۔。？！።။।]["'”»)]*$/;

// A paragraph breaks at a long pause, or at a sentence end once it is long enough.
function add(batch) {
  const following = transcript.scrollTop + transcript.clientHeight >= transcript.scrollHeight - 40;
  for (const word of batch) {
    if (!word.text.trim()) continue;
    const last = words.at(-1);
    let line = transcript.lastElementChild?.lastElementChild;
    const size = line?.childElementCount;
    const paragraph = !last || word.start - last.end > 1.5 || size > 45 && ENDS.test(last.text) || size > 90;
    if (paragraph) {
      const p = document.createElement('p'), time = document.createElement('time');
      line = document.createElement('div');
      time.textContent = clock(word.start);
      p.append(time, line);
      transcript.append(p);
    }
    const span = document.createElement('span');
    span.className = 'word';
    span.textContent = word.text;
    span.dataset.i = words.length;
    if (!paragraph && !word.join) line.append(' ');
    line.append(span);
    words.push({...word, span, paragraph});
  }
  for (const id of ['copy', 'txt', 'srt']) $(id).disabled = !words.length;
  if (following) transcript.scrollTop = transcript.scrollHeight;
}

const joined = list => list.reduce((s, w, i) => s + (i && !w.join ? ' ' : '') + w.text, '');

function plainText() {
  const paragraphs = [];
  for (const word of words) {
    if (word.paragraph) paragraphs.push([]);
    paragraphs.at(-1).push(word);
  }
  return paragraphs.map(joined).join('\n\n') + '\n';
}

// Cues end at a sentence or a pause, and stay short enough to read.
function subtitles() {
  const cues = [];
  let cue = [];
  words.forEach((word, i) => {
    cue.push(word);
    const next = words[i + 1];
    if (!next || ENDS.test(word.text) || next.start - word.end > 0.7 || next.end - cue[0].start > 6 || joined(cue).length + next.text.length > 80) {
      cues.push(cue);
      cue = [];
    }
  });
  const stamp = t => new Date(Math.round(t * 1000)).toISOString().slice(11, 23).replace('.', ',');
  return cues.map((c, i) => `${i + 1}\n${stamp(c[0].start)} --> ${stamp(c.at(-1).end)}\n${joined(c)}\n`).join('\n');
}

function save(extension, content) {
  const link = document.createElement('a');
  link.href = URL.createObjectURL(new Blob([content], {type: 'text/plain;charset=utf-8'}));
  link.download = file.name.replace(/\.[^.]+$/, '') + '.' + extension;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 1000);
}

// The sound's shape: red up to where it has been transcribed.
function draw() {
  if (!samples || samples.file !== file) return;
  timeline.hidden = false;
  const scale = devicePixelRatio, width = timeline.width = timeline.clientWidth * scale, height = timeline.height = timeline.clientHeight * scale;
  const count = Math.floor(width / (4 * scale));
  if (peaks.length !== count) {
    const data = samples.data, step = data.length / count;
    peaks = Array.from({length: count}, (_, i) => {
      let peak = 0;
      for (let j = Math.floor(i * step); j < (i + 1) * step; j += 4) peak = Math.max(peak, Math.abs(data[j] || 0));
      return peak;
    });
    const top = Math.max(...peaks) || 1;
    peaks = peaks.map(p => p / top);
  }
  const context = timeline.getContext('2d');
  peaks.forEach((peak, i) => {
    const at = i / count * duration, bar = Math.max(2 * scale, peak * height);
    context.fillStyle = at < player.currentTime ? '#201f1d' : at < done ? '#d93427' : '#d8d6d0';
    context.fillRect(i * 4 * scale, (height - bar) / 2, 2 * scale, bar);
  });
}

function play(time) {
  player.currentTime = time;
  player.play().catch(() => {});
}

player.addEventListener('timeupdate', () => {
  const t = player.currentTime;
  let low = 0, high = words.length;
  while (low < high) {
    const middle = (low + high) >> 1;
    if (words[middle].start <= t + 0.05) low = middle + 1;
    else high = middle;
  }
  if (low - 1 !== current) {
    words[current]?.span.classList.remove('now');
    current = low - 1;
    const span = words[current]?.span;
    span?.classList.add('now');
    // Scroll the transcript only, never the page.
    if (span && !player.paused) {
      const box = transcript.getBoundingClientRect(), at = span.getBoundingClientRect();
      if (at.top < box.top || at.bottom > box.bottom) transcript.scrollTop += at.top - box.top - box.height / 3;
    }
  }
  draw();
});

input.onchange = () => open(input.files[0]);
for (const type of ['dragenter', 'dragover']) {
  addEventListener(type, event => {
    event.preventDefault();
    drop.classList.add('over');
  });
}
addEventListener('dragleave', event => event.relatedTarget || drop.classList.remove('over'));
addEventListener('drop', event => {
  event.preventDefault();
  drop.classList.remove('over');
  open(event.dataTransfer.files[0]);
});
addEventListener('resize', draw);
$('another').onclick = () => {
  reset();
  samples = null;
  input.click();
};
$('cancel').onclick = () => {
  stop();
  status('Cancelled.');
};
picker.onchange = () => file && run();
transcript.onclick = event => {
  const word = words[event.target.closest('.word')?.dataset.i];
  if (word) play(word.start);
};
timeline.onclick = event => play(event.offsetX / timeline.clientWidth * duration);
$('copy').onclick = async () => {
  const button = $('copy');
  button.textContent = await navigator.clipboard.writeText(plainText()).then(() => 'Copied', () => 'Copy failed');
  setTimeout(() => button.textContent = 'Copy text', 1500);
};
$('txt').onclick = () => save('txt', plainText());
$('srt').onclick = () => save('srt', subtitles());
