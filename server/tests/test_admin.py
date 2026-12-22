import json

from app.database import SessionLocal
from app.models import AuditLog, EssayTask, Klass, Student


def _server_config_payload(cfg, **overrides):
    payload = {
        "app_name": cfg["app_name"],
        "cors_origins": cfg["cors_origins"],
        "max_upload_mb": cfg["max_upload_mb"],
        "access_token_minutes": cfg["access_token_minutes"],
        "refresh_token_days": cfg["refresh_token_days"],
        "registration_require_approval": cfg["registration_require_approval"],
    }
    payload.update(overrides)
    return payload


def test_admin_static_ui_and_root_redirect(client):
    resp = client.get("/admin/", follow_redirects=False)
    assert resp.status_code == 200, resp.text
    assert "杏坛点睛" in resp.text
    assert "/admin/app.js" in resp.text
    js = client.get("/admin/app.js")
    assert js.status_code == 200
    assert "api/admin" in js.text
    root = client.get("/", follow_redirects=False)
    assert root.status_code in (302, 307)
    assert root.headers["location"].endswith("/admin/")


def test_admin_endpoints_require_admin(client, teacher_headers):
    for path in ("/api/admin/overview", "/api/admin/users", "/api/admin/config/llm", "/api/admin/config/server"):
        assert client.get(path, headers=teacher_headers).status_code == 403
        assert client.get(path).status_code == 401


def test_admin_overview_and_lists(client, admin_headers, seed, teacher_headers):
    overview = client.get("/api/admin/overview", headers=admin_headers)
    assert overview.status_code == 200, overview.text
    data = overview.json()
    for key in ("schools", "users", "classes", "students", "rubrics", "audit_logs"):
        assert key in data["counts"]
    assert data["counts"]["classes"] >= 1
    assert data["health"]["status"] == "ok"
    assert "storage_bytes" in data["storage"]

    users = client.get("/api/admin/users", headers=admin_headers)
    assert users.status_code == 200
    seeded = [u for u in users.json() if u["login"] == "teacher"][0]
    assert seeded["school_name"] == "测试中学"
    assert seeded["class_count"] >= 1
    assert seeded["status"] == "active"

    classes = client.get("/api/admin/classes", headers=admin_headers)
    assert classes.status_code == 200
    klass = [c for c in classes.json() if c["id"] == seed["class_id"]][0]
    assert klass["student_count"] == 2
    # teacher sees the same admin list only via admin endpoints; regular class listing stays scoped
    assert client.get("/api/classes", headers=teacher_headers).status_code == 200


def test_registration_approval_flow(client, admin_headers):
    original = client.get("/api/admin/config/server", headers=admin_headers).json()
    payload = _server_config_payload(original, registration_require_approval=True)
    assert client.put("/api/admin/config/server", headers=admin_headers, json=payload).status_code == 200
    try:
        reg = client.post(
            "/api/auth/register",
            json={"name": "待审核老师", "login": "pendingteacher01", "password": "secret123", "school_name": "审核测试中学"},
        )
        assert reg.status_code == 201, reg.text
        body = reg.json()
        assert body["pending"] is True
        assert "access_token" not in body
        assert body["user"]["status"] == "pending"
        user_id = body["user"]["id"]

        denied = client.post("/api/auth/login", json={"login": "pendingteacher01", "password": "secret123"})
        assert denied.status_code == 403
        assert "审核" in denied.json()["detail"]

        pending = client.get("/api/admin/users?status=pending", headers=admin_headers).json()
        assert any(u["id"] == user_id for u in pending)

        approved = client.patch(f"/api/admin/users/{user_id}", headers=admin_headers, json={"status": "active"})
        assert approved.status_code == 200, approved.text
        assert approved.json()["status"] == "active"

        ok_login = client.post("/api/auth/login", json={"login": "pendingteacher01", "password": "secret123"})
        assert ok_login.status_code == 200, ok_login.text

        rejected = client.patch(f"/api/admin/users/{user_id}", headers=admin_headers, json={"status": "rejected"})
        assert rejected.status_code == 200
        assert client.post("/api/auth/login", json={"login": "pendingteacher01", "password": "secret123"}).status_code == 403

        disabled = client.patch(f"/api/admin/users/{user_id}", headers=admin_headers, json={"status": "disabled"})
        assert disabled.status_code == 200
        assert client.post("/api/auth/login", json={"login": "pendingteacher01", "password": "secret123"}).status_code == 403

        deleted = client.delete(f"/api/admin/users/{user_id}", headers=admin_headers)
        assert deleted.status_code == 200
        assert deleted.json()["deleted"] is True
        assert not any(u["id"] == user_id for u in client.get("/api/admin/users?q=pendingteacher01", headers=admin_headers).json())
    finally:
        restore = _server_config_payload(original)
        assert client.put("/api/admin/config/server", headers=admin_headers, json=restore).status_code == 200


def test_admin_user_permissions_and_self_protection(client, admin_headers, seed):
    me = client.post("/api/auth/login", json={"login": "admin", "password": "admin123"}).json()["user"]
    assert client.patch(f"/api/admin/users/{me['id']}", headers=admin_headers, json={"role": "teacher"}).status_code == 400
    assert client.patch(f"/api/admin/users/{me['id']}", headers=admin_headers, json={"status": "disabled"}).status_code == 400
    assert client.delete(f"/api/admin/users/{me['id']}", headers=admin_headers).status_code == 400

    created = client.post(
        "/api/admin/users",
        headers=admin_headers,
        json={"name": "新管理员", "login": "newadmin01", "password": "secret123", "role": "teacher"},
    )
    assert created.status_code == 201, created.text
    uid = created.json()["id"]

    promoted = client.patch(f"/api/admin/users/{uid}", headers=admin_headers, json={"role": "admin"})
    assert promoted.status_code == 200
    assert promoted.json()["role"] == "admin"
    new_login = client.post("/api/auth/login", json={"login": "newadmin01", "password": "secret123"})
    assert new_login.status_code == 200
    new_headers = {"Authorization": "Bearer " + new_login.json()["access_token"]}
    assert client.get("/api/admin/overview", headers=new_headers).status_code == 200

    reset = client.patch(f"/api/admin/users/{uid}", headers=admin_headers, json={"password": "newsecret456", "status": "disabled"})
    assert reset.status_code == 200
    assert client.post("/api/auth/login", json={"login": "newadmin01", "password": "secret123"}).status_code in (401, 403)
    assert client.post("/api/auth/login", json={"login": "newadmin01", "password": "newsecret456"}).status_code == 403

    assert client.patch(f"/api/admin/users/{uid}", headers=admin_headers, json={"role": "superuser"}).status_code == 422
    assert client.patch(f"/api/admin/users/{uid}", headers=admin_headers, json={"status": "weird"}).status_code == 422

    deleted = client.delete(f"/api/admin/users/{uid}", headers=admin_headers)
    assert deleted.status_code == 200
    assert client.post("/api/auth/login", json={"login": "newadmin01", "password": "newsecret456"}).status_code == 401


def test_admin_class_detail_and_delete(client, admin_headers, seed):
    db = SessionLocal()
    try:
        klass = Klass(school_id=seed["school_id"], name="后台删除测试班", grade="七年级", teacher_id=1)
        db.add(klass)
        db.flush()
        student = Student(class_id=klass.id, student_no="901", name="待删除学生")
        db.add(student)
        db.flush()
        task = EssayTask(class_id=klass.id, created_by=1, title="后台删除测试任务", genre="记叙文")
        db.add(task)
        db.commit()
        class_id, student_id = klass.id, student.id
    finally:
        db.close()

    listed = client.get("/api/admin/classes?q=后台删除测试班", headers=admin_headers)
    assert listed.status_code == 200
    assert [c["id"] for c in listed.json()] == [class_id]

    detail = client.get(f"/api/admin/classes/{class_id}", headers=admin_headers)
    assert detail.status_code == 200, detail.text
    data = detail.json()
    assert data["klass"]["name"] == "后台删除测试班"
    assert [s["id"] for s in data["students"]] == [student_id]
    assert len(data["tasks"]) == 1

    # deleting the student via admin endpoint works
    assert client.delete(f"/api/admin/students/{student_id}", headers=admin_headers).status_code == 200

    # deleting the class removes it from admin listing
    assert client.delete(f"/api/admin/classes/{class_id}", headers=admin_headers).status_code == 200
    assert client.get(f"/api/admin/classes/{class_id}", headers=admin_headers).status_code == 404
    assert client.get("/api/admin/classes?q=后台删除测试班", headers=admin_headers).json() == []

    # seeded class is untouched
    assert client.get(f"/api/admin/classes/{seed['class_id']}", headers=admin_headers).status_code == 200


def test_admin_data_clear_requires_confirm(client, admin_headers):
    bad = client.post("/api/admin/data/clear", headers=admin_headers, json={"scope": "classes", "confirm": "清空"})
    assert bad.status_code == 400
    invalid = client.post("/api/admin/data/clear", headers=admin_headers, json={"scope": "unknown", "confirm": "确认清空"})
    assert invalid.status_code == 422
    # seeded class still exists after rejected attempts
    assert client.get("/api/admin/classes", headers=admin_headers).json() != []


def test_admin_llm_config_masks_key_and_restores(client, admin_headers):
    before = client.get("/api/admin/config/llm", headers=admin_headers).json()
    secret = "sk-test-secret-1234567890abcd"
    try:
        updated = client.put(
            "/api/admin/config/llm",
            headers=admin_headers,
            json={
                "provider": "openai",
                "base_url": "https://example.invalid/v1",
                "model": "test-model",
                "api_key": secret,
                "timeout_sec": 30,
                "ocr_provider": "mock",
            },
        )
        assert updated.status_code == 200, updated.text
        data = updated.json()
        assert data["api_key_configured"] is True
        assert data["api_key_masked"] == "sk-****abcd"
        assert secret not in json.dumps(data)
        assert "api_key" not in data
        assert data["provider"] == "openai"
        assert data["model"] == "test-model"

        # leaving api_key empty keeps the stored key
        kept = client.put(
            "/api/admin/config/llm",
            headers=admin_headers,
            json={"provider": "openai", "base_url": "https://example.invalid/v1", "model": "test-model-2", "ocr_provider": "mock"},
        )
        assert kept.status_code == 200
        assert kept.json()["api_key_configured"] is True
        assert kept.json()["api_key_masked"] == "sk-****abcd"

        # audit logs must not contain the raw secret
        logs = client.get("/api/admin/audit-logs?action=admin.update_llm_config", headers=admin_headers).json()
        assert logs and secret not in json.dumps(logs, ensure_ascii=False)

        cleared = client.put(
            "/api/admin/config/llm",
            headers=admin_headers,
            json={"provider": "mock", "base_url": "", "model": "", "clear_api_key": True, "ocr_provider": "mock"},
        )
        assert cleared.status_code == 200
        assert cleared.json()["api_key_configured"] is False
        assert cleared.json()["api_key_masked"] == ""

        test = client.post("/api/admin/config/llm/test", headers=admin_headers)
        assert test.status_code == 200
        assert test.json()["ok"] is True

        bad = client.put("/api/admin/config/llm", headers=admin_headers, json={"provider": "unknown", "ocr_provider": "mock"})
        assert bad.status_code == 422
        missing_url = client.put("/api/admin/config/llm", headers=admin_headers, json={"provider": "openai", "ocr_provider": "mock"})
        assert missing_url.status_code == 422
    finally:
        restore = {
            "provider": before["provider"],
            "base_url": before["base_url"],
            "model": before["model"],
            "timeout_sec": before["timeout_sec"],
            "ocr_provider": before["ocr_provider"],
            "clear_api_key": True,
        }
        assert client.put("/api/admin/config/llm", headers=admin_headers, json=restore).status_code == 200


def test_admin_server_config_persists_and_restores(client, admin_headers):
    original = client.get("/api/admin/config/server", headers=admin_headers).json()
    assert "version" in original
    assert "database_url" in original
    assert "storage_dir" in original
    try:
        payload = _server_config_payload(
            original,
            app_name="杏坛点睛测试",
            max_upload_mb=20,
            access_token_minutes=120,
            registration_require_approval=False,
        )
        updated = client.put("/api/admin/config/server", headers=admin_headers, json=payload)
        assert updated.status_code == 200, updated.text
        data = updated.json()
        assert data["app_name"] == "杏坛点睛测试"
        assert data["max_upload_mb"] == 20
        assert data["access_token_minutes"] == 120
        assert data["registration_require_approval"] is False

        fetched = client.get("/api/admin/config/server", headers=admin_headers).json()
        assert fetched["app_name"] == "杏坛点睛测试"
        assert fetched["max_upload_mb"] == 20

        invalid = client.put("/api/admin/config/server", headers=admin_headers, json={**payload, "max_upload_mb": 0})
        assert invalid.status_code == 422
    finally:
        restore = _server_config_payload(original)
        assert client.put("/api/admin/config/server", headers=admin_headers, json=restore).status_code == 200
        final = client.get("/api/admin/config/server", headers=admin_headers).json()
        assert final["app_name"] == original["app_name"]
        assert final["registration_require_approval"] == original["registration_require_approval"]
