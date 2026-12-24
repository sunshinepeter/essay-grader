import os
import re
import time
from datetime import datetime
from typing import Any, Dict, List, Optional

import httpx
from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy.orm import Session

from ..config import settings
from ..database import get_db
from ..deps import require_admin
from ..models import (
    Annotation,
    AuditLog,
    CorrectionJob,
    CorrectionResult,
    EssayTask,
    Export,
    Klass,
    QuotaUsage,
    RubricTemplate,
    School,
    Student,
    Submission,
    SystemSetting,
    User,
    UserQuota,
)
from ..schemas import (
    AdminAuditOut,
    AdminClassDetail,
    AdminClassOut,
    AdminDataClearIn,
    AdminExportOut,
    AdminLlmConfigOut,
    AdminLlmConfigUpdate,
    AdminQuotaConfigOut,
    AdminQuotaConfigUpdate,
    AdminQuotaUsageOut,
    AdminRubricOut,
    AdminServerConfigOut,
    AdminServerConfigUpdate,
    AdminSubmissionOut,
    AdminTaskOut,
    AdminUserOut,
    AdminUserQuotaUpdate,
    AdminUserUpdate,
    StudentOut,
    UserCreate,
)
from ..security import hash_password
from ..services.audit import log_audit
from ..services.cleanup import (
    clear_all_exports,
    clear_storage_tmp,
    delete_class_data,
    delete_export_data,
    delete_rubric_data,
    delete_student_data,
    delete_submission_data,
    delete_task_data,
    delete_user_data,
)
from ..services.quota import (
    get_quota_config,
    reset_user_usage,
    set_user_quota,
    status_for_user,
)
from ..services.system_config import (
    LLM_KEYS,
    QUOTA_KEYS,
    SERVER_KEYS,
    get_value,
    set_values,
)

router = APIRouter(prefix="/api/admin", tags=["admin"])

APP_VERSION = "0.4.0"
LLM_PROVIDERS = ("mock", "openai", "openai_compatible")
OCR_PROVIDERS = ("mock", "openai_vision", "vision")
USER_ROLES = ("admin", "teacher")
USER_STATUSES = ("active", "pending", "disabled", "rejected")


def _mask_secret(value: Optional[str]) -> str:
    if not value:
        return ""
    if len(value) <= 8:
        return "****"
    return "{}****{}".format(value[:3], value[-4:])


def _mask_database_url(url: str) -> str:
    return re.sub(r"://([^:/@]+):([^@]+)@", r"://\1:***@", url)


def _storage_stats() -> Dict[str, int]:
    total_bytes = 0
    total_files = 0
    root = settings.storage_dir
    if os.path.isdir(root):
        for dirpath, _dirnames, filenames in os.walk(root):
            for filename in filenames:
                path = os.path.join(dirpath, filename)
                try:
                    total_bytes += os.path.getsize(path)
                    total_files += 1
                except OSError:
                    pass
    return {"storage_bytes": total_bytes, "storage_files": total_files}


def _upload_tunnel_url() -> Optional[str]:
    url = ""
    try:
        with open("/tmp/essaygrader-upload-url", "r") as f:
            url = f.read().strip()
    except OSError:
        url = ""
    if not re.match(r"^https://[a-z0-9-]+\.(run\.pinggy-free\.link|free\.pinggy\.net|pinggy\.link)$", url):
        return None
    return url


def _latest_update(db: Session, keys) -> Optional[datetime]:
    rows = db.query(SystemSetting).filter(SystemSetting.key.in_(keys)).all()
    dates = [r.updated_at for r in rows if r.updated_at is not None]
    return max(dates) if dates else None


def _user_out(user: User, db: Session) -> AdminUserOut:
    school = db.get(School, user.school_id)
    quota = status_for_user(db, user)
    return AdminUserOut(
        id=user.id,
        school_id=user.school_id,
        school_name=school.name if school else "",
        role=user.role,
        name=user.name,
        login=user.login,
        status=user.status,
        created_at=user.created_at,
        class_count=db.query(Klass).filter(Klass.teacher_id == user.id).count(),
        quota_cny=quota["custom_quota_cny"],
        effective_quota_cny=quota["quota_cny"],
        used_cny=quota["used_cny"],
        remaining_cny=quota["remaining_cny"],
    )


def _class_out(klass: Klass, db: Session) -> AdminClassOut:
    school = db.get(School, klass.school_id)
    teacher = db.get(User, klass.teacher_id)
    task_ids = [row[0] for row in db.query(EssayTask.id).filter(EssayTask.class_id == klass.id).all()]
    submission_count = (
        db.query(Submission).filter(Submission.task_id.in_(task_ids)).count() if task_ids else 0
    )
    return AdminClassOut(
        id=klass.id,
        school_id=klass.school_id,
        school_name=school.name if school else "",
        name=klass.name,
        grade=klass.grade,
        teacher_id=klass.teacher_id,
        teacher_name=teacher.name if teacher else "",
        student_count=db.query(Student).filter(Student.class_id == klass.id).count(),
        task_count=len(task_ids),
        submission_count=submission_count,
        created_at=klass.created_at,
    )


def _task_out(task: EssayTask, db: Session) -> AdminTaskOut:
    klass = db.get(Klass, task.class_id)
    school = db.get(School, klass.school_id) if klass else None
    teacher = db.get(User, task.created_by)
    subs = db.query(Submission).filter(Submission.task_id == task.id).all()
    return AdminTaskOut(
        id=task.id,
        class_id=task.class_id,
        class_name=klass.name if klass else "",
        school_id=klass.school_id if klass else 0,
        school_name=school.name if school else "",
        title=task.title,
        grade=task.grade,
        genre=task.genre,
        word_limit=task.word_limit,
        created_by=task.created_by,
        teacher_name=teacher.name if teacher else "",
        submission_count=len(subs),
        reviewed_count=sum(1 for s in subs if s.status in ("reviewed", "archived")),
        created_at=task.created_at,
    )


def _submission_out(sub: Submission, db: Session) -> AdminSubmissionOut:
    task = db.get(EssayTask, sub.task_id)
    klass = db.get(Klass, task.class_id) if task else None
    school = db.get(School, klass.school_id) if klass else None
    student = db.get(Student, sub.student_id)
    return AdminSubmissionOut(
        id=sub.id,
        task_id=sub.task_id,
        task_title=task.title if task else "",
        class_id=klass.id if klass else 0,
        class_name=klass.name if klass else "",
        school_name=school.name if school else "",
        student_id=sub.student_id,
        student_name=student.name if student else "",
        source_type=sub.source_type,
        status=sub.status,
        created_at=sub.created_at,
        updated_at=sub.updated_at,
    )


def _audit_out(log: AuditLog, db: Session) -> AdminAuditOut:
    user = db.get(User, log.user_id) if log.user_id else None
    return AdminAuditOut(
        id=log.id,
        user_id=log.user_id,
        user_name=user.name if user else "系统/已删除用户",
        action=log.action,
        target=log.target,
        detail=log.detail or {},
        created_at=log.created_at,
    )


# ---------------------------------------------------------------------------
# Users, approvals and permissions
# ---------------------------------------------------------------------------


@router.get("/users", response_model=List[AdminUserOut])
def list_users(
    status_filter: Optional[str] = Query(default=None, alias="status"),
    role: Optional[str] = None,
    school_id: Optional[int] = None,
    q: Optional[str] = None,
    admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    query = db.query(User)
    if status_filter:
        query = query.filter(User.status == status_filter)
    if role:
        query = query.filter(User.role == role)
    if school_id is not None:
        query = query.filter(User.school_id == school_id)
    if q and q.strip():
        like = "%{}%".format(q.strip())
        query = query.filter((User.name.like(like)) | (User.login.like(like)))
    return [_user_out(u, db) for u in query.order_by(User.id).all()]


@router.post("/users", response_model=AdminUserOut, status_code=status.HTTP_201_CREATED)
def create_user(body: UserCreate, admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    if body.role not in USER_ROLES:
        raise HTTPException(status_code=422, detail="role must be admin or teacher")
    if db.query(User).filter(User.login == body.login).first() is not None:
        raise HTTPException(status_code=409, detail="login already exists")
    user = User(
        school_id=admin.school_id,
        role=body.role,
        name=body.name,
        login=body.login,
        password_hash=hash_password(body.password),
        status="active",
    )
    db.add(user)
    log_audit(db, admin, "admin.create_user", target="user:{}".format(body.login))
    db.commit()
    db.refresh(user)
    return _user_out(user, db)


@router.patch("/users/{user_id}", response_model=AdminUserOut)
def update_user(
    user_id: int,
    body: AdminUserUpdate,
    admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(status_code=404, detail="用户不存在")
    if body.role is not None and body.role not in USER_ROLES:
        raise HTTPException(status_code=422, detail="角色仅支持 admin 或 teacher")
    if body.status is not None and body.status not in USER_STATUSES:
        raise HTTPException(status_code=422, detail="状态仅支持 active / pending / disabled / rejected")
    if user.id == admin.id:
        if body.role is not None and body.role != user.role:
            raise HTTPException(status_code=400, detail="不能修改当前登录管理员的角色")
        if body.status is not None and body.status != user.status:
            raise HTTPException(status_code=400, detail="不能停用或删除当前登录管理员")
        if body.password is not None:
            raise HTTPException(status_code=400, detail="请在个人设置中修改自己的密码")
    old_role = user.role
    old_status = user.status
    old_quota_row = db.get(UserQuota, user.id)
    old_quota = old_quota_row.quota_cny if old_quota_row is not None else None
    if body.name is not None:
        user.name = body.name.strip()
    if body.role is not None:
        user.role = body.role
    if body.status is not None:
        user.status = body.status
    if body.password is not None:
        user.password_hash = hash_password(body.password)
    detail: Dict[str, Any] = {}
    if body.role is not None and body.role != old_role:
        detail["role"] = {"from": old_role, "to": body.role}
    if body.status is not None and body.status != old_status:
        detail["status"] = {"from": old_status, "to": body.status}
    if body.password is not None:
        detail["password_reset"] = True
    if body.use_default_quota or "quota_cny" in body.model_fields_set:
        new_quota = None if body.use_default_quota else body.quota_cny
        set_user_quota(db, user.id, new_quota)
        if old_quota != new_quota:
            detail["quota_cny"] = {"from": old_quota, "to": new_quota}
    action = "admin.approve_user" if old_status == "pending" and user.status == "active" else "admin.update_user"
    log_audit(db, admin, action, target="user:{}".format(user.id), detail=detail)
    db.commit()
    db.refresh(user)
    return _user_out(user, db)


@router.delete("/users/{user_id}")
def delete_user(user_id: int, admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(status_code=404, detail="用户不存在")
    if user.id == admin.id:
        raise HTTPException(status_code=400, detail="不能删除当前登录管理员")
    login_name = user.login
    delete_user_data(db, user, admin)
    log_audit(db, admin, "admin.delete_user", target="user:{}".format(login_name))
    db.commit()
    return {"deleted": True, "user_id": user_id}


@router.put("/users/{user_id}/quota", response_model=AdminUserOut)
def update_user_quota(
    user_id: int,
    body: AdminUserQuotaUpdate,
    admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(status_code=404, detail="用户不存在")
    if "quota_cny" in body.model_fields_set:
        row = db.get(UserQuota, user.id)
        old_quota = row.quota_cny if row is not None else None
        try:
            set_user_quota(db, user.id, body.quota_cny)
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=str(exc))
        log_audit(
            db,
            admin,
            "admin.update_user_quota",
            target="user:{}".format(user.id),
            detail={"quota_cny": {"from": old_quota, "to": body.quota_cny}},
        )
    if body.reset_used:
        row = db.get(UserQuota, user.id)
        old_used = float(row.used_cny or 0) if row is not None else 0.0
        reset_user_usage(db, user.id)
        log_audit(
            db,
            admin,
            "admin.reset_user_quota_usage",
            target="user:{}".format(user.id),
            detail={"used_cny": {"from": old_used, "to": 0.0}},
        )
    db.commit()
    db.refresh(user)
    return _user_out(user, db)


# ---------------------------------------------------------------------------
# Overview
# ---------------------------------------------------------------------------


@router.get("/overview")
def overview(admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    storage = _storage_stats()
    recent = db.query(AuditLog).order_by(AuditLog.id.desc()).limit(12).all()
    return {
        "counts": {
            "schools": db.query(School).count(),
            "users": db.query(User).count(),
            "active_users": db.query(User).filter(User.status == "active").count(),
            "pending_users": db.query(User).filter(User.status == "pending").count(),
            "admins": db.query(User).filter(User.role == "admin", User.status == "active").count(),
            "classes": db.query(Klass).count(),
            "students": db.query(Student).count(),
            "tasks": db.query(EssayTask).count(),
            "submissions": db.query(Submission).count(),
            "results": db.query(CorrectionResult).count(),
            "annotations": db.query(Annotation).count(),
            "jobs": db.query(CorrectionJob).count(),
            "exports": db.query(Export).count(),
            "rubrics": db.query(RubricTemplate).count(),
            "audit_logs": db.query(AuditLog).count(),
            "quota_usages": db.query(QuotaUsage).count(),
        },
        "storage": storage,
        "recent_audit": [a.model_dump(mode="json") for a in [_audit_out(log, db) for log in recent]],
        "health": {
            "status": "ok",
            "app": settings.app_name,
            "llm_provider": settings.llm_provider,
            "llm_model": settings.llm_model,
            "ocr_provider": settings.ocr_provider,
            "version": APP_VERSION,
        },
    }


# ---------------------------------------------------------------------------
# Classes / tasks / submissions / rubrics / exports / audit
# ---------------------------------------------------------------------------


@router.get("/classes", response_model=List[AdminClassOut])
def admin_list_classes(
    school_id: Optional[int] = None,
    q: Optional[str] = None,
    admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    query = db.query(Klass)
    if school_id is not None:
        query = query.filter(Klass.school_id == school_id)
    if q and q.strip():
        like = "%{}%".format(q.strip())
        query = query.filter((Klass.name.like(like)) | (Klass.grade.like(like)))
    return [_class_out(k, db) for k in query.order_by(Klass.id.desc()).all()]


@router.get("/classes/{class_id}", response_model=AdminClassDetail)
def admin_class_detail(class_id: int, admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    klass = db.get(Klass, class_id)
    if klass is None:
        raise HTTPException(status_code=404, detail="班级不存在")
    students = (
        db.query(Student)
        .filter(Student.class_id == class_id)
        .order_by(Student.student_no, Student.id)
        .all()
    )
    tasks = (
        db.query(EssayTask)
        .filter(EssayTask.class_id == class_id)
        .order_by(EssayTask.id.desc())
        .all()
    )
    return AdminClassDetail(
        klass=_class_out(klass, db),
        students=[StudentOut.model_validate(s) for s in students],
        tasks=[_task_out(t, db) for t in tasks],
    )


@router.delete("/classes/{class_id}")
def admin_delete_class(class_id: int, admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    klass = db.get(Klass, class_id)
    if klass is None:
        raise HTTPException(status_code=404, detail="班级不存在")
    name = klass.name
    class_id_value = klass.id
    delete_class_data(db, klass)
    log_audit(db, admin, "admin.delete_class", target="class:{}".format(class_id_value), detail={"name": name})
    db.commit()
    return {"deleted": True, "class_id": class_id}


@router.delete("/students/{student_id}")
def admin_delete_student(student_id: int, admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    student = db.get(Student, student_id)
    if student is None:
        raise HTTPException(status_code=404, detail="学生不存在")
    name = student.name
    class_id = student.class_id
    delete_student_data(db, student)
    log_audit(db, admin, "admin.delete_student", target="student:{}".format(student_id), detail={"name": name, "class_id": class_id})
    db.commit()
    return {"deleted": True, "student_id": student_id}


@router.get("/tasks", response_model=List[AdminTaskOut])
def admin_list_tasks(
    class_id: Optional[int] = None,
    school_id: Optional[int] = None,
    q: Optional[str] = None,
    admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    query = db.query(EssayTask)
    if class_id is not None:
        query = query.filter(EssayTask.class_id == class_id)
    if school_id is not None:
        class_ids = [row[0] for row in db.query(Klass.id).filter(Klass.school_id == school_id).all()]
        if not class_ids:
            return []
        query = query.filter(EssayTask.class_id.in_(class_ids))
    if q and q.strip():
        query = query.filter(EssayTask.title.like("%{}%".format(q.strip())))
    return [_task_out(t, db) for t in query.order_by(EssayTask.id.desc()).all()]


@router.delete("/tasks/{task_id}")
def admin_delete_task(task_id: int, admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    task = db.get(EssayTask, task_id)
    if task is None:
        raise HTTPException(status_code=404, detail="任务不存在")
    title = task.title
    delete_task_data(db, task)
    log_audit(db, admin, "admin.delete_task", target="task:{}".format(task_id), detail={"title": title})
    db.commit()
    return {"deleted": True, "task_id": task_id}


@router.get("/submissions", response_model=List[AdminSubmissionOut])
def admin_list_submissions(
    task_id: Optional[int] = None,
    class_id: Optional[int] = None,
    status_filter: Optional[str] = Query(default=None, alias="status"),
    q: Optional[str] = None,
    admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    query = db.query(Submission)
    if task_id is not None:
        query = query.filter(Submission.task_id == task_id)
    if class_id is not None:
        task_ids = [row[0] for row in db.query(EssayTask.id).filter(EssayTask.class_id == class_id).all()]
        if not task_ids:
            return []
        query = query.filter(Submission.task_id.in_(task_ids))
    if status_filter:
        query = query.filter(Submission.status == status_filter)
    subs = query.order_by(Submission.id.desc()).limit(500).all()
    out = [_submission_out(s, db) for s in subs]
    if q and q.strip():
        needle = q.strip().lower()
        out = [s for s in out if needle in s.student_name.lower() or needle in s.task_title.lower()]
    return out


@router.delete("/submissions/{submission_id}")
def admin_delete_submission(
    submission_id: int, admin: User = Depends(require_admin), db: Session = Depends(get_db)
):
    sub = db.get(Submission, submission_id)
    if sub is None:
        raise HTTPException(status_code=404, detail="提交不存在")
    delete_submission_data(db, sub)
    log_audit(db, admin, "admin.delete_submission", target="submission:{}".format(submission_id))
    db.commit()
    return {"deleted": True, "submission_id": submission_id}


@router.get("/rubrics", response_model=List[AdminRubricOut])
def admin_list_rubrics(admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    out: List[AdminRubricOut] = []
    for r in db.query(RubricTemplate).order_by(RubricTemplate.id.desc()).all():
        school = db.get(School, r.school_id) if r.school_id else None
        out.append(
            AdminRubricOut(
                id=r.id,
                school_id=r.school_id,
                school_name=school.name if school else "全局",
                name=r.name,
                grade=r.grade,
                genre=r.genre,
                dimension_count=len(r.dimensions or []),
                is_default=bool(r.is_default),
                created_at=r.created_at,
            )
        )
    return out


@router.delete("/rubrics/{rubric_id}")
def admin_delete_rubric(rubric_id: int, admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    rubric = db.get(RubricTemplate, rubric_id)
    if rubric is None:
        raise HTTPException(status_code=404, detail="评分模板不存在")
    name = rubric.name
    delete_rubric_data(db, rubric)
    log_audit(db, admin, "admin.delete_rubric", target="rubric:{}".format(rubric_id), detail={"name": name})
    db.commit()
    return {"deleted": True, "rubric_id": rubric_id}


@router.get("/exports", response_model=List[AdminExportOut])
def admin_list_exports(admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    out: List[AdminExportOut] = []
    for exp in db.query(Export).order_by(Export.id.desc()).all():
        school = db.get(School, exp.school_id)
        creator = db.get(User, exp.created_by)
        out.append(
            AdminExportOut(
                id=exp.id,
                school_id=exp.school_id,
                school_name=school.name if school else "",
                export_type=exp.export_type,
                submission_id=exp.submission_id,
                task_id=exp.task_id,
                created_by=exp.created_by,
                created_by_name=creator.name if creator else "",
                file_key=exp.file_key,
                file_exists=os.path.exists(os.path.join(settings.storage_dir, exp.file_key)),
                created_at=exp.created_at,
            )
        )
    return out


@router.delete("/exports/{export_id}")
def admin_delete_export(export_id: int, admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    exp = db.get(Export, export_id)
    if exp is None:
        raise HTTPException(status_code=404, detail="导出记录不存在")
    delete_export_data(db, exp)
    log_audit(db, admin, "admin.delete_export", target="export:{}".format(export_id))
    db.commit()
    return {"deleted": True, "export_id": export_id}


@router.get("/audit-logs", response_model=List[AdminAuditOut])
def admin_list_audit_logs(
    limit: int = Query(default=200, ge=1, le=1000),
    action: Optional[str] = None,
    admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    query = db.query(AuditLog)
    if action:
        query = query.filter(AuditLog.action.like("{}%".format(action)))
    return [_audit_out(log, db) for log in query.order_by(AuditLog.id.desc()).limit(limit).all()]


@router.delete("/audit-logs")
def admin_clear_audit_logs(admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    count = db.query(AuditLog).count()
    db.query(AuditLog).delete(synchronize_session=False)
    log_audit(db, admin, "admin.clear_audit_logs", detail={"count": count})
    db.commit()
    return {"cleared": "audit_logs", "count": count}


@router.post("/data/clear")
def admin_clear_data(body: AdminDataClearIn, admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    if body.confirm.strip() != "确认清空":
        raise HTTPException(status_code=400, detail="请输入「确认清空」以继续")
    scope = body.scope
    count = 0
    if scope == "classes":
        classes = db.query(Klass).all()
        count = len(classes)
        for klass in classes:
            delete_class_data(db, klass)
        clear_all_exports(db)
        clear_storage_tmp()
    elif scope == "submissions":
        subs = db.query(Submission).all()
        count = len(subs)
        for sub in subs:
            delete_submission_data(db, sub)
    elif scope == "rubrics":
        rubrics = db.query(RubricTemplate).all()
        count = len(rubrics)
        for rubric in rubrics:
            delete_rubric_data(db, rubric)
    elif scope == "exports":
        count = db.query(Export).count()
        clear_all_exports(db)
    elif scope == "audit_logs":
        count = db.query(AuditLog).count()
        db.query(AuditLog).delete(synchronize_session=False)
    else:
        raise HTTPException(status_code=422, detail="不支持的清理范围")
    log_audit(db, admin, "admin.clear_data", target=scope, detail={"count": count})
    db.commit()
    return {"cleared": scope, "count": count}


# ---------------------------------------------------------------------------
# LLM & server configuration
# ---------------------------------------------------------------------------


def _llm_config_out(db: Session) -> AdminLlmConfigOut:
    api_key = get_value(db, "llm_api_key") or ""
    return AdminLlmConfigOut(
        provider=get_value(db, "llm_provider"),
        base_url=get_value(db, "llm_base_url"),
        model=get_value(db, "llm_model"),
        timeout_sec=int(get_value(db, "llm_timeout_sec")),
        ocr_provider=get_value(db, "ocr_provider"),
        api_key_configured=bool(api_key),
        api_key_masked=_mask_secret(api_key),
        updated_at=_latest_update(db, LLM_KEYS),
    )


@router.get("/config/llm", response_model=AdminLlmConfigOut)
def get_llm_config(admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    return _llm_config_out(db)


@router.put("/config/llm", response_model=AdminLlmConfigOut)
def update_llm_config(
    body: AdminLlmConfigUpdate, admin: User = Depends(require_admin), db: Session = Depends(get_db)
):
    provider = body.provider.strip().lower()
    ocr_provider = body.ocr_provider.strip().lower()
    if provider not in LLM_PROVIDERS:
        raise HTTPException(status_code=422, detail="LLM Provider 仅支持 mock / openai / openai_compatible")
    if ocr_provider not in OCR_PROVIDERS:
        raise HTTPException(status_code=422, detail="OCR Provider 仅支持 mock / openai_vision / vision")
    base_url = body.base_url.strip()
    model = body.model.strip()
    if provider != "mock" and not base_url:
        raise HTTPException(status_code=422, detail="切换为真实模型时必须填写 Base URL")
    if provider != "mock" and not model:
        raise HTTPException(status_code=422, detail="切换为真实模型时必须填写模型名称")
    values: Dict[str, Any] = {
        "llm_provider": provider,
        "llm_base_url": base_url,
        "llm_model": model,
        "llm_timeout_sec": int(body.timeout_sec),
        "ocr_provider": ocr_provider,
    }
    key_changed = False
    if body.clear_api_key:
        values["llm_api_key"] = ""
        key_changed = True
    elif body.api_key is not None and body.api_key.strip():
        values["llm_api_key"] = body.api_key.strip()
        key_changed = True
    set_values(db, values)
    log_audit(
        db,
        admin,
        "admin.update_llm_config",
        target="config:llm",
        detail={
            "provider": provider,
            "model": model,
            "base_url": base_url,
            "ocr_provider": ocr_provider,
            "api_key_changed": key_changed,
            "api_key_cleared": bool(body.clear_api_key),
        },
    )
    db.commit()
    return _llm_config_out(db)


@router.post("/config/llm/test")
def test_llm_config(admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    provider = (get_value(db, "llm_provider") or "mock").lower()
    if provider == "mock":
        return {"ok": True, "provider": "mock", "latency_ms": 0, "message": "mock 模式可用（离线确定性输出）"}
    api_key = get_value(db, "llm_api_key") or ""
    if not api_key:
        return {"ok": False, "provider": provider, "message": "尚未配置 API Key"}
    base_url = (get_value(db, "llm_base_url") or "").rstrip("/")
    model = get_value(db, "llm_model") or ""
    timeout_sec = min(int(get_value(db, "llm_timeout_sec") or 60), 30)
    started = time.time()
    try:
        resp = httpx.post(
            base_url + "/chat/completions",
            headers={"Authorization": "Bearer {}".format(api_key), "Content-Type": "application/json"},
            json={
                "model": model,
                "temperature": 0,
                "max_tokens": 8,
                "messages": [{"role": "user", "content": "请只回复 OK"}],
            },
            timeout=timeout_sec,
        )
        resp.raise_for_status()
        data = resp.json()
        reply = str(data["choices"][0]["message"]["content"])[:80]
        return {
            "ok": True,
            "provider": provider,
            "model": model,
            "latency_ms": int((time.time() - started) * 1000),
            "message": "连接成功",
            "reply": reply,
        }
    except Exception as exc:  # noqa: BLE001 - show the provider error in the admin UI
        return {
            "ok": False,
            "provider": provider,
            "model": model,
            "latency_ms": int((time.time() - started) * 1000),
            "message": str(exc)[:300],
        }


def _server_config_out(db: Session) -> AdminServerConfigOut:
    storage = _storage_stats()
    return AdminServerConfigOut(
        app_name=get_value(db, "app_name"),
        cors_origins=get_value(db, "cors_origins"),
        max_upload_mb=int(get_value(db, "max_upload_mb")),
        access_token_minutes=int(get_value(db, "access_token_minutes")),
        refresh_token_days=int(get_value(db, "refresh_token_days")),
        registration_require_approval=bool(get_value(db, "registration_require_approval")),
        version=APP_VERSION,
        database_url=_mask_database_url(settings.database_url),
        storage_dir=os.path.abspath(settings.storage_dir),
        storage_bytes=storage["storage_bytes"],
        storage_files=storage["storage_files"],
        upload_tunnel_url=_upload_tunnel_url(),
        updated_at=_latest_update(db, SERVER_KEYS),
    )


@router.get("/config/server", response_model=AdminServerConfigOut)
def get_server_config(admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    return _server_config_out(db)


@router.put("/config/server", response_model=AdminServerConfigOut)
def update_server_config(
    body: AdminServerConfigUpdate, admin: User = Depends(require_admin), db: Session = Depends(get_db)
):
    app_name = body.app_name.strip()
    cors_origins = body.cors_origins.strip() or "*"
    values: Dict[str, Any] = {
        "app_name": app_name,
        "cors_origins": cors_origins,
        "max_upload_mb": int(body.max_upload_mb),
        "access_token_minutes": int(body.access_token_minutes),
        "refresh_token_days": int(body.refresh_token_days),
        "registration_require_approval": bool(body.registration_require_approval),
    }
    set_values(db, values)
    log_audit(
        db,
        admin,
        "admin.update_server_config",
        target="config:server",
        detail={
            "app_name": app_name,
            "cors_origins": cors_origins,
            "max_upload_mb": int(body.max_upload_mb),
            "access_token_minutes": int(body.access_token_minutes),
            "refresh_token_days": int(body.refresh_token_days),
            "registration_require_approval": bool(body.registration_require_approval),
        },
    )
    db.commit()
    return _server_config_out(db)


# ---------------------------------------------------------------------------
# RMB token quota configuration
# ---------------------------------------------------------------------------


def _quota_config_out(db: Session) -> AdminQuotaConfigOut:
    cfg = get_quota_config(db)
    total_used = sum(float(row.used_cny or 0) for row in db.query(UserQuota).all())
    return AdminQuotaConfigOut(
        enabled=cfg["enabled"],
        default_quota_cny=cfg["default_quota_cny"],
        input_price_cny_per_million=cfg["input_price_cny_per_million"],
        output_price_cny_per_million=cfg["output_price_cny_per_million"],
        total_used_cny=round(total_used, 6),
        updated_at=_latest_update(db, QUOTA_KEYS),
    )


@router.get("/config/quota", response_model=AdminQuotaConfigOut)
def get_quota_config_api(admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    return _quota_config_out(db)


@router.put("/config/quota", response_model=AdminQuotaConfigOut)
def update_quota_config(
    body: AdminQuotaConfigUpdate, admin: User = Depends(require_admin), db: Session = Depends(get_db)
):
    values: Dict[str, Any] = {
        "quota_enabled": bool(body.enabled),
        "quota_default_cny": float(body.default_quota_cny),
        "quota_input_price_cny_per_million": float(body.input_price_cny_per_million),
        "quota_output_price_cny_per_million": float(body.output_price_cny_per_million),
    }
    set_values(db, values)
    log_audit(
        db,
        admin,
        "admin.update_quota_config",
        target="config:quota",
        detail=values,
    )
    db.commit()
    return _quota_config_out(db)


@router.get("/quota/usages", response_model=List[AdminQuotaUsageOut])
def list_quota_usages(
    user_id: Optional[int] = None,
    limit: int = Query(default=100, ge=1, le=500),
    admin: User = Depends(require_admin),
    db: Session = Depends(get_db),
):
    query = db.query(QuotaUsage)
    if user_id is not None:
        query = query.filter(QuotaUsage.user_id == user_id)
    rows = query.order_by(QuotaUsage.id.desc()).limit(limit).all()
    users: Dict[int, User] = {}
    out: List[AdminQuotaUsageOut] = []
    for row in rows:
        if row.user_id not in users:
            owner = db.get(User, row.user_id)
            if owner is not None:
                users[row.user_id] = owner
        owner = users.get(row.user_id)
        out.append(
            AdminQuotaUsageOut(
                id=row.id,
                user_id=row.user_id,
                user_name=owner.name if owner else "已删除用户",
                user_login=owner.login if owner else "",
                submission_id=row.submission_id,
                result_id=row.result_id,
                source=row.source,
                model=row.model,
                prompt_tokens=row.prompt_tokens,
                completion_tokens=row.completion_tokens,
                total_tokens=row.total_tokens,
                cost_cny=row.cost_cny,
                created_at=row.created_at,
            )
        )
    return out
