from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import or_
from sqlalchemy.orm import Session

from ..database import get_db
from ..deps import get_current_user
from ..models import RubricTemplate, User
from ..schemas import RubricCreate, RubricOut
from ..services.audit import log_audit

router = APIRouter(prefix="/api/rubrics", tags=["rubrics"])


def _out(r: RubricTemplate) -> RubricOut:
    return RubricOut(
        id=r.id,
        school_id=r.school_id,
        name=r.name,
        grade=r.grade,
        genre=r.genre,
        dimensions=r.dimensions or [],
        is_default=bool(r.is_default),
    )


@router.get("", response_model=List[RubricOut])
def list_rubrics(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    rows = (
        db.query(RubricTemplate)
        .filter(or_(RubricTemplate.school_id.is_(None), RubricTemplate.school_id == user.school_id))
        .order_by(RubricTemplate.id)
        .all()
    )
    return [_out(r) for r in rows]


@router.post("", response_model=RubricOut, status_code=status.HTTP_201_CREATED)
def create_rubric(body: RubricCreate, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    if not body.dimensions:
        raise HTTPException(status_code=422, detail="至少需要一个评分维度")
    keys = [d.key for d in body.dimensions]
    if len(set(keys)) != len(keys):
        raise HTTPException(status_code=422, detail="维度 key 不能重复")
    for d in body.dimensions:
        if d.max_score <= 0:
            raise HTTPException(status_code=422, detail="维度满分必须大于 0")
    if body.is_default:
        db.query(RubricTemplate).filter(RubricTemplate.school_id == user.school_id).update({"is_default": 0})
    rubric = RubricTemplate(
        school_id=user.school_id,
        name=body.name,
        grade=body.grade,
        genre=body.genre,
        dimensions=[d.model_dump() for d in body.dimensions],
        is_default=1 if body.is_default else 0,
    )
    db.add(rubric)
    log_audit(db, user, "rubric.create", target=body.name)
    db.commit()
    db.refresh(rubric)
    return _out(rubric)


def get_default_rubric(db: Session, school_id: int) -> Optional[RubricTemplate]:
    own = (
        db.query(RubricTemplate)
        .filter(RubricTemplate.school_id == school_id, RubricTemplate.is_default == 1)
        .order_by(RubricTemplate.id)
        .first()
    )
    if own is not None:
        return own
    return (
        db.query(RubricTemplate)
        .filter(RubricTemplate.school_id.is_(None))
        .order_by(RubricTemplate.id.desc())
        .first()
    )
