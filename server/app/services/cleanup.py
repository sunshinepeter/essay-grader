import os
import shutil

from sqlalchemy.orm import Session

from ..config import settings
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
    Student,
    Submission,
    User,
    UserQuota,
)


def _remove_stored_file(rel_key: str) -> None:
    if not rel_key:
        return
    path = os.path.join(settings.storage_dir, rel_key)
    try:
        os.remove(path)
    except OSError:
        pass


def clear_submission_images(sub: Submission) -> None:
    for key in list(sub.image_keys or []):
        _remove_stored_file(key)
    sub.image_keys = []


def delete_submission_data(db: Session, sub: Submission, preserve_quota_history: bool = False) -> None:
    if preserve_quota_history:
        db.query(QuotaUsage).filter(QuotaUsage.submission_id == sub.id).update(
            {"submission_id": None, "result_id": None}, synchronize_session=False
        )
    else:
        db.query(QuotaUsage).filter(QuotaUsage.submission_id == sub.id).delete(synchronize_session=False)
    results = db.query(CorrectionResult).filter(CorrectionResult.submission_id == sub.id).all()
    for result in results:
        db.query(Annotation).filter(Annotation.result_id == result.id).delete(synchronize_session=False)
        db.delete(result)
    db.query(Annotation).filter(Annotation.submission_id == sub.id).delete(synchronize_session=False)
    db.query(CorrectionJob).filter(CorrectionJob.submission_id == sub.id).delete(synchronize_session=False)
    for exp in db.query(Export).filter(Export.submission_id == sub.id).all():
        _remove_stored_file(exp.file_key)
        db.delete(exp)
    clear_submission_images(sub)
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


def delete_rubric_data(db: Session, rubric: RubricTemplate) -> None:
    db.query(EssayTask).filter(EssayTask.rubric_id == rubric.id).update(
        {"rubric_id": None}, synchronize_session=False
    )
    db.flush()
    db.delete(rubric)


def delete_export_data(db: Session, exp: Export) -> None:
    _remove_stored_file(exp.file_key)
    db.delete(exp)


def delete_user_data(db: Session, user: User, reassign_to: User) -> None:
    classes = db.query(Klass).filter(Klass.teacher_id == user.id).all()
    for klass in classes:
        delete_class_data(db, klass)
    tasks = db.query(EssayTask).filter(EssayTask.created_by == user.id).all()
    for task in tasks:
        task.created_by = reassign_to.id
    for exp in db.query(Export).filter(Export.created_by == user.id).all():
        delete_export_data(db, exp)
    db.query(CorrectionResult).filter(CorrectionResult.reviewed_by == user.id).update(
        {"reviewed_by": None}, synchronize_session=False
    )
    db.query(AuditLog).filter(AuditLog.user_id == user.id).update(
        {"user_id": None}, synchronize_session=False
    )
    db.query(CorrectionJob).filter(CorrectionJob.requested_by == user.id).update(
        {"requested_by": None}, synchronize_session=False
    )
    db.query(QuotaUsage).filter(QuotaUsage.user_id == user.id).delete(synchronize_session=False)
    db.query(UserQuota).filter(UserQuota.user_id == user.id).delete(synchronize_session=False)
    db.flush()
    db.delete(user)


def clear_all_exports(db: Session) -> None:
    for exp in db.query(Export).all():
        delete_export_data(db, exp)
    db.flush()


def clear_storage_tmp() -> None:
    tmp_dir = os.path.join(settings.storage_dir, "tmp")
    if os.path.isdir(tmp_dir):
        shutil.rmtree(tmp_dir, ignore_errors=True)
    os.makedirs(tmp_dir, exist_ok=True)
