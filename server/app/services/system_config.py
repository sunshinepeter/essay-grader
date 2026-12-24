from typing import Any, Dict

from sqlalchemy.orm import Session

from ..config import settings
from ..models import SystemSetting

LLM_KEYS = (
    "llm_provider",
    "llm_base_url",
    "llm_api_key",
    "llm_model",
    "llm_timeout_sec",
    "ocr_provider",
)
SERVER_KEYS = (
    "app_name",
    "cors_origins",
    "max_upload_mb",
    "access_token_minutes",
    "refresh_token_days",
    "registration_require_approval",
)
QUOTA_KEYS = (
    "quota_enabled",
    "quota_default_cny",
    "quota_input_price_cny_per_million",
    "quota_output_price_cny_per_million",
)
EDITABLE_KEYS = LLM_KEYS + SERVER_KEYS + QUOTA_KEYS


def get_value(db: Session, key: str) -> Any:
    row = db.get(SystemSetting, key)
    if row is not None:
        return row.value
    return getattr(settings, key)


def set_values(db: Session, values: Dict[str, Any]) -> None:
    for key, value in values.items():
        if key not in EDITABLE_KEYS:
            continue
        setattr(settings, key, value)
        row = db.get(SystemSetting, key)
        if row is None:
            db.add(SystemSetting(key=key, value=value))
        else:
            row.value = value


def apply_saved_settings(db: Session) -> None:
    for row in db.query(SystemSetting).filter(SystemSetting.key.in_(EDITABLE_KEYS)).all():
        setattr(settings, row.key, row.value)
