import math
from typing import Any, Dict, Optional

from sqlalchemy.orm import Session

from ..models import QuotaUsage, User, UserQuota
from .system_config import get_value


class QuotaExceededError(ValueError):
    """Raised when the RMB token quota is exhausted while quota control is enabled."""


def format_cny(value: float) -> str:
    value = float(value or 0)
    if abs(value) >= 1:
        return "¥{:.2f}".format(value)
    return "¥{:.4f}".format(value)


def extract_token_counts(usage: Optional[Dict[str, Any]]) -> Dict[str, int]:
    usage = usage or {}

    def pick(*keys: str) -> int:
        for key in keys:
            raw = usage.get(key)
            if raw is None or isinstance(raw, bool):
                continue
            try:
                value = int(float(raw))
            except (TypeError, ValueError):
                continue
            if value > 0:
                return value
        return 0

    prompt = pick("prompt_tokens", "input_tokens")
    completion = pick("completion_tokens", "output_tokens")
    total = pick("total_tokens")
    if total <= 0:
        total = prompt + completion
    return {
        "prompt_tokens": prompt,
        "completion_tokens": completion,
        "total_tokens": total,
    }


def get_quota_config(db: Session) -> Dict[str, Any]:
    default_quota = max(0.0, float(get_value(db, "quota_default_cny") or 0))
    input_price = max(0.0, float(get_value(db, "quota_input_price_cny_per_million") or 0))
    output_price = max(0.0, float(get_value(db, "quota_output_price_cny_per_million") or 0))
    return {
        "enabled": bool(get_value(db, "quota_enabled")),
        "default_quota_cny": default_quota,
        "input_price_cny_per_million": input_price,
        "output_price_cny_per_million": output_price,
    }


def get_user_quota_row(db: Session, user_id: int, create: bool = False) -> Optional[UserQuota]:
    row = db.get(UserQuota, user_id)
    if row is None and create:
        row = UserQuota(user_id=user_id, quota_cny=None, used_cny=0.0)
        db.add(row)
        db.flush()
    return row


def status_for_user(db: Session, user: User) -> Dict[str, Any]:
    cfg = get_quota_config(db)
    row = get_user_quota_row(db, user.id)
    used = round(float(row.used_cny or 0) if row is not None else 0.0, 6)
    custom = row.quota_cny if row is not None else None
    quota = round(float(custom), 6) if custom is not None else cfg["default_quota_cny"]
    remaining = round(max(0.0, quota - used), 6)
    exceeded = bool(cfg["enabled"] and used >= quota - 1e-9)
    return {
        "enabled": cfg["enabled"],
        "quota_cny": quota,
        "custom_quota_cny": custom,
        "default_quota_cny": cfg["default_quota_cny"],
        "used_cny": used,
        "remaining_cny": remaining,
        "exceeded": exceeded,
        "input_price_cny_per_million": cfg["input_price_cny_per_million"],
        "output_price_cny_per_million": cfg["output_price_cny_per_million"],
    }


def ensure_quota_available(db: Session, user_id: Optional[int]) -> None:
    if not user_id:
        return
    user = db.get(User, user_id)
    if user is None:
        return
    st = status_for_user(db, user)
    if st["enabled"] and st["exceeded"]:
        raise QuotaExceededError(
            "AI 批改额度已用完（已用 {} / 额度 {}，按人民币计价）。请联系管理员调整额度或关闭额度限制。".format(
                format_cny(st["used_cny"]), format_cny(st["quota_cny"])
            )
        )


def record_usage(
    db: Session,
    user_id: Optional[int],
    usage: Optional[Dict[str, Any]],
    *,
    source: str = "server",
    model: str = "",
    submission_id: Optional[int] = None,
    result_id: Optional[int] = None,
) -> Dict[str, Any]:
    counts = extract_token_counts(usage)
    cfg = get_quota_config(db)
    cost = round(
        counts["prompt_tokens"] / 1_000_000 * cfg["input_price_cny_per_million"]
        + counts["completion_tokens"] / 1_000_000 * cfg["output_price_cny_per_million"],
        6,
    )
    result = {
        "cost_cny": cost,
        "prompt_tokens": counts["prompt_tokens"],
        "completion_tokens": counts["completion_tokens"],
        "total_tokens": counts["total_tokens"],
        "charged": False,
    }
    if not user_id or db.get(User, user_id) is None:
        return result
    if counts["total_tokens"] <= 0 and cost <= 0:
        return result

    row = get_user_quota_row(db, user_id, create=True)
    assert row is not None
    row.used_cny = round(float(row.used_cny or 0) + cost, 6)
    db.add(
        QuotaUsage(
            user_id=user_id,
            submission_id=submission_id,
            result_id=result_id,
            source=source if source in ("server", "local_sync") else "server",
            model=(model or "")[:64],
            prompt_tokens=counts["prompt_tokens"],
            completion_tokens=counts["completion_tokens"],
            total_tokens=counts["total_tokens"],
            cost_cny=cost,
        )
    )
    db.flush()
    result["charged"] = True
    return result


def set_user_quota(db: Session, user_id: int, quota_cny: Optional[float]) -> UserQuota:
    if quota_cny is not None:
        quota_cny = round(float(quota_cny), 4)
        if math.isnan(quota_cny) or quota_cny < 0 or quota_cny > 1_000_000:
            raise ValueError("额度必须为 0 - 1000000 元之间")
    row = get_user_quota_row(db, user_id, create=True)
    assert row is not None
    row.quota_cny = quota_cny
    return row


def reset_user_usage(db: Session, user_id: int) -> None:
    row = get_user_quota_row(db, user_id)
    if row is not None:
        row.used_cny = 0.0
