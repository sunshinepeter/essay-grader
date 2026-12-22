import jwt
from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from ..config import settings
from ..database import get_db
from ..deps import get_current_user
from ..models import School, User
from ..schemas import LoginIn, RefreshIn, RegisterIn, TokenOut, UserOut
from ..security import (
    create_access_token,
    create_refresh_token,
    decode_token,
    hash_password,
    verify_password,
)
from ..services.audit import log_audit

router = APIRouter(prefix="/api/auth", tags=["auth"])


def _token_response(user: User) -> TokenOut:
    return TokenOut(
        access_token=create_access_token(user.id, user.role, user.school_id),
        refresh_token=create_refresh_token(user.id),
        user=UserOut.model_validate(user),
    )


@router.post("/login", response_model=TokenOut)
def login(body: LoginIn, db: Session = Depends(get_db)):
    user = db.query(User).filter(User.login == body.login).first()
    if user is None or not verify_password(body.password, user.password_hash):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid login or password")
    if user.status == "pending":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="账号正在等待管理员审核")
    if user.status == "rejected":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="注册申请未通过审核")
    if user.status != "active":
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="账号已被停用，请联系管理员")
    log_audit(db, user, "auth.login", target="user:{}".format(user.id))
    db.commit()
    return _token_response(user)


@router.post("/register", status_code=status.HTTP_201_CREATED, response_model=None)
def register(body: RegisterIn, db: Session = Depends(get_db)):
    name = body.name.strip()
    login_name = body.login.strip()
    if not name:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="请填写姓名")
    if len(login_name) < 2 or len(login_name) > 64:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="账号长度需为 2-64 个字符")
    if len(body.password) < 6 or len(body.password) > 128:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="密码长度需为 6-128 位")
    if db.query(User).filter(User.login == login_name).first() is not None:
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="该账号已被注册，请更换账号或直接登录")
    school_name = body.school_name.strip() or "{}的学校".format(name)
    school = db.query(School).filter(School.name == school_name).order_by(School.id).first()
    if school is None:
        school = School(name=school_name, settings={})
        db.add(school)
        db.flush()
    needs_approval = bool(settings.registration_require_approval)
    user = User(
        school_id=school.id,
        role="teacher",
        name=name,
        login=login_name,
        password_hash=hash_password(body.password),
        status="pending" if needs_approval else "active",
    )
    db.add(user)
    db.flush()
    log_audit(db, user, "auth.register", target="user:{}".format(user.id), detail={"pending": needs_approval})
    db.commit()
    db.refresh(user)
    if needs_approval:
        return {
            "pending": True,
            "message": "注册申请已提交，请等待管理员审核通过后登录",
            "user": UserOut.model_validate(user).model_dump(),
        }
    return _token_response(user)


@router.post("/refresh", response_model=TokenOut)
def refresh(body: RefreshIn, db: Session = Depends(get_db)):
    try:
        payload = decode_token(body.refresh_token, expected_type="refresh")
        user_id = int(payload["sub"])
    except (jwt.PyJWTError, KeyError, ValueError):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid refresh token")
    user = db.get(User, user_id)
    if user is None or user.status != "active":
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="User not found or disabled")
    return _token_response(user)


@router.get("/me", response_model=UserOut)
def me(user: User = Depends(get_current_user)):
    return user
