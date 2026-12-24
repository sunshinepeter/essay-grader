import os
import re

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, RedirectResponse
from fastapi.staticfiles import StaticFiles

from .config import settings
from .database import SessionLocal, init_db
from .routers import admin, auth, classes, corrections, exports, quota, rubrics, stats, submissions, sync, tasks
from .services.quota import QuotaExceededError
from .services.system_config import apply_saved_settings

ADMIN_UI_DIR = os.path.join(os.path.dirname(__file__), "admin_ui")


def create_app() -> FastAPI:
    os.makedirs(os.path.join(settings.storage_dir, "exports"), exist_ok=True)
    os.makedirs(os.path.join(settings.storage_dir, "submissions"), exist_ok=True)
    app = FastAPI(title=settings.app_name, version="0.4.0")

    @app.exception_handler(QuotaExceededError)
    async def quota_exceeded_handler(_request: Request, exc: QuotaExceededError):
        return JSONResponse(status_code=402, content={"detail": str(exc)})

    init_db()
    db = SessionLocal()
    try:
        apply_saved_settings(db)
    finally:
        db.close()
    origins = [o.strip() for o in settings.cors_origins.split(",")] if settings.cors_origins else ["*"]
    app.add_middleware(
        CORSMiddleware,
        allow_origins=origins,
        allow_credentials=False,
        allow_methods=["*"],
        allow_headers=["*"],
    )
    for module in (auth, admin, classes, rubrics, tasks, submissions, corrections, exports, stats, sync, quota):
        app.include_router(module.router)

    if os.path.isdir(ADMIN_UI_DIR):
        app.mount("/admin", StaticFiles(directory=ADMIN_UI_DIR, html=True), name="admin-ui")

    @app.get("/", include_in_schema=False)
    def root():
        return RedirectResponse(url="/admin/")

    @app.get("/api/health")
    def health():
        return {
            "status": "ok",
            "app": settings.app_name,
            "llm_provider": settings.llm_provider,
            "llm_model": settings.llm_model,
            "ocr_provider": settings.ocr_provider,
        }

    @app.get("/api/uploads/endpoint")
    def uploads_endpoint():
        # Serveo's free HTTP tunnel drops request bodies over 64KB, so image uploads go through a secondary tunnel.
        url = ""
        try:
            with open("/tmp/essaygrader-upload-url", "r") as f:
                url = f.read().strip()
        except OSError:
            url = ""
        if not re.match(r"^https://[a-z0-9-]+\.(run\.pinggy-free\.link|free\.pinggy\.net|pinggy\.link)$", url):
            url = ""
        return {"base_url": url or None}

    return app


app = create_app()
