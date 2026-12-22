import os

from sqlalchemy.orm import Session

from ..config import settings
from ..models import (
    Annotation,
    CorrectionJob,
    CorrectionResult,
    EssayTask,
    Export,
    Klass,
    Student,
    Submission,
)


def _remove_stored_file(rel_key: str) -> None:
    if not rel_key:
        return
    path = os.path.join(settings.storage_dir, rel_key)
    try:
        os.remove(path)
    except OSError:
        pass


def delete_submission_data(db: Session, sub: Submission) -> None:
    results = db.query(CorrectionResult).filter(CorrectionResult.submission_id == sub.id).all()
    for result in results:
        db.query(Annotation).filter(Annotation.result_id == result.id).delete(synchronize_session=False)
        db.delete(result)
    db.query(Annotation).filter(Annotation.submission_id == sub.id).delete(synchronize_session=False)
    db.query(CorrectionJob).filter(CorrectionJob.submission_id == sub.id).delete(synchronize_session=False)
    for exp in db.query(Export).filter(Export.submission_id == sub.id).all():
        _remove_stored_file(exp.file_key)
        db.delete(exp)
    for key in list(sub.image_keys or []):
        _remove_stored_file(key)
    db.flush()
    db.delete(sub)


def delete_task_data(db: Session, task: EssayTask) -> None:
    subs = db.query(Submission).filter(Submission.task_id == task.id).all()
    for sub in subs:
        delete_submission_data(db, sub)
    for exp in db.query(Export).filter(Export.task_id == task.id).all():
        _remove_stored_file(exp.file_key)
        db.delete(exp)
    db.flush()
    db.delete(task)


def delete_student_data(db: Session, student: Student) -> None:
    subs = db.query(Submission).filter(Submission.student_id == student.id).all()
    for sub in subs:
        delete_submission_data(db, sub)
    db.flush()
    db.delete(student)


def delete_class_data(db: Session, klass: Klass) -> None:
    tasks = db.query(EssayTask).filter(EssayTask.class_id == klass.id).all()
    for task in tasks:
        delete_task_data(db, task)
    students = db.query(Student).filter(Student.class_id == klass.id).all()
    for student in students:
        delete_student_data(db, student)
    db.flush()
    db.delete(klass)
