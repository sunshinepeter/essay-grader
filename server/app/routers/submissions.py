import json
import os
import re
import shutil
import uuid
from typing import Dict, List, Optional

from fastapi import APIRouter, Depends, File, Form, HTTPException, UploadFile, status
from fastapi.responses import FileResponse
from sqlalchemy.orm import Session

from ..ai.providers import get_ocr_provider
from ..config import settings
from ..database import get_db
from ..deps import get_current_user
from ..models import EssayTask, Student, Submission, User
from ..schemas import BatchSubmissionItem, BatchSubmissionResult, SubmissionCreate, SubmissionOut, SubmissionUpdate
from ..services.audit import log_audit
from ..services.cleanup import delete_submission_data
from ..services.student_match import match_student_by_name
from .tasks import get_accessible_task

router = APIRouter(prefix="/api", tags=["submissions"])

ALLOWED_IMAGE_EXTS = (".jpg", ".jpeg", ".png", ".webp")
MAX_BATCH_FILES = 30


def get_accessible_submission(submission_id: int, db: Session, user: User) -> Submission:
    sub = db.get(Submission, submission_id)
    if sub is None:
        raise HTTPException(status_code=404, detail="Submission not found")
    task = db.get(EssayTask, sub.task_id)
    if task is None:
        raise HTTPException(status_code=404, detail="Task not found")
    get_accessible_task(task.id, db, user)
    return sub


def submission_out(sub: Submission, student: Optional[Student] = None) -> SubmissionOut:
    out = SubmissionOut.model_validate(sub)
    if student is not None:
        out.student_name = student.name
        out.student_no = student.student_no
    return out


def delete_student_task_submissions(
    db: Session, task_id: int, student_id: int, exclude_id: Optional[int] = None
) -> int:
    query = db.query(Submission).filter(
        Submission.task_id == task_id, Submission.student_id == student_id
    )
    if exclude_id is not None:
        query = query.filter(Submission.id != exclude_id)
    existing = query.all()
    for old in existing:
        delete_submission_data(db, old, preserve_quota_history=True)
    if existing:
        db.flush()
    return len(existing)


@router.post("/submissions", response_model=SubmissionOut, status_code=status.HTTP_201_CREATED)
def create_submission(
    body: SubmissionCreate, user: User = Depends(get_current_user), db: Session = Depends(get_db)
):
    task = get_accessible_task(body.task_id, db, user)
    student = db.get(Student, body.student_id)
    if student is None or student.class_id != task.class_id:
        raise HTTPException(status_code=404, detail="Student not found in this task's class")
    text = (body.text or "").strip()
    if not text:
        raise HTTPException(status_code=422, detail="作文文本不能为空")
    sub = Submission(
        task_id=task.id,
        student_id=student.id,
        source_type="text",
        raw_text=text,
        clean_text=text,
        image_keys=[],
        status="pending",
    )
    db.add(sub)
    db.flush()
    replaced = delete_student_task_submissions(db, task.id, student.id, exclude_id=sub.id)
    log_audit(
        db, user, "submission.create", target="task:{}".format(task.id), detail={"replaced": replaced}
    )
    db.commit()
    db.refresh(sub)
    return submission_out(sub, student)


@router.get("/submissions/{submission_id}", response_model=SubmissionOut)
def get_submission(submission_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    sub = get_accessible_submission(submission_id, db, user)
    return submission_out(sub, db.get(Student, sub.student_id))


@router.patch("/submissions/{submission_id}", response_model=SubmissionOut)
def update_submission_text(
    submission_id: int,
    body: SubmissionUpdate,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    sub = get_accessible_submission(submission_id, db, user)
    text = (body.text or "").strip()
    if not text:
        raise HTTPException(status_code=422, detail="作文文本不能为空")
    sub.clean_text = text
    if sub.source_type == "image":
        sub.ocr_text = text
    elif sub.source_type == "text":
        sub.raw_text = text
    else:
        sub.raw_text = text
        if sub.ocr_text is not None:
            sub.ocr_text = text
    if sub.status == "pending":
        sub.status = "ocr_done"
    log_audit(db, user, "submission.update_text", target="submission:{}".format(sub.id))
    db.commit()
    db.refresh(sub)
    return submission_out(sub, db.get(Student, sub.student_id))


@router.get("/submissions/{submission_id}/images/{image_index}")
def get_submission_image(
    submission_id: int, image_index: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)
):
    sub = get_accessible_submission(submission_id, db, user)
    keys = list(sub.image_keys or [])
    if image_index < 0 or image_index >= len(keys):
        raise HTTPException(status_code=404, detail="图片不存在")
    path = os.path.join(settings.storage_dir, keys[image_index])
    if not os.path.exists(path):
        raise HTTPException(status_code=404, detail="图片文件不存在")
    ext = os.path.splitext(path)[1].lower()
    media_type = {".png": "image/png", ".webp": "image/webp"}.get(ext, "image/jpeg")
    return FileResponse(path, media_type=media_type)


@router.delete("/submissions/{submission_id}")
def delete_submission(submission_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    sub = get_accessible_submission(submission_id, db, user)
    delete_submission_data(db, sub)
    log_audit(db, user, "submission.delete", target="submission:{}".format(submission_id))
    db.commit()
    return {"deleted": True, "submission_id": submission_id}


@router.get("/tasks/{task_id}/submissions", response_model=List[SubmissionOut])
def list_task_submissions(task_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    task = get_accessible_task(task_id, db, user)
    subs = db.query(Submission).filter(Submission.task_id == task.id).order_by(Submission.id).all()
    students = {s.id: s for s in db.query(Student).filter(Student.class_id == task.class_id).all()}
    return [submission_out(s, students.get(s.student_id)) for s in subs]


@router.post("/submissions/{submission_id}/images", response_model=SubmissionOut)
async def upload_image(
    submission_id: int,
    file: UploadFile = File(...),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    sub = get_accessible_submission(submission_id, db, user)
    data = await file.read()
    if not data:
        raise HTTPException(status_code=422, detail="图片为空")
    if len(data) > settings.max_upload_mb * 1024 * 1024:
        raise HTTPException(status_code=413, detail="图片超过大小限制（{}MB）".format(settings.max_upload_mb))
    ext = os.path.splitext(file.filename or "")[1].lower() or ".jpg"
    if ext not in ALLOWED_IMAGE_EXTS:
        raise HTTPException(status_code=422, detail="仅支持 jpg/png/webp 图片")
    rel_key = "submissions/{}/img_{}{}".format(sub.id, uuid.uuid4().hex[:8], ext)
    abs_path = os.path.join(settings.storage_dir, rel_key)
    os.makedirs(os.path.dirname(abs_path), exist_ok=True)
    with open(abs_path, "wb") as f:
        f.write(data)
    keys = list(sub.image_keys or [])
    keys.append(rel_key)
    sub.image_keys = keys
    sub.source_type = "both" if sub.raw_text else "image"
    log_audit(db, user, "submission.upload_image", target="submission:{}".format(sub.id))
    db.commit()
    db.refresh(sub)
    return submission_out(sub, db.get(Student, sub.student_id))


@router.post("/tasks/{task_id}/submissions/batch", response_model=BatchSubmissionResult)
async def batch_upload_submissions(
    task_id: int,
    files: List[UploadFile] = File(...),
    local_texts: Optional[str] = Form(None),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    task = get_accessible_task(task_id, db, user)
    if not files:
        raise HTTPException(status_code=422, detail="请至少选择一张照片")
    if len(files) > MAX_BATCH_FILES:
        raise HTTPException(status_code=422, detail="一次最多上传 {} 张照片".format(MAX_BATCH_FILES))

    local_text_list: Optional[List[str]] = None
    if local_texts is not None:
        try:
            parsed = json.loads(local_texts) if local_texts.strip() else []
            local_text_list = [str(t or "") for t in parsed] if isinstance(parsed, list) else []
        except (TypeError, ValueError):
            local_text_list = []

    students = db.query(Student).filter(Student.class_id == task.class_id).order_by(Student.id).all()
    ocr = get_ocr_provider()
    result = BatchSubmissionResult(total=len(files))
    batch_submissions: Dict[int, Submission] = {}

    for idx, upload in enumerate(files, start=1):
        original = os.path.basename(upload.filename or "") or "photo-{}.jpg".format(idx)
        item = BatchSubmissionItem(filename=original)
        data = await upload.read()
        ext = os.path.splitext(original)[1].lower() or ".jpg"
        if not data:
            item.status = "error"
            item.reason = "图片为空"
            result.unmatched += 1
            result.items.append(item)
            continue
        if len(data) > settings.max_upload_mb * 1024 * 1024:
            item.status = "error"
            item.reason = "图片超过大小限制（{}MB）".format(settings.max_upload_mb)
            result.unmatched += 1
            result.items.append(item)
            continue
        if ext not in ALLOWED_IMAGE_EXTS:
            item.status = "error"
            item.reason = "仅支持 jpg/png/webp 图片"
            result.unmatched += 1
            result.items.append(item)
            continue

        tmp_dir = os.path.join(settings.storage_dir, "tmp", "batch_{}".format(uuid.uuid4().hex))
        safe_base = re.sub(r"[^\w.\u4e00-\u9fff-]", "_", os.path.splitext(original)[0]) or "photo"
        tmp_path = os.path.join(tmp_dir, safe_base + ext)
        os.makedirs(tmp_dir, exist_ok=True)
        with open(tmp_path, "wb") as f:
            f.write(data)
        try:
            if local_text_list is not None:
                text = (local_text_list[idx - 1] if idx - 1 < len(local_text_list) else "").strip()
            else:
                text = (ocr.recognize([tmp_path]) or "").strip()
        except Exception as exc:
            shutil.rmtree(tmp_dir, ignore_errors=True)
            item.status = "error"
            item.reason = "OCR 识别失败：{}".format(exc)
            result.unmatched += 1
            result.items.append(item)
            continue

        if not text:
            shutil.rmtree(tmp_dir, ignore_errors=True)
            item.status = "unmatched"
            item.reason = "本地未识别到文字，请重拍清晰照片或手动录入" if local_text_list is not None else "OCR 未识别到文字"
            result.unmatched += 1
            result.items.append(item)
            continue

        match = match_student_by_name(text, students, original)
        student = match.student
        if student is None:
            shutil.rmtree(tmp_dir, ignore_errors=True)
            item.status = "unmatched"
            item.detected_name = match.detected_name
            item.reason = match.reason or "未匹配到学生，请手动选择学生后单独上传"
            result.unmatched += 1
            result.items.append(item)
            continue

        sub = batch_submissions.get(student.id)
        if sub is None:
            sub = Submission(
                task_id=task.id,
                student_id=student.id,
                source_type="image",
                raw_text=None,
                ocr_text=None,
                clean_text=None,
                image_keys=[],
                status="ocr_done",
            )
            db.add(sub)
            db.flush()
            replaced = delete_student_task_submissions(db, task.id, student.id, exclude_id=sub.id)
            batch_submissions[student.id] = sub
            item.status = "replaced" if replaced else "created"
            result.created += 1
            if replaced:
                result.replaced += 1
        else:
            item.status = "appended"

        rel_key = "submissions/{}/img_{}{}".format(sub.id, uuid.uuid4().hex[:8], ext)
        abs_path = os.path.join(settings.storage_dir, rel_key)
        os.makedirs(os.path.dirname(abs_path), exist_ok=True)
        os.replace(tmp_path, abs_path)
        shutil.rmtree(tmp_dir, ignore_errors=True)

        sub.image_keys = list(sub.image_keys or []) + [rel_key]
        merged = "{}\n\n{}".format(sub.ocr_text, text) if sub.ocr_text else text
        sub.ocr_text = merged.strip()
        sub.clean_text = sub.ocr_text
        db.flush()

        item.detected_name = match.detected_name or student.name
        item.student_id = student.id
        item.student_name = student.name
        item.student_no = student.student_no
        item.submission = submission_out(sub, student)
        result.matched += 1
        result.items.append(item)

    if result.created:
        log_audit(
            db,
            user,
            "submission.batch_upload",
            target="task:{}".format(task.id),
            detail={
                "created": result.created,
                "replaced": result.replaced,
                "matched": result.matched,
                "unmatched": result.unmatched,
            },
        )
    db.commit()
    return result


@router.post("/submissions/{submission_id}/ocr", response_model=SubmissionOut)
def run_ocr(submission_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    sub = get_accessible_submission(submission_id, db, user)
    if not sub.image_keys:
        raise HTTPException(status_code=400, detail="请先上传手写图片")
    paths = [os.path.join(settings.storage_dir, k) for k in sub.image_keys]
    text = get_ocr_provider().recognize(paths)
    sub.ocr_text = text
    sub.clean_text = text
    if sub.status == "pending":
        sub.status = "ocr_done"
    log_audit(db, user, "submission.ocr", target="submission:{}".format(sub.id))
    db.commit()
    db.refresh(sub)
    return submission_out(sub, db.get(Student, sub.student_id))
