#!/usr/bin/env python3
"""Writes Resources/catalog.json: every TinyASR pack with its checksum, and the languages it serves."""
import hashlib, json, pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
MODELS = ROOT / "vendor/tinyasr/models"
REV = "39021c5372df3d311c9968583c60331e03ab097b"

# pack -> {code the pack uses: display name}. English and Bengali exist in several packs; one is listed.
PACKS = {
    "en-es-it-pt": {"en": "English", "es": "Spanish", "it": "Italian", "pt": "Portuguese"},
    "fa": {"fa": "Persian"},
    "en-fa": {"fa-en": "Persian + English"},
    "ar": {"ar": "Arabic", "ar-EG": "Arabic (Egypt)", "ar-Levantine": "Arabic (Levant)", "ar-Gulf": "Arabic (Gulf)",
           "ar-IQ": "Arabic (Iraq)", "ar-MA": "Arabic (Morocco)", "ar-DZ": "Arabic (Algeria)",
           "ar-TN": "Arabic (Tunisia)", "ar-LY": "Arabic (Libya)", "ar-SD": "Arabic (Sudan)",
           "ar-YE": "Arabic (Yemen)", "ar-MR": "Arabic (Mauritania)"},
    "am": {"am": "Amharic"}, "be": {"be": "Belarusian"},
    "bg-sr-hr-bs-sl-mk": {"bg": "Bulgarian", "sr": "Serbian (Cyrillic)", "sr_latn": "Serbian (Latin)",
                          "hr": "Croatian", "bs": "Bosnian", "sl": "Slovenian", "mk": "Macedonian"},
    "bn": {"bn": "Bengali"}, "el": {"el": "Greek"}, "en-km": {"km": "Khmer"},
    "en-ru-uk": {"ru": "Russian", "uk": "Ukrainian"}, "fr-de": {"fr": "French", "de": "German"},
    "gu-bn-pa-si-or-as": {"gu": "Gujarati", "pa": "Punjabi", "si": "Sinhala", "or": "Odia", "as": "Assamese"},
    "he": {"he": "Hebrew"}, "hi-mr-ur": {"hi": "Hindi", "mr": "Marathi", "ur": "Urdu"},
    "hu-fi-et": {"hu": "Hungarian", "fi": "Finnish", "et": "Estonian"},
    "id-ms": {"id": "Indonesian", "ms": "Malay"},
    "ja": {"ja": "Japanese", "ja-Hira": "Japanese (Hiragana)", "ja-Kana": "Japanese (Katakana)"},
    "ka-hy": {"ka": "Georgian", "hy": "Armenian"}, "kk-ky": {"kk": "Kazakh", "ky": "Kyrgyz"},
    "ko": {"ko": "Korean"}, "ku": {"ku-Kurmanji": "Kurdish (Kurmanji)", "ku-Sorani": "Kurdish (Sorani)"},
    "lt-lv": {"lt": "Lithuanian", "lv": "Latvian"}, "mn": {"mn": "Mongolian"}, "my": {"my": "Burmese"},
    "nl-sv-no-da-is-af": {"nl": "Dutch", "sv": "Swedish", "no-Bokmål": "Norwegian (Bokmål)",
                          "no-Nynorsk": "Norwegian (Nynorsk)", "da": "Danish", "is": "Icelandic", "af": "Afrikaans"},
    "pl-cs-sk": {"pl": "Polish", "cs": "Czech", "sk": "Slovak"}, "ro-sq": {"ro": "Romanian", "sq": "Albanian"},
    "ta-te-kn-ml": {"ta": "Tamil", "te": "Telugu", "kn": "Kannada", "ml": "Malayalam"},
    "tg": {"tg": "Tajik"}, "th-lo": {"th": "Thai", "lo": "Lao"}, "tk": {"tk": "Turkmen"},
    "tr-az": {"tr": "Turkish", "az": "Azerbaijani"}, "tt-ba": {"tt": "Tatar", "ba": "Bashkir"},
    "uz": {"uz-Latn": "Uzbek (Latin)", "uz-Latin-Russian": "Uzbek (Mixed)", "uz-Cyrl": "Uzbek (Cyrillic)"},
    "vi": {"vi": "Vietnamese"}, "yue": {"yue": "Cantonese"},
    "zh": {"zh-Hans": "Chinese (Simplified)", "zh-Hant": "Chinese (Traditional)"},
}

# Entries that run a model code another entry already uses as its id.
CODES = {"fa-en": "fa"}

packs = []
for name, languages in PACKS.items():
    data = (MODELS / f"{name}.tzf.gz").read_bytes()
    packs.append({"id": name, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest(),
                  "languages": [{"id": code, "name": label, **({"code": CODES[code]} if code in CODES else {})}
                                for code, label in languages.items()]})
catalog = {"baseURL": f"https://raw.githubusercontent.com/dkaraush/tinyasr/{REV}/models/", "packs": packs}
(ROOT / "Resources/catalog.json").write_text(json.dumps(catalog, ensure_ascii=False, indent=1) + "\n")
print(len(packs), "packs,", sum(len(p["languages"]) for p in packs), "languages")
