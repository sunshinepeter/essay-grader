import os
import uuid
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.responses import FileResponse
from sqlalchemy.orm import Session

from ..config import settings
from ..constants import DEFAULT_DIMENSIONS
from ..database import get_db
from ..deps import get_current_user
from ..models import (
    Annotation,
    CorrectionResult,
    EssayTask,
    Export,
    Klass,
    RubricTemplate,
    School,
    Student,
    Submission,
    User,
)
from ..schemas import ExportCreate, ExportOut
from ..services.audit import log_audit
from ..services.export import render_pdf_report, render_task_csv
from .corrections import latest_result
from .submissions import get_accessible_submission
from .tasks import get_accessible_task

router = APIRouter(prefix="/api/exports", tags=["exports"])


def _export_out(exp: Export) -> ExportOut:
    out = ExportOut.model_validate(exp)
    out.download_url = "/api/exports/{}/download".format(exp.id)
    return out


def _rubric_dimensions(db: Session, task: EssayTask) -> List[Dict[str, Any]]:
    rubric = db.get(RubricTemplate, task.rubric_id) if task.rubric_id else None
    if rubric is not None and rubric.dimensions:
        return rubric.dimensions
    return DEFAULT_DIMENSIONS


def _dim_name_map(db: Session, task: EssayTask) -> Dict[str, str]:
    return {d["key"]: d.get("name", d["key"]) for d in _rubric_dimensions(db, task)}


def _build_report_data(
    result: CorrectionResult, sub: Submission, task: EssayTask, student: Student, school: Optional[School], db: Session
) -> Dict[str, Any]:
    ai = result.ai_result or {}
    src = result.teacher_result or ai
    names = _dim_name_map(db, task)
    scores = src.get("scores") or {}
    dimensions = [
        {
            "key": k,
            "name": names.get(k, k),
            "score": v.get("score"),
            "max": v.get("max"),
            "comment": v.get("comment", ""),
        }
        for k, v in scores.items()
    ]
    anns = (
        db.query(Annotation)
        .filter(Annotation.submission_id == sub.id, Annotation.result_id == result.id)
        .order_by(Annotation.id)
        .all()
    )
    return {
        "school_name": school.name if school else "",
        "task_title": task.title,
        "student_name": student.name if student else "",
        "student_no": student.student_no if student else "",
        "reviewed": result.teacher_result is not None,
        "text": sub.clean_text or sub.raw_text or "",
        "annotations": [
            {
                "type": a.type,
                "severity": a.severity,
                "status": a.status,
                "source": a.source,
                "quote": a.quote,
                "problem": a.problem,
                "suggestion": a.suggestion,
                "revised": a.revised,
            }
            for a in anns
        ],
        "dimensions": dimensions,
        "total_score": src.get("total_score"),
        "total_max": src.get("total_max"),
        "summary": src.get("summary", ""),
        "strengths": src.get("strengths", []),
        "improvements": src.get("improvements", []),
        "next_steps": src.get("next_steps", ""),
    }


def _create_task_csv(task: EssayTask, db: Session) -> str:
    headers = ["学号", "姓名", "提交状态", "AI初评总分", "教师终评总分", "满分", "复核时间"]
    dim_names = _dim_name_map(db, task)
    for d in _rubric_dimensions(db, task):
        headers.append("维度-{}".format(d.get("name", d["key"])))

    students = (
        db.query(Student)
        .filter(Student.class_id == task.class_id)
        .order_by(Student.student_no, Student.id)
        .all()
    )
    subs = db.query(Submission).filter(Submission.task_id == task.id).all()
    sub_by_student: Dict[int, Submission] = {}
    for s in sorted(subs, key=lambda x: x.id):
        sub_by_student[s.student_id] = s

    rows = []
    for st in students:
        sub = sub_by_student.get(st.id)
        row: Dict[str, Any] = {
            "学号": st.student_no,
            "姓名": st.name,
            "提交状态": "未提交",
            "AI初评总分": "",
            "教师终评总分": "",
            "满分": "",
            "复核时间": "",
        }
        if sub is not None:
            row["提交状态"] = sub.status
            result = latest_result(sub.id, db)
            if result is not None:
                ai = result.ai_result or {}
                row["AI初评总分"] = ai.get("total_score", "")
                src = result.teacher_result or ai
                row["教师终评总分"] = src.get("total_score", "")
                row["满分"] = src.get("total_max", "")
                if result.reviewed_at:
                    row["复核时间"] = result.reviewed_at.strftime("%Y-%m-%d %H:%M")
                for k, v in (src.get("scores") or {}).items():
                    row["维度-{}".format(dim_names.get(k, k))] = v.get("score", "")
        rows.append(row)

    out_dir = os.path.join(settings.storage_dir, "exports")
    os.makedirs(out_dir, exist_ok=True)
    filename = "task_{}_{}.csv".format(task.id, uuid.uuid4().hex[:8])
    render_task_csv(rows, headers, os.path.join(out_dir, filename))
    return os.path.join("exports", filename)


@router.post("", response_model=ExportOut, status_code=status.HTTP_201_CREATED)
def create_export(body: ExportCreate, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    if body.export_type == "pdf":
        if body.submission_id is None:
            raise HTTPException(status_code=422, detail="PDF 导出需要指定 submission_id")
        sub = get_accessible_submission(body.submission_id, db, user)
        result = latest_result(sub.id, db)
        if result is None:
            raise HTTPException(status_code=409, detail="该作文还没有批改结果")
        task = db.get(EssayTask, sub.task_id)
        student = db.get(Student, sub.student_id)
        school = db.get(School, user.school_id)
        data = _build_report_data(result, sub, task, student, school, db)
        out_dir = os.path.join(settings.storage_dir, "exports")
        os.makedirs(out_dir, exist_ok=True)
        filename = "report_submission_{}_{}.pdf".format(sub.id, uuid.uuid4().hex[:8])
        render_pdf_report(data, os.path.join(out_dir, filename))
        exp = Export(
            school_id=user.school_id,
            export_type="pdf",
            submission_id=sub.id,
            file_key=os.path.join("exports", filename),
            created_by=user.id,
        )
    elif body.export_type == "csv":
        if body.task_id is None:
            raise HTTPException(status_code=422, detail="CSV 导出需要指定 task_id")
        task = get_accessible_task(body.task_id, db, user)
        file_key = _create_task_csv(task, db)
        exp = Export(
            school_id=user.school_id,
            export_type="csv",
            task_id=task.id,
            file_key=file_key,
            created_by=user.id,
        )
    else:
        raise HTTPException(status_code=422, detail="export_type 仅支持 pdf 或 csv")
    db.add(exp)
    log_audit(db, user, "export.create", target=body.export_type)
    db.commit()
    db.refresh(exp)
    return _export_out(exp)


@router.get("", response_model=List[ExportOut])
def list_exports(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    rows = (
        db.query(Export)
        .filter(Export.school_id == user.school_id)
        .order_by(Export.id.desc())
        .limit(50)
        .all()
    )
    return [_export_out(e) for e in rows]


@router.get("/{export_id}/download")
def download_export(export_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    exp = db.get(Export, export_id)
    if exp is None or exp.school_id != user.school_id:
        raise HTTPException(status_code=404, detail="Export not found")
    path = os.path.join(settings.storage_dir, exp.file_key)
    if not os.path.exists(path):
        raise HTTPException(status_code=404, detail="导出文件不存在或已被清理")
    if exp.export_type == "pdf":
        media_type = "application/pdf"
    else:
        media_type = "text/csv; charset=utf-8"
    return FileResponse(path, media_type=media_type, filename=os.path.basename(path))
