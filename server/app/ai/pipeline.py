from typing import Any, Dict, List, Optional

from sqlalchemy.orm import Session

from ..config import settings
from ..constants import DEFAULT_DIMENSIONS
from ..models import Annotation, CorrectionResult, EssayTask, RubricTemplate, Submission
from .contract import load_contract
from .prompts import PROMPT_VERSION
from .providers import get_llm_provider
from .validation import build_sentences, validate_ai_output
from ..services.quota import ensure_quota_available, record_usage


def run_correction_pipeline(
    db: Session,
    submission: Submission,
    task: Optional[EssayTask],
    rubric: Optional[RubricTemplate],
    provider: Optional[Any] = None,
    user_id: Optional[int] = None,
) -> CorrectionResult:
    """Run OCR-clean text -> LLM correction -> validation -> persist result/annotations."""
    text = (submission.clean_text or submission.raw_text or "").strip()
    if not text:
        raise ValueError("submission has no text to correct")

    has_handwriting = submission.source_type in ("image", "both")
    dims: List[Dict[str, Any]] = list(rubric.dimensions) if rubric and rubric.dimensions else list(DEFAULT_DIMENSIONS)
    if not has_handwriting:
        handwriting_key = load_contract()["handwriting_dimension_key"]
        dims = [d for d in dims if d["key"] != handwriting_key]

    sentences = build_sentences(text)
    payload = {
        "text": text,
        "sentences": sentences,
        "dimensions": dims,
        "task": {
            "title": task.title if task else "",
            "grade": task.grade if task else "",
            "genre": task.genre if task else "",
            "word_limit": task.word_limit if task else None,
        },
    }

    ensure_quota_available(db, user_id)
    llm = provider or get_llm_provider()
    raw_out, usage = llm.correct(payload)
    usage = dict(usage or {})
    validated = validate_ai_output(raw_out, text, dims)
    model_name = str(usage.get("provider") or settings.llm_model)

    existing = db.query(CorrectionResult).filter(CorrectionResult.submission_id == submission.id).count()
    result = CorrectionResult(
        submission_id=submission.id,
        version=existing + 1,
        ai_result=validated,
        model=model_name,
        prompt_version=PROMPT_VERSION,
        token_usage=usage,
    )
    db.add(result)
    db.flush()

    if user_id:
        charge = record_usage(
            db,
            user_id,
            usage,
            source="server",
            model=model_name,
            submission_id=submission.id,
            result_id=result.id,
        )
        if charge["charged"]:
            usage = dict(usage)
            usage["cost_cny"] = charge["cost_cny"]
            usage["quota_charged"] = True
            usage["billed_to"] = user_id
            result.token_usage = usage

    for a in validated["annotations"]:
        db.add(
            Annotation(
                submission_id=submission.id,
                result_id=result.id,
                sentence_id=a["sentence_id"],
                quote=a["quote"],
                type=a["type"],
                severity=a["severity"],
                problem=a["problem"],
                suggestion=a["suggestion"],
                revised=a["revised"],
                source="ai",
                status="pending",
            )
        )

    submission.status = "corrected"
    db.commit()
    db.refresh(result)
    return result
