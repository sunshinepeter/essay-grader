from collections import Counter, defaultdict
from typing import Any, Dict, List

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from ..constants import DEFAULT_DIMENSIONS
from ..database import get_db
from ..deps import get_accessible_class, get_current_user
from ..models import Annotation, CorrectionResult, EssayTask, RubricTemplate, Submission, User
from .corrections import latest_result
from .tasks import get_accessible_task

router = APIRouter(prefix="/api/stats", tags=["stats"])

BUCKETS = ("90%+", "80-89%", "70-79%", "60-69%", "<60%")


def _bucket(pct: float) -> str:
    if pct >= 90:
        return "90%+"
    if pct >= 80:
        return "80-89%"
    if pct >= 70:
        return "70-79%"
    if pct >= 60:
        return "60-69%"
    return "<60%"


def _collect(task: EssayTask, db: Session) -> Dict[str, Any]:
    rubric = db.get(RubricTemplate, task.rubric_id) if task.rubric_id else None
    dims = rubric.dimensions if rubric is not None and rubric.dimensions else DEFAULT_DIMENSIONS
    dim_names = {d["key"]: d.get("name", d["key"]) for d in dims}
    dim_order = [d["key"] for d in dims]

    subs = db.query(Submission).filter(Submission.task_id == task.id).all()
    distribution = {b: 0 for b in BUCKETS}
    final_pcts: List[float] = []
    ai_pcts: List[float] = []
    dim_accum: Dict[str, List[Any]] = defaultdict(list)
    annotation_types: Counter = Counter()

    for sub in subs:
        result = latest_result(sub.id, db)
        if result is None:
            continue
        ai = result.ai_result or {}
        ai_total, ai_max = ai.get("total_score"), ai.get("total_max") or 0
        if ai_total is not None and ai_max:
            ai_pcts.append(ai_total / ai_max * 100.0)
        src = result.teacher_result or ai
        total, total_max = src.get("total_score"), src.get("total_max") or 0
        if total is not None and total_max:
            pct = total / total_max * 100.0
            final_pcts.append(pct)
            distribution[_bucket(pct)] += 1
            for k, v in (src.get("scores") or {}).items():
                if v.get("max"):
                    dim_accum[k].append((float(v.get("score", 0)), float(v["max"])))
        anns = (
            db.query(Annotation)
            .filter(
                Annotation.submission_id == sub.id,
                Annotation.result_id == result.id,
                Annotation.status != "rejected",
            )
            .all()
        )
        for a in anns:
            annotation_types[a.type] += 1

    keys = [k for k in dim_order if k in dim_accum] + [k for k in dim_accum if k not in dim_order]
    dimensions = [
        {
            "key": k,
            "name": dim_names.get(k, k),
            "avg_score": round(sum(s for s, _ in dim_accum[k]) / len(dim_accum[k]), 1),
            "avg_percent": round(
                sum(s / m * 100.0 for s, m in dim_accum[k]) / len(dim_accum[k]), 1
            ),
        }
        for k in keys
    ]
    return {
        "submission_count": len(subs),
        "corrected_count": sum(1 for s in subs if s.status == "corrected"),
        "reviewed_count": sum(1 for s in subs if s.status in ("reviewed", "archived")),
        "scored_count": len(final_pcts),
        "avg_percent": round(sum(final_pcts) / len(final_pcts), 1) if final_pcts else None,
        "avg_ai_percent": round(sum(ai_pcts) / len(ai_pcts), 1) if ai_pcts else None,
        "distribution": distribution,
        "dimensions": dimensions,
        "annotation_types": dict(annotation_types.most_common()),
        "_final_pcts": final_pcts,
    }


@router.get("/tasks/{task_id}")
def task_stats(task_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    task = get_accessible_task(task_id, db, user)
    data = _collect(task, db)
    data.pop("_final_pcts", None)
    data["task_id"] = task.id
    data["title"] = task.title
    return data


@router.get("/classes/{class_id}")
def class_stats(class_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    klass = get_accessible_class(class_id, db, user)
    tasks = db.query(EssayTask).filter(EssayTask.class_id == klass.id).order_by(EssayTask.id).all()
    distribution = {b: 0 for b in BUCKETS}
    all_pcts: List[float] = []
    all_ai_pcts: List[float] = []
    dim_accum: Dict[str, List[Any]] = defaultdict(list)
    dim_names: Dict[str, str] = {}
    annotation_types: Counter = Counter()
    task_items = []
    for task in tasks:
        data = _collect(task, db)
        pcts = data.pop("_final_pcts")
        all_pcts.extend(pcts)
        for b in BUCKETS:
            distribution[b] += data["distribution"][b]
        if data["avg_ai_percent"] is not None:
            all_ai_pcts.append(data["avg_ai_percent"])
        for d in data["dimensions"]:
            dim_names[d["key"]] = d["name"]
        annotation_types.update(data["annotation_types"])
        # per-task dimension raw recompute skipped; use weighted-by-scored approximate
        # recompute dim accumulation directly for class-level accuracy
        subs = db.query(Submission).filter(Submission.task_id == task.id).all()
        for sub in subs:
            result = latest_result(sub.id, db)
            if result is None:
                continue
            src = result.teacher_result or result.ai_result or {}
            for k, v in (src.get("scores") or {}).items():
                if v.get("max"):
                    dim_accum[k].append((float(v.get("score", 0)), float(v["max"])))
        task_items.append(
            {
                "task_id": task.id,
                "title": task.title,
                "submission_count": data["submission_count"],
                "reviewed_count": data["reviewed_count"],
                "avg_percent": data["avg_percent"],
            }
        )
    dimensions = [
        {
            "key": k,
            "name": dim_names.get(k, k),
            "avg_score": round(sum(s for s, _ in vals) / len(vals), 1),
            "avg_percent": round(sum(s / m * 100.0 for s, m in vals) / len(vals), 1),
        }
        for k, vals in dim_accum.items()
        if vals
    ]
    return {
        "class_id": klass.id,
        "class_name": klass.name,
        "task_count": len(tasks),
        "submission_count": sum(t["submission_count"] for t in task_items),
        "reviewed_count": sum(t["reviewed_count"] for t in task_items),
        "scored_count": len(all_pcts),
        "avg_percent": round(sum(all_pcts) / len(all_pcts), 1) if all_pcts else None,
        "distribution": distribution,
        "dimensions": dimensions,
        "annotation_types": dict(annotation_types.most_common()),
        "tasks": task_items,
    }
