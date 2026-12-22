import math
import re
from typing import Any, Dict, List, Tuple

from .contract import load_contract
from .prompts import ANNOTATION_TYPES

_CONTRACT = load_contract()
_SENTENCE_RE = re.compile(_CONTRACT["sentence_split"]["regex"])
_SENTENCE_ID_FORMAT = _CONTRACT["sentence_split"]["id_format"]
_WS_RE = re.compile(r"\s+")
_TRAILING_PUNCT = _CONTRACT["quote_matching"]["trailing_punct"]
_QUOTE_NORMALIZE_WS = bool(_CONTRACT["quote_matching"].get("normalize_whitespace", True))

VALID_SEVERITIES = set(_CONTRACT["severities"])
_DEFAULT_SEVERITY = _CONTRACT["default_severity"]
_DEFAULT_TYPE = _CONTRACT["default_annotation_type"]

_SCORING = _CONTRACT["scoring"]
_SCORE_STEP = float(_SCORING["step"])
_SCORE_MIN = float(_SCORING["min"])
_SCORE_DEFAULT_RATIO = float(_SCORING["default_ratio"])
_SCORE_EVIDENCE_MAX = int(_SCORING["evidence_max"])
_LIMITS = _CONTRACT["limits"]


def split_paragraphs(text: str) -> List[str]:
    paragraphs = []
    for block in re.split(r"\n+", text or ""):
        block = block.strip()
        if block:
            paragraphs.append(block)
    return paragraphs


def build_sentences(text: str) -> List[Dict[str, Any]]:
    """Split text into sentences with stable IDs like p1-s2."""
    sentences: List[Dict[str, Any]] = []
    for pi, para in enumerate(split_paragraphs(text), start=1):
        parts = [m.group(0).strip() for m in _SENTENCE_RE.finditer(para)]
        parts = [p for p in parts if p]
        for si, sent in enumerate(parts, start=1):
            sentences.append(
                {
                    "sentence_id": _SENTENCE_ID_FORMAT.format(paragraph=pi, sentence=si),
                    "text": sent,
                }
            )
    return sentences


def _normalize(s: str) -> str:
    if not _QUOTE_NORMALIZE_WS:
        return s or ""
    return _WS_RE.sub("", s or "")


def quote_matches(quote: str, text: str) -> bool:
    q = _normalize(quote)
    if not q:
        return False
    t = _normalize(text)
    if q in t:
        return True
    stripped = q.rstrip(_TRAILING_PUNCT)
    return bool(stripped) and stripped in t


def _round_to_step(score: float) -> float:
    # half-up rounding, matching Swift's .rounded() on the client
    stepped = math.floor(score / _SCORE_STEP + 0.5) * _SCORE_STEP
    return round(stepped, 1)


def validate_scores(raw_scores: Any, dimensions: List[Dict[str, Any]]) -> Dict[str, Dict[str, Any]]:
    """Ensure exactly the rubric dimensions exist, with scores clamped to [0, max]."""
    result: Dict[str, Dict[str, Any]] = {}
    raw = raw_scores if isinstance(raw_scores, dict) else {}
    # accept both camelCase and snake_case keys from models
    for d in dimensions:
        key = d["key"]
        max_score = float(d["max_score"])
        item = raw.get(key) or raw.get(_camel(key)) or {}
        if not isinstance(item, dict):
            item = {}
        try:
            score = float(item.get("score", round(max_score * _SCORE_DEFAULT_RATIO, 1)))
        except (TypeError, ValueError):
            score = round(max_score * _SCORE_DEFAULT_RATIO, 1)
        score = max(_SCORE_MIN, min(max_score, _round_to_step(score)))
        evidence = item.get("evidence") or []
        if not isinstance(evidence, list):
            evidence = []
        result[key] = {
            "score": score,
            "max": max_score,
            "comment": str(item.get("comment") or ""),
            "evidence": [str(e) for e in evidence][:_SCORE_EVIDENCE_MAX],
        }
    return result


def _camel(snake: str) -> str:
    parts = snake.split("_")
    return parts[0] + "".join(p.capitalize() for p in parts[1:])


def validate_annotations(
    raw_annotations: Any, text: str, sentence_ids: set
) -> Tuple[List[Dict[str, Any]], int]:
    valid: List[Dict[str, Any]] = []
    dropped = 0
    if not isinstance(raw_annotations, list):
        return valid, dropped
    for item in raw_annotations:
        if not isinstance(item, dict):
            dropped += 1
            continue
        quote = str(item.get("quote") or "").strip()
        if not quote_matches(quote, text):
            dropped += 1
            continue
        sev = str(item.get("severity") or _DEFAULT_SEVERITY)
        if sev not in VALID_SEVERITIES:
            sev = _DEFAULT_SEVERITY
        atype = str(item.get("type") or _DEFAULT_TYPE)
        if atype not in ANNOTATION_TYPES:
            atype = _DEFAULT_TYPE
        sid = str(item.get("sentence_id") or "")
        if sid not in sentence_ids:
            sid = ""
        valid.append(
            {
                "sentence_id": sid,
                "quote": quote,
                "type": atype,
                "severity": sev,
                "problem": str(item.get("problem") or ""),
                "suggestion": str(item.get("suggestion") or ""),
                "revised": str(item.get("revised") or ""),
            }
        )
    return valid, dropped


def validate_ai_output(
    ai_out: Dict[str, Any], text: str, dimensions: List[Dict[str, Any]]
) -> Dict[str, Any]:
    sentences = build_sentences(text)
    sentence_ids = {s["sentence_id"] for s in sentences}
    annotations, dropped = validate_annotations(ai_out.get("annotations"), text, sentence_ids)
    scores = validate_scores(ai_out.get("scores"), dimensions)
    total_score = round(sum(v["score"] for v in scores.values()), 1)
    total_max = round(sum(v["max"] for v in scores.values()), 1)

    def _str_list(v: Any, limit: int) -> List[str]:
        if not isinstance(v, list):
            return []
        return [str(x) for x in v if str(x).strip()][:limit]

    next_steps = ""
    for key in _LIMITS["next_steps_keys"]:
        candidate = ai_out.get(key)
        if candidate:
            next_steps = str(candidate)
            break
    return {
        "annotations": annotations,
        "annotations_dropped": dropped,
        "scores": scores,
        "total_score": total_score,
        "total_max": total_max,
        "summary": str(ai_out.get("summary") or ""),
        "strengths": _str_list(ai_out.get("strengths"), int(_LIMITS["strengths_max"])),
        "improvements": _str_list(ai_out.get("improvements"), int(_LIMITS["improvements_max"])),
        "next_steps": next_steps,
    }
