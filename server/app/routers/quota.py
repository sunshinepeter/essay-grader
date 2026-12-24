from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from ..database import get_db
from ..deps import get_current_user
from ..models import User
from ..schemas import QuotaStatusOut
from ..services.quota import status_for_user

router = APIRouter(prefix="/api/quota", tags=["quota"])


@router.get("/me", response_model=QuotaStatusOut)
def my_quota(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return QuotaStatusOut(**status_for_user(db, user))
