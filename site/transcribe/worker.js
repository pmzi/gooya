// Speech recognition off the main thread: TinyASR (GPL-3.0-or-later) compiled to WebAssembly, one thread.
// In: {samples: 16 kHz mono Float32Array, language: code or 'auto'}. Out: status, download, language, words, done, error.
const RATE = 16000;
const CACHE = 'gooya-models-v1';
// Pinned next to Resources/catalog.json's packs, which only lists the recognition models.
const SHARED = {
  lid: {file: 'tinylid.bin.gz', bytes: 3878012, sha256: '3c5a84e8ef21c8245f07a9fe1f3ea2c0bf1366b2a2db7ecc26668d491ecf8e79'},
  vad: {file: 'silero_vad.onnx.gz', bytes: 1936861, sha256: '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13'}
};
let x, catalog, vad, lid, loaded = {id: null, model: 0};

const post = (type, data) => postMessage({type, ...data});
const bytes = () => new Uint8Array(x.memory.buffer);
function string(p) {
  const memory = bytes();
  let end = p;
  while (memory[end]) end++;
  return new TextDecoder().decode(memory.slice(p, end));
}
// Runs fn with copies of the given arrays in WebAssembly memory, then frees them.
function withBuffers(arrays, fn) {
  const pointers = arrays.map(a => {
    const p = x.tinyasr_alloc(a.byteLength);
    bytes().set(new Uint8Array(a.buffer, a.byteOffset, a.byteLength), p);
    return p;
  });
  try {
    return fn(...pointers);
  } finally {
    pointers.forEach((p, i) => x.tinyasr_dealloc(p, arrays[i].byteLength));
  }
}
const text = s => new TextEncoder().encode(s + '\0');

async function engine() {
  if (x) return;
  const get = async name => {
    const response = await fetch(name);
    if (!response.ok) throw new Error(`Could not load the speech engine (${response.status}).`);
    return response.arrayBuffer();
  };
  // Relaxed SIMD gives the same results faster, where the browser has it.
  let wasm = await get('tinyasr-relaxed.wasm');
  if (!WebAssembly.validate(wasm)) wasm = await get('tinyasr.wasm');
  if (!WebAssembly.validate(wasm)) throw new Error('This browser is too old: it has no WebAssembly SIMD.');
  const {instance} = await WebAssembly.instantiate(wasm, {env: {now: () => performance.now() / 1000}});
  x = instance.exports;
}

async function sha256(buffer) {
  const digest = await crypto.subtle.digest('SHA-256', buffer);
  return [...new Uint8Array(digest)].map(b => b.toString(16).padStart(2, '0')).join('');
}

// A pinned model file: from the browser cache, else downloaded, checked against its hash and cached. Returns it unpacked.
async function model(entry, label) {
  const url = catalog.baseURL + entry.file;
  const cache = await caches.open(CACHE).catch(() => null);
  let data = await cache?.match(url).then(r => r?.arrayBuffer()).catch(() => null);
  if (data && await sha256(data) !== entry.sha256) data = null;
  if (!data) {
    const offline = `Could not download the ${label}. Check your connection and try again.`;
    post('download', {label, done: 0, total: entry.bytes});
    const parts = [];
    try {
      const response = await fetch(url);
      if (!response.ok) throw new Error(response.status);
      const reader = response.body.getReader();
      for (let got = 0;;) {
        const {done, value} = await reader.read();
        if (done) break;
        parts.push(value);
        got += value.length;
        post('download', {label, done: got, total: entry.bytes});
      }
    } catch {
      throw new Error(offline);
    }
    data = await new Blob(parts).arrayBuffer();
    if (await sha256(data) !== entry.sha256) throw new Error(`The downloaded ${label} failed its integrity check. Try again.`);
    // A full or blocked cache only means downloading again next time.
    await cache?.put(url, new Response(data)).catch(() => {});
  }
  const stream = new Blob([data]).stream().pipeThrough(new DecompressionStream('gzip'));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

// tinylid picks among the catalog's languages from the first minute that has speech. null: no speech anywhere.
async function detect(samples) {
  if (!lid) {
    const file = await model(SHARED.lid, 'language detector');
    lid = withBuffers([file], p => x.tinylid_load(p, file.length));
    if (!lid || withBuffers([vad], p => x.tinylid_set_vad(lid, p, vad.length))) throw new Error('Could not start language detection.');
  }
  post('status', {text: 'Detecting the language'});
  const codes = text(catalog.packs.flatMap(p => p.languages.map(l => l.id)).join(','));
  const out = new Uint8Array(32), probability = new Float32Array(1);
  for (let from = 0; from < samples.length; from += 60 * RATE) {
    const window = samples.subarray(from, from + 60 * RATE);
    const found = withBuffers([window, codes, out, probability], (audio, candidates, language, p) => {
      const result = x.tinylid_detect(lid, audio, window.length, candidates, language, out.length, p);
      if (result < 0) throw new Error('Language detection failed.');
      return result && {language: string(language), p: new Float32Array(x.memory.buffer, p, 1)[0]};
    });
    if (found) return found;
  }
  return null;
}

async function load(pack) {
  if (loaded.id === pack.id) return loaded.model;
  const file = await model({file: `${pack.id}.tzf.gz`, ...pack}, 'speech model');
  post('status', {text: 'Loading the speech model'});
  // One model at a time keeps memory low.
  if (loaded.model) x.tinyasr_free(loaded.model);
  loaded = {id: null, model: 0};
  const error = new Uint8Array(256);
  withBuffers([file, vad, error], (m, v, e) => {
    loaded.model = x.tinyasr_load(m, file.length, v, vad.length, e, error.length);
    if (!loaded.model) throw new Error(string(e) || 'Could not load the speech model.');
  });
  loaded.id = pack.id;
  return loaded.model;
}

function transcribe(recognizer, language, samples) {
  const file = withBuffers([text(language), new Uint8Array(256)], (l, e) => {
    const created = x.tinyasr_file_new(recognizer, l, 0, e, 256);
    if (!created) throw new Error(string(e) || 'Could not start recognition.');
    return created;
  });
  let count = 0;
  const drain = () => {
    for (let p; (p = x.tinyasr_file_next(file));) {
      const words = JSON.parse(string(p));
      count += words.length;
      post('words', {words});
    }
    post('progress', {seconds: Math.max(0, x.tinyasr_file_position(file))});
  };
  try {
    for (let from = 0; from < samples.length; from += 5 * RATE) {
      const chunk = samples.subarray(from, from + 5 * RATE);
      withBuffers([chunk], p => x.tinyasr_file_push(file, p, chunk.length));
      drain();
    }
    x.tinyasr_file_finish(file);
    drain();
  } finally {
    x.tinyasr_file_free(file);
  }
  return count;
}

onmessage = async ({data: {samples, language}}) => {
  try {
    post('status', {text: 'Starting the speech engine'});
    await engine();
    if (!catalog) {
      const response = await fetch('catalog.json');
      if (!response.ok) throw new Error(`Could not load the language list (${response.status}).`);
      catalog = await response.json();
    }
    vad ||= await model(SHARED.vad, 'voice detector');
    let p = null;
    if (language === 'auto') {
      const found = await detect(samples);
      if (!found) return post('done', {words: 0});
      ({language, p} = found);
    }
    const pack = catalog.packs.find(pack => pack.languages.some(l => l.id === language));
    if (!pack) throw new Error(`No speech model for “${language}”.`);
    post('language', {language, p});
    const recognizer = await load(pack);
    post('status', {text: 'Transcribing'});
    const started = performance.now();
    const words = transcribe(recognizer, language, samples);
    post('done', {words, seconds: (performance.now() - started) / 1000});
  } catch (error) {
    // A trap or a failed allocation leaves the instance unusable: the page starts a new worker.
    post('error', {text: error instanceof WebAssembly.RuntimeError || error instanceof RangeError
      ? 'The speech engine ran out of memory on this file. Try a shorter one.' : error.message});
  }
};
