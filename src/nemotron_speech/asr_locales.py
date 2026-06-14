"""Supported Nemotron 3.5 ASR locales (from HuggingFace model card)."""

from __future__ import annotations

ASR_AUTO_LANG = "auto"

# tier -> list of (code, label)
ASR_LOCALE_TIERS: dict[str, list[tuple[str, str]]] = {
    "transcription_ready": [
        ("en-US", "English (US)"),
        ("en-GB", "English (UK)"),
        ("es-US", "Spanish (US)"),
        ("es-ES", "Spanish (Spain)"),
        ("fr-FR", "French (France)"),
        ("fr-CA", "French (Canada)"),
        ("it-IT", "Italian"),
        ("pt-BR", "Portuguese (Brazil)"),
        ("pt-PT", "Portuguese (Portugal)"),
        ("nl-NL", "Dutch"),
        ("de-DE", "German"),
        ("tr-TR", "Turkish"),
        ("ru-RU", "Russian"),
        ("ar-AR", "Arabic"),
        ("hi-IN", "Hindi"),
        ("ja-JP", "Japanese"),
        ("ko-KR", "Korean"),
        ("vi-VN", "Vietnamese"),
        ("uk-UA", "Ukrainian"),
    ],
    "broad_coverage": [
        ("pl-PL", "Polish"),
        ("sv-SE", "Swedish"),
        ("cs-CZ", "Czech"),
        ("nb-NO", "Norwegian Bokmål"),
        ("da-DK", "Danish"),
        ("bg-BG", "Bulgarian"),
        ("fi-FI", "Finnish"),
        ("hr-HR", "Croatian"),
        ("sk-SK", "Slovak"),
        ("zh-CN", "Mandarin (China)"),
        ("hu-HU", "Hungarian"),
        ("ro-RO", "Romanian"),
        ("et-EE", "Estonian"),
    ],
    "adaptation_ready": [
        ("el-GR", "Greek"),
        ("lt-LT", "Lithuanian"),
        ("lv-LV", "Latvian"),
        ("mt-MT", "Maltese"),
        ("sl-SI", "Slovenian"),
        ("he-IL", "Hebrew"),
        ("th-TH", "Thai"),
        ("nn-NO", "Norwegian Nynorsk"),
    ],
}

ASR_SUPPORTED_LOCALES: frozenset[str] = frozenset(
    code for entries in ASR_LOCALE_TIERS.values() for code, _ in entries
)


def is_multilingual_model_id(model_id: str) -> bool:
    mid = (model_id or "").lower()
    return "3.5-asr" in mid or "nemotron-3.5" in mid


def left_context_frames(model_id: str) -> int:
    return 56 if is_multilingual_model_id(model_id) else 70


def normalize_target_lang(value: str | None, *, default: str = "en-US") -> str:
    lang = (value or default).strip()
    if lang == ASR_AUTO_LANG:
        return ASR_AUTO_LANG
    if lang in ASR_SUPPORTED_LOCALES:
        return lang
    raise ValueError(f"Unsupported ASR target_lang: {lang!r}")


def languages_api_payload() -> dict:
    tiers = {
        "transcription_ready": [
            {"code": code, "label": label} for code, label in ASR_LOCALE_TIERS["transcription_ready"]
        ],
        "broad_coverage": [
            {"code": code, "label": label} for code, label in ASR_LOCALE_TIERS["broad_coverage"]
        ],
        "adaptation_ready": [
            {"code": code, "label": label} for code, label in ASR_LOCALE_TIERS["adaptation_ready"]
        ],
    }
    return {
        "auto": {"code": ASR_AUTO_LANG, "label": "Auto-detect language"},
        "tiers": tiers,
        "supported_locales": sorted(ASR_SUPPORTED_LOCALES),
    }
