//! Recognition and the dictation loop. One thread owns the models, so nothing here is shared.

use crate::audio::{RATE, Recorder};
use crate::catalog::{Pack, Settings, bundled, catalog};
use crate::text::{LiveTyper, LiveWords, Word, best, join, without_fillers};
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, Mutex};
use std::time::Duration;

pub enum Msg {
    Press,
    Release,
    Cancel,
    Audio(Vec<f32>),
}

#[derive(Clone, Copy, PartialEq)]
pub enum Phase {
    Ready,
    Listening,
    Working,
}

/// What the engine needs from the platform.
pub trait Output {
    /// Types into the focused app.
    fn type_text(&mut self, text: &str);
    fn show(&mut self, phase: Phase);
    fn report(&mut self, message: &str);
}

fn words(from: &[tinyasr::Word]) -> impl Iterator<Item = Word> + '_ {
    from.iter().map(|w| Word { text: w.text.clone(), join: w.join })
}

fn load(pack: &Pack) -> Result<tinyasr::Models, String> {
    let mut models = tinyasr::Models::load_file(pack.file(), bundled().join("silero_vad.onnx"))?;
    models.set_threads(4);
    Ok(models)
}

struct Live<'m> {
    session: tinyasr::Session<'m>,
    committed: Vec<Word>,
    /// Words that may still change. Kept between pushes, because most pushes bring no events.
    pending: Vec<Word>,
}

impl<'m> Live<'m> {
    fn new(models: &'m tinyasr::Models, language: &str, custom: &[String]) -> Result<Self, String> {
        let mut session = tinyasr::Session::new(models, catalog().code(language), Default::default())?;
        if !custom.is_empty() {
            let phrases: Vec<&str> = custom.iter().map(String::as_str).collect();
            session.set_context_phrases(&phrases, tinyasr::DEFAULT_CONTEXT_SCORE);
        }
        Ok(Live { session, committed: vec![], pending: vec![] })
    }

    fn apply(&mut self, events: Vec<tinyasr::Event>) -> LiveWords {
        for event in events {
            match event {
                tinyasr::Event::Commit(w) => {
                    self.committed.extend(words(&w));
                    self.pending.clear();
                }
                tinyasr::Event::Replace(w) => {
                    self.committed = words(&w).collect();
                    self.pending.clear();
                }
                tinyasr::Event::Partial { open, tail } => self.pending = words(&open).chain(words(&tail)).collect(),
                _ => {}
            }
        }
        let all = self.committed.iter().chain(&self.pending).cloned().collect();
        LiveWords { words: all, settled: self.committed.len() }
    }

    fn push(&mut self, samples: &[f32]) -> LiveWords {
        let events = self.session.push(samples);
        self.apply(events)
    }

    fn finish(&mut self) -> LiveWords {
        let events = self.session.finish();
        self.apply(events)
    }
}

/// Full-context pass over a whole recording.
pub fn transcribe(models: &tinyasr::Models, samples: &[f32], language: &str, custom: &[String]) -> Result<Vec<Word>, String> {
    let mut file = tinyasr::Transcription::new(models, catalog().code(language), tinyasr::DEFAULT_BEAM)?;
    if !custom.is_empty() {
        let phrases: Vec<&str> = custom.iter().map(String::as_str).collect();
        file.set_context_phrases(&phrases, tinyasr::DEFAULT_CONTEXT_SCORE);
    }
    let mut result = vec![];
    file.push(samples);
    for piece in &mut file {
        result.extend(words(&piece));
    }
    file.finish();
    for piece in file {
        result.extend(words(&piece));
    }
    Ok(result)
}

struct Detector(tinyasr::lid::Model);

impl Detector {
    fn load() -> Result<Detector, String> {
        let read = |name: &str| std::fs::read(bundled().join(name)).map_err(|e| format!("{name}: {e}"));
        let mut model = tinyasr::lid::Model::from_bytes(&read("tinylid.bin")?)?;
        model.set_vad(&read("silero_vad.onnx")?)?;
        Ok(Detector(model))
    }

    /// The likeliest of `candidates`, and whether that is clear enough to type words that can't be taken back.
    fn guess(&self, samples: &[f32], candidates: &[&str]) -> Option<(String, bool)> {
        // The detector hears codes, not ids. Where two ids share a code, the plain one wins.
        let mut ids = std::collections::BTreeMap::new();
        for &id in candidates {
            let code = catalog().code(id);
            if !ids.contains_key(code) || code == id {
                ids.insert(code, id);
            }
        }
        let codes: Vec<&str> = ids.keys().copied().collect();
        let (language, score) = self.0.detect(samples, &codes)?;
        let speech = self.0.speech(samples).map_or(0, |s| s.len()) as f32 / RATE as f32;
        // Scores are low for short speech even when the choice is clear, so compare them with each other.
        let total: f32 = codes
            .iter()
            .map(|c| if *c == language { score } else { self.0.detect(samples, &[c]).map_or(0.0, |g| g.1) })
            .sum();
        let share = if total > 0.0 { score / total } else { 0.0 };
        let language = ids.get(language.as_str()).map_or_else(|| language.clone(), |id| id.to_string());
        Some((language, speech >= 3.0 || speech >= 1.2 && share >= 0.85))
    }
}

pub struct Engine<O: Output> {
    settings: Arc<Mutex<Settings>>,
    messages: Receiver<Msg>,
    sender: Sender<Msg>,
    output: O,
}

/// How a recording ended.
enum End {
    Released,
    Cancelled,
}

impl<O: Output> Engine<O> {
    pub fn new(settings: Arc<Mutex<Settings>>, sender: Sender<Msg>, messages: Receiver<Msg>, output: O) -> Self {
        Engine { settings, messages, sender, output }
    }

    pub fn run(mut self) {
        // One pack stays loaded, and is dropped after a minute of rest.
        let mut loaded: Option<(String, tinyasr::Models)> = None;
        loop {
            let message = match self.messages.recv_timeout(Duration::from_secs(60)) {
                Ok(message) => message,
                Err(RecvTimeoutError::Timeout) => {
                    loaded = None;
                    continue;
                }
                Err(RecvTimeoutError::Disconnected) => return,
            };
            if !matches!(message, Msg::Press) {
                continue;
            }
            if let Err(error) = self.dictate(&mut loaded) {
                self.output.report(&error);
            }
            self.output.show(Phase::Ready);
        }
    }

    /// From the key going down to the last word typed.
    fn dictate(&mut self, loaded: &mut Option<(String, tinyasr::Models)>) -> Result<(), String> {
        let settings = self.settings.lock().unwrap_or_else(|e| e.into_inner()).clone();
        let installed: Vec<&str> = catalog().installed_languages().iter().map(|l| l.id.as_str()).collect();
        let auto = settings.language == "auto";
        let mut candidates: Vec<&str> =
            installed.iter().copied().filter(|id| settings.auto_languages.iter().any(|a| a == id)).collect();
        if candidates.is_empty() {
            candidates = installed.clone();
        }
        let detector = if auto { Some(Detector::load()?) } else { None };
        if !auto && !installed.contains(&settings.language.as_str()) {
            return Err("Download this language first.".into());
        }

        let recorder = Recorder::start(self.sender.clone())?;
        self.output.show(Phase::Listening);
        let mut samples: Vec<f32> = vec![];
        let mut end = None;
        let mut language = (!auto).then(|| settings.language.clone());

        // Auto waits until the language is clear, because typed words can't be taken back.
        let mut checked = 0;
        while language.is_none() && end.is_none() {
            end = self.receive(&mut samples);
            if let Some(detector) = &detector
                && end.is_none()
                && samples.len() >= checked + 8_000
            {
                checked = samples.len();
                language = detector.guess(&samples, &candidates).filter(|g| g.1).map(|g| g.0);
            }
        }

        let mut typer = None;
        let mut live_words = LiveWords::default();
        if let Some(language) = &language {
            let models = models(loaded, language)?;
            let mut live = Live::new(models, language, &settings.custom_words)?;
            let mut typing = LiveTyper::new(language, settings.remove_fillers);
            let mut pushed = 0;
            loop {
                if pushed < samples.len() {
                    live_words = live.push(&samples[pushed..]);
                    pushed = samples.len();
                    if end.is_none() {
                        let piece = typing.next(&live_words, false);
                        if !piece.is_empty() {
                            self.output.type_text(&piece);
                        }
                    }
                }
                if end.is_some() {
                    break;
                }
                end = self.receive(&mut samples);
            }
            live_words = live.finish();
            typer = Some(typing);
        }
        drop(recorder);

        // Under 0.3 s is an accidental tap.
        if matches!(end, Some(End::Cancelled)) || samples.len() <= 4_800 {
            return Ok(());
        }
        if samples.iter().all(|&s| s == 0.0) {
            return Err("The microphone sent only silence. Check which one is the default.".into());
        }
        self.output.show(Phase::Working);
        if let Some(typer) = &mut typer
            && !typer.inserted.is_empty()
        {
            // Part of the text is in the field already, so add only what is missing.
            let rest = typer.next(&live_words, true);
            if !rest.is_empty() {
                self.output.type_text(&rest);
            }
            return Ok(());
        }
        // The whole recording tells more than its beginning did.
        let guessed = detector.as_ref().and_then(|d| d.guess(&samples, &candidates)).map(|g| g.0);
        let live_text = if guessed.is_none() || guessed == language { join(&live_words.words) } else { String::new() };
        let Some(language) = guessed.or(language) else { return Ok(()) };
        let models = models(loaded, &language)?;
        let full = join(&transcribe(models, &samples, &language, &settings.custom_words)?);
        let mut result = best(full, live_text);
        if settings.remove_fillers {
            let parts: Vec<Word> = result.split(' ').map(|t| Word { text: t.into(), join: false }).collect();
            result = join(&without_fillers(&parts, &language));
        }
        if !result.is_empty() {
            self.output.type_text(&result);
        }
        Ok(())
    }

    /// Waits for audio or the end of the recording, taking everything that has arrived.
    fn receive(&mut self, samples: &mut Vec<f32>) -> Option<End> {
        let mut next = self.messages.recv().ok();
        loop {
            match next {
                Some(Msg::Audio(chunk)) => samples.extend(chunk),
                Some(Msg::Release) => return Some(End::Released),
                Some(Msg::Cancel) => return Some(End::Cancelled),
                Some(Msg::Press) => {}
                None => return None,
            }
            next = Some(self.messages.try_recv().ok()?);
        }
    }
}

fn models<'a>(loaded: &'a mut Option<(String, tinyasr::Models)>, language: &str) -> Result<&'a tinyasr::Models, String> {
    let pack = catalog().pack_for(language).filter(|p| p.installed()).ok_or("Download this language first.")?;
    if loaded.as_ref().is_none_or(|l| l.0 != pack.id) {
        *loaded = None;
        *loaded = Some((pack.id.clone(), load(pack)?));
    }
    Ok(&loaded.as_ref().ok_or("No model loaded.")?.1)
}

/// `gooya --transcribe file.wav language`
pub fn transcribe_file(path: &str, language: &str) -> Result<String, String> {
    let samples = crate::audio::read_wav(path)?;
    let language = match language {
        "auto" => {
            let ids: Vec<&str> = catalog().installed_languages().iter().map(|l| l.id.as_str()).collect();
            Detector::load()?.guess(&samples, &ids).map(|g| g.0).ok_or("No speech heard.")?
        }
        id => id.to_string(),
    };
    let mut loaded = None;
    let models = models(&mut loaded, &language)?;
    Ok(join(&transcribe(models, &samples, &language, &[])?))
}
