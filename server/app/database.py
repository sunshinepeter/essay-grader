from typing import Generator

from sqlalchemy import create_engine, func, inspect, text
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker

from .config import settings


class Base(DeclarativeBase):
    pass


def _make_engine(url: str):
    connect_args = {}
    if url.startswith("sqlite"):
        connect_args["check_same_thread"] = False
    return create_engine(url, connect_args=connect_args, future=True)


engine = _make_engine(settings.database_url)
SessionLocal = sessionmaker(bind=engine, autoflush=False, autocommit=False, expire_on_commit=False)


def get_db() -> Generator[Session, None, None]:
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def _ensure_column(table: str, column: str, ddl_type: str) -> None:
    inspector = inspect(engine)
    if table not in inspector.get_table_names():
        return
    columns = {col["name"] for col in inspector.get_columns(table)}
    if column in columns:
        return
    with engine.begin() as conn:
        conn.execute(text('ALTER TABLE "{}" ADD COLUMN {} {}'.format(table, column, ddl_type)))


def _dedupe_submissions_per_student() -> None:
    from .models import Submission
    from .services.cleanup import delete_submission_data

    db = SessionLocal()
    try:
        duplicate_groups = (
            db.query(Submission.task_id, Submission.student_id)
            .group_by(Submission.task_id, Submission.student_id)
            .having(func.count(Submission.id) > 1)
            .all()
        )
        changed = False
        for task_id, student_id in duplicate_groups:
            rows = (
                db.query(Submission)
                .filter(Submission.task_id == task_id, Submission.student_id == student_id)
                .order_by(Submission.id.desc())
                .all()
            )
            for old in rows[1:]:
                delete_submission_data(db, old, preserve_quota_history=True)
                changed = True
        if changed:
            db.commit()
    finally:
        db.close()


def init_db() -> None:
    from . import models  # noqa: F401  (register models)

    Base.metadata.create_all(bind=engine)
    _ensure_column("correction_jobs", "requested_by", "INTEGER")
    _dedupe_submissions_per_student()
