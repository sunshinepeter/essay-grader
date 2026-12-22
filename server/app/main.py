import os
import re

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from .config import settings
from .database import init_db
from .routers import admin, auth, classes, corrections, exports, rubrics, stats, submissions, tasks


def create_app() -> FastAPI:
    os.makedirs(os.path.join(settings.storage_dir, "exports"), exist_ok=True)
    os.makedirs(os.path.join(settings.storage_dir, "submissions"), exist_ok=True)
    app = FastAPI(title=settings.app_name, version="0.2.0")
    origins = [o.strip() for o in settings.cors_origins.split(",")] if settings.cors_origins else ["*"]
    app.add_middleware(
        CORSMiddleware,
        allow_origins=origins,
        allow_credentials=False,
        allow_methods=["*"],
        allow_headers=["*"],
    )
    init_db()
    for module in (auth, admin, classes, rubrics, tasks, submissions, corrections, exports, stats):
        app.include_router(module.router)

    @app.get("/api/health")
    def health():
        return {
            "status": "ok",
            "app": settings.app_name,
            "llm_provider": settings.llm_provider,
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
