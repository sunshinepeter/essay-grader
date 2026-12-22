from typing import Any, Dict, Optional

from sqlalchemy.orm import Session

from ..models import AuditLog, User


def log_audit(
    db: Session, user: Optional[User], action: str, target: str = "", detail: Optional[Dict[str, Any]] = None
) -> None:
    db.add(
        AuditLog(
            user_id=user.id if user else None,
            action=action,
            target=target,
            detail=detail or {},
        )
    )
