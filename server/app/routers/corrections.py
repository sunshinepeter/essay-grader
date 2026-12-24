from typing import Dict, List

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from ..ai.validation import validate_scores
from ..database import get_db
from ..deps import get_current_user
from ..models import Annotation, CorrectionJob, CorrectionResult, Submission, User, utcnow
from ..schemas import AnnotationOut, CorrectionResultOut, JobOut, ReviewIn
from ..services.audit import log_audit
from ..services.jobs import runner
from ..services.quota import ensure_quota_available
from .submissions import get_accessible_submission, submission_out
from .tasks import get_accessible_task

router = APIRouter(prefix="/api", tags=["corrections"])


def latest_result(submission_id: int, db: Session):
    return (
        db.query(CorrectionResult)
        .filter(CorrectionResult.submission_id == submission_id)
        .order_by(CorrectionResult.version.desc())
        .first()
    )


def result_out(result: CorrectionResult, db: Session) -> CorrectionResultOut:
    out = CorrectionResultOut.model_validate(result)
    anns = (
        db.query(Annotation)
        .filter(Annotation.submission_id == result.submission_id, Annotation.result_id == result.id)
        .order_by(Annotation.id)
        .all()
    )
    out.annotations = [AnnotationOut.model_validate(a) for a in anns]
    return out


@router.post("/submissions/{submission_id}/correct", response_model=JobOut, status_code=status.HTTP_202_ACCEPTED)
def start_correction(submission_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    sub = get_accessible_submission(submission_id, db, user)
    text = (sub.clean_text or sub.raw_text or "").strip()
    if not text:
        raise HTTPException(status_code=400, detail="作文还没有文本内容，请先录入文本或完成 OCR")
    active = (
        db.query(CorrectionJob)
        .filter(CorrectionJob.submission_id == sub.id, CorrectionJob.status.in_(("queued", "running")))
        .first()
    )
    if active is not None:
        return active
    ensure_quota_available(db, user.id)
    job = CorrectionJob(submission_id=sub.id, job_type="correct", status="queued", requested_by=user.id)
    db.add(job)
    log_audit(db, user, "submission.correct", target="submission:{}".format(sub.id))
    db.commit()
    db.refresh(job)
    runner.submit_correction(job.id)
    return job


@router.get("/jobs/{job_id}", response_model=JobOut)
def get_job(job_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    job = db.get(CorrectionJob, job_id)
    if job is None:
        raise HTTPException(status_code=404, detail="Job not found")
    get_accessible_submission(job.submission_id, db, user)
    db.refresh(job)
    return job


@router.get("/submissions/{submission_id}/result", response_model=CorrectionResultOut)
def get_result(submission_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    sub = get_accessible_submission(submission_id, db, user)
    result = latest_result(sub.id, db)
    if result is None:
        raise HTTPException(status_code=404, detail="No correction result yet")
    return result_out(result, db)


@router.get("/tasks/{task_id}/results", response_model=List[CorrectionResultOut])
def list_task_results(task_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    task = get_accessible_task(task_id, db, user)
    sub_ids = [
        row[0]
        for row in db.query(Submission.id).filter(Submission.task_id == task.id).all()
    ]
    if not sub_ids:
        return []
    rows = (
        db.query(CorrectionResult)
        .filter(CorrectionResult.submission_id.in_(sub_ids))
        .order_by(CorrectionResult.submission_id, CorrectionResult.version.desc())
        .all()
    )
    latest: Dict[int, CorrectionResult] = {}
    for row in rows:
        latest.setdefault(row.submission_id, row)
    if not latest:
        return []
    annotations = (
        db.query(Annotation)
        .filter(Annotation.result_id.in_([r.id for r in latest.values()]))
        .order_by(Annotation.id)
        .all()
    )
    by_result: Dict[int, List[AnnotationOut]] = {}
    for ann in annotations:
        by_result.setdefault(ann.result_id, []).append(AnnotationOut.model_validate(ann))
    out: List[CorrectionResultOut] = []
    for result in sorted(latest.values(), key=lambda r: r.submission_id):
        item = CorrectionResultOut.model_validate(result)
        item.annotations = by_result.get(result.id, [])
        out.append(item)
    return out


@router.patch("/submissions/{submission_id}/review", response_model=CorrectionResultOut)
def review_submission(
    submission_id: int, body: ReviewIn, user: User = Depends(get_current_user), db: Session = Depends(get_db)
):
    sub = get_accessible_submission(submission_id, db, user)
    result = latest_result(sub.id, db)
    if result is None:
        raise HTTPException(status_code=409, detail="请先完成 AI 初评再进行复核")

    existing = {
        a.id: a
        for a in db.query(Annotation)
        .filter(Annotation.submission_id == sub.id, Annotation.result_id == result.id)
        .all()
    }
    kept_ids = set()
    for item in body.annotations:
        if item.id is not None and item.id in existing:
            a = existing[item.id]
            a.sentence_id = item.sentence_id or a.sentence_id
            a.quote = item.quote
            a.type = item.type
            a.severity = item.severity
            a.problem = item.problem
            a.suggestion = item.suggestion
            a.revised = item.revised
            a.status = item.status or a.status
            kept_ids.add(a.id)
        else:
            a = Annotation(
                submission_id=sub.id,
                result_id=result.id,
                sentence_id=item.sentence_id,
                quote=item.quote,
                type=item.type,
                severity=item.severity,
                problem=item.problem,
                suggestion=item.suggestion,
                revised=item.revised,
                source="teacher",
                status=item.status if item.status and item.status != "pending" else "accepted",
            )
            db.add(a)
            db.flush()
            kept_ids.add(a.id)
    for aid, a in existing.items():
        if aid not in kept_ids:
            db.delete(a)

    ai = result.ai_result or {}
    ai_scores = ai.get("scores") or {}
    raw_scores = {k: v.model_dump() for k, v in body.scores.items()}
    dims = [{"key": k, "max_score": (v or {}).get("max", 0) or 1} for k, v in ai_scores.items()]
    if not dims:
        dims = [{"key": k, "max_score": (v or {}).get("max", 0) or 1} for k, v in raw_scores.items()]
    validated = validate_scores(raw_scores, dims)
    total = round(sum(v["score"] for v in validated.values()), 1)
    total_max = round(sum(v["max"] for v in validated.values()), 1)

    result.teacher_result = {
        "scores": validated,
        "total_score": total,
        "total_max": total_max,
        "summary": body.summary if body.summary is not None else ai.get("summary", ""),
        "strengths": body.strengths if body.strengths is not None else ai.get("strengths", []),
        "improvements": body.improvements if body.improvements is not None else ai.get("improvements", []),
        "next_steps": body.next_steps if body.next_steps is not None else ai.get("next_steps", ""),
    }
    result.final_score = total
    result.reviewed_by = user.id
    result.reviewed_at = utcnow()
    sub.status = "reviewed"
    log_audit(db, user, "submission.review", target="submission:{}".format(sub.id), detail={"final_score": total})
    db.commit()
    db.refresh(result)
    return result_out(result, db)
