from typing import List

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from ..database import get_db
from ..deps import require_admin
from ..models import User
from ..schemas import UserCreate, UserOut
from ..security import hash_password
from ..services.audit import log_audit

router = APIRouter(prefix="/api/admin", tags=["admin"])


@router.get("/users", response_model=List[UserOut])
def list_users(admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    return db.query(User).filter(User.school_id == admin.school_id).order_by(User.id).all()


@router.post("/users", response_model=UserOut, status_code=status.HTTP_201_CREATED)
def create_user(body: UserCreate, admin: User = Depends(require_admin), db: Session = Depends(get_db)):
    if body.role not in ("admin", "teacher"):
        raise HTTPException(status_code=422, detail="role must be admin or teacher")
    if db.query(User).filter(User.login == body.login).first() is not None:
        raise HTTPException(status_code=409, detail="login already exists")
    user = User(
        school_id=admin.school_id,
        role=body.role,
        name=body.name,
        login=body.login,
        password_hash=hash_password(body.password),
    )
    db.add(user)
    log_audit(db, admin, "admin.create_user", target="user:{}".format(body.login))
    db.commit()
    db.refresh(user)
    return user
