from functools import lru_cache
from typing import Optional

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="EG_", env_file=".env", extra="ignore")

    app_name: str = "EssayGrader API"
    database_url: str = "sqlite:///./essay_grader.db"
    jwt_secret: str = "dev-secret-change-me-in-production"
    jwt_algorithm: str = "HS256"
    access_token_minutes: int = 240
    refresh_token_days: int = 14

    storage_dir: str = "./storage"
    max_upload_mb: int = 15

    # AI providers: mock | openai (OpenAI-compatible /chat/completions)
    llm_provider: str = "mock"
    llm_base_url: str = "https://api.openai.com/v1"
    llm_api_key: str = ""
    llm_model: str = "gpt-4o-mini"
    llm_timeout_sec: int = 60

    # OCR providers: mock (returns a sample essay) | openai_vision (vision chat model)
    ocr_provider: str = "mock"

    # New self-registered accounts stay pending until an admin approves them.
    registration_require_approval: bool = True

    # RMB token quota (admin-configurable at runtime through system_settings).
    quota_enabled: bool = False
    quota_default_cny: float = 10.0
    quota_input_price_cny_per_million: float = 2.0
    quota_output_price_cny_per_million: float = 8.0

    # Optional explicit path to a CJK-capable .ttf/.ttc font for PDF export
    pdf_font_path: str = ""

    cors_origins: str = "*"


@lru_cache()
def get_settings() -> Settings:
    return Settings()


settings = get_settings()
