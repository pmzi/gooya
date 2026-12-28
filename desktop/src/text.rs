//! Turning recognized words into the text to type. A port of the Mac app's `LiveTyper.swift`.

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Word {
    pub text: String,
    /// True when the word is written without a space before it.
    pub join: bool,
}

#[derive(Clone, Debug, Default)]
pub struct LiveWords {
    pub words: Vec<Word>,
    /// The first `settled` words will not change any more.
    pub settled: usize,
}

fn append(result: &mut String, before_is_empty: bool, before_ends_line: bool, word: &Word) {
    if !before_is_empty && !word.join && !before_ends_line {
        result.push(' ');
    }
    result.push_str(&word.text);
}

pub fn join(words: &[Word]) -> String {
    let mut result = String::new();
    for word in words {
        let (empty, line) = (result.is_empty(), result.ends_with('\n'));
        append(&mut result, empty, line, word);
    }
    result.trim().to_string()
}

/// The full pass reads better but sometimes drops a clause before a pause. The live text keeps it.
pub fn best(full: String, live: String) -> String {
    if (full.chars().count() as f64) < live.chars().count() as f64 * 0.85 { live } else { full }
}

/// Per language, because "um" is a word in German and Portuguese.
fn fillers(language: &str) -> &'static [&'static str] {
    match language.get(..2).unwrap_or(language) {
        "en" => &["um", "umm", "uhm", "uh", "uhh", "erm", "hmm"],
        "de" => &["äh", "ähm", "öh", "öhm", "hmm"],
        "fr" => &["euh", "heu", "hmm"],
        "es" => &["eh", "ehm", "em", "mmm"],
        "it" => &["ehm", "eh", "mmm"],
        _ => &[],
    }
}

fn key(text: &str) -> String {
    let letters: String = text.to_lowercase().chars().filter(|c| c.is_alphanumeric()).collect();
    if letters.is_empty() { text.to_string() } else { letters }
}

pub fn without_fillers(words: &[Word], language: &str) -> Vec<Word> {
    let fillers = fillers(language);
    words.iter().filter(|w| !fillers.contains(&key(&w.text).as_str())).cloned().collect()
}

/// Decides which live words are safe to type. Typed text can't be corrected later, so a word waits
/// until two different updates agree on it and more words follow it, or its sentence is settled.
pub struct LiveTyper {
    language: String,
    remove_fillers: bool,
    /// Everything handed out so far.
    pub inserted: String,
    done: Vec<String>,
    previous: Vec<String>,
    latest: Vec<String>,
}

impl LiveTyper {
    pub fn new(language: &str, remove_fillers: bool) -> Self {
        LiveTyper {
            language: language.into(),
            remove_fillers,
            inserted: String::new(),
            done: vec![],
            previous: vec![],
            latest: vec![],
        }
    }

    /// The text to type now. `last` releases every remaining word.
    pub fn next(&mut self, live: &LiveWords, last: bool) -> String {
        let words = &live.words;
        let keys: Vec<String> = words.iter().map(|w| key(&w.text)).collect();
        // Most audio chunks bring no update, and those must not count as agreement.
        if keys == self.latest && !last && live.settled <= self.done.len() {
            return String::new();
        }
        if keys != self.latest {
            self.previous = std::mem::replace(&mut self.latest, keys.clone());
        }
        let start = self.position(&keys);
        let mut end = keys.len();
        if !last {
            let agreed = keys.iter().zip(&self.previous).take_while(|(a, b)| a == b).count();
            end = live.settled.max(agreed.min(keys.len().saturating_sub(2)));
        }
        if end <= start {
            return String::new();
        }
        self.done.extend_from_slice(&keys[start..end]);
        let fillers = if self.remove_fillers { fillers(&self.language) } else { &[] };
        let mut piece = String::new();
        for (word, key) in words[start..end].iter().zip(&keys[start..end]) {
            if fillers.contains(&key.as_str()) {
                continue;
            }
            let before = if piece.is_empty() { &self.inserted } else { &piece };
            let (empty, line) = (before.is_empty(), before.ends_with('\n'));
            append(&mut piece, empty, line, word);
        }
        self.inserted.push_str(&piece);
        piece
    }

    /// Where the words not yet typed begin. The recognizer may have revised earlier words into more or
    /// fewer ones, so look near the expected place for the best match with the last typed words.
    fn position(&self, keys: &[String]) -> usize {
        let expected = self.done.len();
        let mut best = (i64::MIN, expected.min(keys.len()));
        for index in expected.saturating_sub(4)..=(expected + 4).min(keys.len()) {
            let recent = self.done.iter().rev().take(4);
            let matches = recent.zip(keys[..index].iter().rev()).filter(|(a, b)| a == b).count();
            let score = matches as i64 * 3 - (index as i64 - expected as i64).abs();
            if score > best.0 {
                best = (score, index);
            }
        }
        best.1
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn live(text: &str, settled: usize) -> LiveWords {
        let words = text.split_whitespace().map(|t| Word { text: t.into(), join: false }).collect();
        LiveWords { words, settled }
    }

    #[test]
    fn words_wait_for_agreement_and_following_words() {
        let mut typer = LiveTyper::new("en", true);
        assert_eq!(typer.next(&live("one two three four", 0), false), "");
        assert_eq!(typer.next(&live("one two three four five", 0), false), "one two three");
        assert_eq!(typer.next(&live("one two three four five", 0), true), " four five");
    }

    #[test]
    fn fillers_are_dropped_only_where_they_are_fillers() {
        let mut typer = LiveTyper::new("en", true);
        assert_eq!(typer.next(&live("Um, we uh go", 0), true), "we go");
        let mut typer = LiveTyper::new("pt", true);
        assert_eq!(typer.next(&live("um dia", 0), true), "um dia");
    }

    #[test]
    fn a_revision_does_not_repeat_typed_words() {
        let mut typer = LiveTyper::new("en", true);
        typer.next(&live("the meet in is", 3), false);
        assert_eq!(typer.next(&live("the meeting is today", 0), true), " today");
    }

    #[test]
    fn shorter_full_text_loses_to_live_text() {
        assert_eq!(best("short".into(), "a much longer sentence".into()), "a much longer sentence");
        assert_eq!(best("about the same".into(), "about the same.".into()), "about the same");
    }
}
