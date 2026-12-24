from typing import Any, Dict, Optional

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.orm import Session

from ..ai.validation import validate_scores
from ..database import get_db
from ..deps import get_accessible_class, get_current_user
from ..models import Annotation, CorrectionResult, EssayTask, Klass, Student, Submission, User, utcnow
from ..schemas import SyncMapping, SyncRequest, SyncResponse, SyncSubmissionMapping
from ..services.audit import log_audit
from ..services.cleanup import clear_submission_images, delete_submission_data
from ..services.quota import extract_token_counts, record_usage
from .corrections import latest_result
from .submissions import delete_student_task_submissions, get_accessible_submission
from .tasks import get_accessible_task

router = APIRouter(prefix="/api/sync", tags=["sync"])

ALLOWED_SOURCES = ("text", "image", "both")
ALLOWED_STATUSES = ("pending", "ocr_done", "corrected", "reviewed", "archived")


def _normalize_content(content: Any) -> Dict[str, Any]:
    if not isinstance(content, dict):
        return {}
    out = dict(content)
    scores = out.get("scores")
    if isinstance(scores, dict):
        dims = []
        for key, item in scores.items():
            if not isinstance(item, dict):
                continue
            try:
                max_score = float(item.get("max", 100) or 100)
            except (TypeError, ValueError):
                max_score = 100.0
            dims.append({"key": key, "max_score": max_score})
        if dims:
            validated = validate_scores(scores, dims)
            out["scores"] = validated
            out["total_score"] = round(sum(v["score"] for v in validated.values()), 1)
            out["total_max"] = round(sum(v["max"] for v in validated.values()), 1)
    for key in ("strengths", "improvements"):
        if not isinstance(out.get(key), list):
            out[key] = []
    for key in ("summary", "next_steps"):
        if out.get(key) is None:
            out[key] = ""
    return out


def _match_student(students, student_no: str, name: str) -> Optional[Student]:
    no = student_no.strip()
    clean_name = name.strip()
    if no:
        for student in students:
            if student.student_no == no:
                return student
    if clean_name:
        for student in students:
            if student.name == clean_name:
                return student
    return None


@router.post("", response_model=SyncResponse)
def sync_local_workspace(
    body: SyncRequest, user: User = Depends(get_current_user), db: Session = Depends(get_db)
):
    class_map: Dict[int, int] = {}
    student_map: Dict[int, int] = {}
    task_map: Dict[int, int] = {}
    submission_mappings = []

    def resolve_class(client_id: int) -> int:
        if client_id in class_map:
            return class_map[client_id]
        if client_id > 0:
            klass = get_accessible_class(client_id, db, user)
            class_map[client_id] = klass.id
            return klass.id
        raise HTTPException(status_code=400, detail="本地班级未包含在同步数据中")

    for item in body.classes:
        name = item.name.strip()
        grade = item.grade.strip()
        existing = (
            db.query(Klass)
            .filter(
                Klass.school_id == user.school_id,
                Klass.teacher_id == user.id,
                Klass.name == name,
                Klass.grade == grade,
            )
            .order_by(Klass.id)
            .first()
        )
        if existing is not None:
            klass = existing
        else:
            klass = Klass(school_id=user.school_id, name=name, grade=grade, teacher_id=user.id)
            db.add(klass)
            db.flush()
        class_map[item.client_id] = klass.id

    for item in body.students:
        class_id = resolve_class(item.class_client_id)
        name = item.name.strip()
        student_no = item.student_no.strip()
        if item.client_id > 0:
            student = db.get(Student, item.client_id)
            if student is not None and student.class_id == class_id:
                student_map[item.client_id] = student.id
                continue
        students = db.query(Student).filter(Student.class_id == class_id).order_by(Student.id).all()
        existing = _match_student(students, student_no, name)
        if existing is not None:
            if name and existing.name != name and (not student_no or existing.student_no == student_no):
                existing.name = name
            student = existing
        else:
            student = Student(class_id=class_id, student_no=student_no, name=name)
            db.add(student)
            db.flush()
        student_map[item.client_id] = student.id

    for item in body.tasks:
        class_id = resolve_class(item.class_client_id)
        title = item.title.strip()
        if item.client_id > 0:
            task = get_accessible_task(item.client_id, db, user)
            task_map[item.client_id] = task.id
            continue
        existing = (
            db.query(EssayTask)
            .filter(EssayTask.class_id == class_id, EssayTask.title == title)
            .order_by(EssayTask.id)
            .first()
        )
        if existing is not None:
            task = existing
        else:
            from .rubrics import get_default_rubric

            default_rubric = get_default_rubric(db, user.school_id)
            klass = db.get(Klass, class_id)
            task = EssayTask(
                class_id=class_id,
                title=title,
                grade=item.grade or (klass.grade if klass is not None else ""),
                genre=item.genre,
                word_limit=item.word_limit,
                rubric_id=default_rubric.id if default_rubric is not None else None,
                created_by=user.id,
            )
            db.add(task)
            db.flush()
        task_map[item.client_id] = task.id

    for item in body.submissions:
        task_id = task_map.get(item.task_client_id, item.task_client_id)
        task = db.get(EssayTask, task_id)
        if task is None:
            task = get_accessible_task(item.task_client_id, db, user)
            task_id = task.id
        task = get_accessible_task(task_id, db, user)

        student_id: Optional[int] = None
        if item.student_client_id < 0 and item.student_client_id in student_map:
            student_id = student_map[item.student_client_id]
        elif item.student_client_id > 0:
            candidate = db.get(Student, item.student_client_id)
            if candidate is not None and candidate.class_id == task.class_id:
                student_id = candidate.id
        if student_id is None:
            students = db.query(Student).filter(Student.class_id == task.class_id).order_by(Student.id).all()
            existing_student = _match_student(students, item.student_no, item.student_name)
            if existing_student is None and item.student_name.strip():
                existing_student = Student(
                    class_id=task.class_id,
                    student_no=item.student_no.strip(),
                    name=item.student_name.strip(),
                )
                db.add(existing_student)
                db.flush()
            if existing_student is None:
                raise HTTPException(status_code=400, detail="本地提交缺少可匹配的学生信息")
            student_id = existing_student.id

        source_type = item.source_type if item.source_type in ALLOWED_SOURCES else "text"
        raw_text = item.raw_text.strip() if isinstance(item.raw_text, str) else item.raw_text
        ocr_text = item.ocr_text.strip() if isinstance(item.ocr_text, str) else item.ocr_text
        clean_text = item.clean_text.strip() if isinstance(item.clean_text, str) else item.clean_text
        if not clean_text:
            clean_text = (raw_text or ocr_text or "").strip() or None

        sub: Optional[Submission] = None
        local_overwrite = False
        if item.client_id > 0:
            sub = get_accessible_submission(item.client_id, db, user)
            if sub.task_id != task_id:
                sub.task_id = task_id
            sub.student_id = student_id
            delete_student_task_submissions(db, task_id, student_id, exclude_id=sub.id)
        else:
            matches = (
                db.query(Submission)
                .filter(Submission.task_id == task_id, Submission.student_id == student_id)
                .order_by(Submission.id.desc())
                .all()
            )
            if matches:
                sub = matches[0]
                local_overwrite = True
                for old in matches[1:]:
                    delete_submission_data(db, old, preserve_quota_history=True)

        if sub is None:
            sub = Submission(
                task_id=task_id,
                student_id=student_id,
                source_type=source_type,
                raw_text=raw_text,
                ocr_text=ocr_text,
                clean_text=clean_text,
                image_keys=[],
                status="pending",
            )
            db.add(sub)
            db.flush()
        else:
            sub.source_type = source_type
            sub.raw_text = raw_text
            sub.ocr_text = ocr_text
            sub.clean_text = clean_text
            if local_overwrite:
                clear_submission_images(sub)
                sub.image_keys = []

        existing_result = latest_result(sub.id, db)
        if local_overwrite and item.result is None and existing_result is not None:
            for old in db.query(Annotation).filter(Annotation.result_id == existing_result.id).all():
                db.delete(old)
            db.delete(existing_result)
            db.flush()
            existing_result = None
        prev_usage = dict(existing_result.token_usage or {}) if existing_result is not None else {}
        if item.result is not None:
            res = item.result
            if existing_result is None:
                version = max(1, res.version or 1)
                result = CorrectionResult(
                    submission_id=sub.id,
                    version=version,
                    ai_result={},
                    teacher_result=None,
                    model="",
                    prompt_version="",
                    token_usage={},
                )
                db.add(result)
                db.flush()
            else:
                result = existing_result
                if res.version is not None:
                    result.version = max(result.version, res.version)
            result.ai_result = _normalize_content(res.ai_result)
            if res.model:
                result.model = res.model[:64]
            if res.prompt_version:
                result.prompt_version = res.prompt_version[:32]
            if res.token_usage:
                incoming_counts = extract_token_counts(res.token_usage)
                prev_counts = extract_token_counts(prev_usage)
                billed_usage = dict(res.token_usage)
                if prev_usage.get("quota_charged") and incoming_counts == prev_counts:
                    # Retry of the same synced result: keep the original charge and do not bill twice.
                    billed_usage["quota_charged"] = True
                    billed_usage["cost_cny"] = prev_usage.get("cost_cny", billed_usage.get("cost_cny", 0.0))
                    if prev_usage.get("billed_to") is not None:
                        billed_usage["billed_to"] = prev_usage["billed_to"]
                else:
                    charge = record_usage(
                        db,
                        user.id,
                        res.token_usage,
                        source="local_sync",
                        model=res.model or result.model,
                        submission_id=sub.id,
                        result_id=result.id,
                    )
                    if charge["charged"]:
                        billed_usage["cost_cny"] = charge["cost_cny"]
                        billed_usage["quota_charged"] = True
                        billed_usage["billed_to"] = user.id
                result.token_usage = billed_usage
            for old in db.query(Annotation).filter(Annotation.result_id == result.id).all():
                db.delete(old)
            db.flush()
            if res.teacher_result is not None:
                teacher = _normalize_content(res.teacher_result)
                result.teacher_result = teacher
                result.final_score = teacher.get("total_score", res.final_score)
                result.reviewed_by = user.id
                result.reviewed_at = res.reviewed_at or utcnow()
                sub.status = "reviewed"
                default_source = "teacher"
            else:
                result.teacher_result = None
                result.final_score = None
                result.reviewed_by = None
                result.reviewed_at = None
                sub.status = "corrected"
                default_source = "ai"
            for ann in res.annotations:
                source = ann.source if ann.source in ("ai", "teacher") else default_source
                status = ann.status if ann.status in ("pending", "accepted", "edited", "rejected") else (
                    "accepted" if source == "teacher" else "pending"
                )
                db.add(
                    Annotation(
                        submission_id=sub.id,
                        result_id=result.id,
                        sentence_id=ann.sentence_id,
                        quote=ann.quote,
                        type=ann.type,
                        severity=ann.severity,
                        problem=ann.problem,
                        suggestion=ann.suggestion,
                        revised=ann.revised,
                        source=source,
                        status=status,
                    )
                )
        elif existing_result is None:
            status = item.status if item.status in ALLOWED_STATUSES else "pending"
            if status in ("corrected", "reviewed", "archived"):
                status = "ocr_done" if clean_text else "pending"
            sub.status = status
        elif item.client_id > 0 and item.status in ("pending", "ocr_done") and sub.status == "pending":
            sub.status = item.status

        db.flush()
        submission_mappings.append(
            SyncSubmissionMapping(
                client_id=item.client_id,
                server_id=sub.id,
                student_id=sub.student_id,
                image_count=len(sub.image_keys or []),
            )
        )

    log_audit(
        db,
        user,
        "local.sync",
        detail={
            "classes": len(body.classes),
            "students": len(body.students),
            "tasks": len(body.tasks),
            "submissions": len(body.submissions),
        },
    )
    db.commit()
    return SyncResponse(
        classes=[SyncMapping(client_id=k, server_id=v) for k, v in class_map.items() if k < 0],
        students=[SyncMapping(client_id=k, server_id=v) for k, v in student_map.items() if k < 0],
        tasks=[SyncMapping(client_id=k, server_id=v) for k, v in task_map.items() if k < 0],
        submissions=submission_mappings,
    )
