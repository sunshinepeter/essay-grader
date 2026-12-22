from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from ..database import get_db
from ..deps import get_accessible_class, get_current_user
from ..models import EssayTask, Klass, RubricTemplate, Submission, User
from ..schemas import TaskCreate, TaskOut, TaskPatch
from ..services.audit import log_audit
from ..services.cleanup import delete_task_data
from .rubrics import get_default_rubric

router = APIRouter(prefix="/api/tasks", tags=["tasks"])


def get_accessible_task(task_id: int, db: Session, user: User) -> EssayTask:
    task = db.get(EssayTask, task_id)
    if task is None:
        raise HTTPException(status_code=404, detail="Task not found")
    get_accessible_class(task.class_id, db, user)
    return task


def task_out(task: EssayTask, db: Session) -> TaskOut:
    out = TaskOut.model_validate(task)
    subs = db.query(Submission).filter(Submission.task_id == task.id).all()
    out.submission_count = len(subs)
    out.corrected_count = sum(1 for s in subs if s.status == "corrected")
    out.reviewed_count = sum(1 for s in subs if s.status in ("reviewed", "archived"))
    return out


@router.get("", response_model=List[TaskOut])
def list_tasks(
    class_id: Optional[int] = None,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    cls_q = db.query(Klass).filter(Klass.school_id == user.school_id)
    if user.role != "admin":
        cls_q = cls_q.filter(Klass.teacher_id == user.id)
    class_ids = [k.id for k in cls_q.all()]
    if class_id is not None:
        get_accessible_class(class_id, db, user)
        class_ids = [class_id]
    if not class_ids:
        return []
    tasks = (
        db.query(EssayTask)
        .filter(EssayTask.class_id.in_(class_ids))
        .order_by(EssayTask.id.desc())
        .all()
    )
    return [task_out(t, db) for t in tasks]


@router.post("", response_model=TaskOut, status_code=status.HTTP_201_CREATED)
def create_task(body: TaskCreate, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    klass = get_accessible_class(body.class_id, db, user)
    rubric_id = body.rubric_id
    if rubric_id is None:
        default = get_default_rubric(db, user.school_id)
        rubric_id = default.id if default is not None else None
    else:
        rubric = db.get(RubricTemplate, rubric_id)
        if rubric is None or (rubric.school_id is not None and rubric.school_id != user.school_id):
            raise HTTPException(status_code=404, detail="Rubric not found")
    task = EssayTask(
        class_id=klass.id,
        title=body.title,
        grade=body.grade or klass.grade,
        genre=body.genre,
        word_limit=body.word_limit,
        rubric_id=rubric_id,
        created_by=user.id,
        due_at=body.due_at,
    )
    db.add(task)
    log_audit(db, user, "task.create", target=body.title)
    db.commit()
    db.refresh(task)
    return task_out(task, db)


@router.get("/{task_id}", response_model=TaskOut)
def get_task(task_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return task_out(get_accessible_task(task_id, db, user), db)


@router.delete("/{task_id}")
def delete_task(task_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    task = get_accessible_task(task_id, db, user)
    title = task.title
    delete_task_data(db, task)
    log_audit(db, user, "task.delete", target=title)
    db.commit()
    return {"deleted": True, "task_id": task_id}


@router.patch("/{task_id}", response_model=TaskOut)
def patch_task(
    task_id: int, body: TaskPatch, user: User = Depends(get_current_user), db: Session = Depends(get_db)
):
    task = get_accessible_task(task_id, db, user)
    for field in ("title", "grade", "genre", "word_limit", "rubric_id", "due_at"):
        value = getattr(body, field)
        if value is not None:
            setattr(task, field, value)
    log_audit(db, user, "task.update", target="task:{}".format(task.id))
    db.commit()
    db.refresh(task)
    return task_out(task, db)
