import logging
import time
from concurrent.futures import ThreadPoolExecutor
from typing import Optional

from ..ai.pipeline import run_correction_pipeline
from ..database import SessionLocal
from ..models import CorrectionJob, EssayTask, RubricTemplate, Submission, utcnow

logger = logging.getLogger("essay_grader.jobs")


class JobRunner:
    """In-process thread pool runner. Replace with Celery/RQ workers in production."""

    def __init__(self, max_workers: int = 4) -> None:
        self._pool = ThreadPoolExecutor(max_workers=max_workers, thread_name_prefix="correction-job")

    def submit_correction(self, job_id: int) -> None:
        self._pool.submit(self._run_correction_job, job_id)

    def _run_correction_job(self, job_id: int) -> None:
        db = SessionLocal()
        try:
            job = db.get(CorrectionJob, job_id)
            if job is None:
                return
            job.status = "running"
            job.started_at = utcnow()
            db.commit()

            submission = db.get(Submission, job.submission_id)
            if submission is None:
                raise ValueError("Submission not found")
            submission.status = "correcting"
            db.commit()

            task = db.get(EssayTask, submission.task_id)
            rubric = db.get(RubricTemplate, task.rubric_id) if task and task.rubric_id else None
            billing_user_id = job.requested_by
            if billing_user_id is None and task is not None:
                billing_user_id = task.created_by
                job.requested_by = billing_user_id
            run_correction_pipeline(db, submission, task, rubric, user_id=billing_user_id)

            job = db.get(CorrectionJob, job_id)
            if job is not None:
                job.status = "succeeded"
                job.finished_at = utcnow()
                db.commit()
        except Exception as exc:  # noqa: BLE001 - persist any failure for the client
            logger.exception("correction job %s failed", job_id)
            db.rollback()
            try:
                job = db.get(CorrectionJob, job_id)
                if job is not None:
                    job.status = "failed"
                    job.error = str(exc)[:2000]
                    job.finished_at = utcnow()
                    submission = db.get(Submission, job.submission_id)
                    if submission is not None and submission.status == "correcting":
                        submission.status = (
                            "ocr_done" if (submission.clean_text or submission.ocr_text) else "pending"
                        )
                    db.commit()
            except Exception:  # pragma: no cover - best effort
                db.rollback()
        finally:
            db.close()


runner = JobRunner()


def wait_for_job(job_id: int, timeout_sec: float = 15.0) -> Optional[CorrectionJob]:
    """Poll a job until it reaches a terminal state (useful for tests and scripts)."""
    deadline = time.time() + timeout_sec
    db = SessionLocal()
    try:
        while time.time() < deadline:
            db.expire_all()
            job = db.get(CorrectionJob, job_id)
            if job is not None and job.status in ("succeeded", "failed"):
                return job
            time.sleep(0.05)
        return db.get(CorrectionJob, job_id)
    finally:
        db.close()
