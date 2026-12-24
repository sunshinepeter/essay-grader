import time

import pytest

from app.ai.pipeline import run_correction_pipeline
from app.ai.providers import MockLLMProvider
from app.database import SessionLocal
from app.models import EssayTask, QuotaUsage, RubricTemplate, Submission, User
from app.services.quota import record_usage

SAMPLE_ESSAY = "我的暑假\n今年暑假，我回到了乡下奶奶家。那里的天很蓝，水很清。\n我因该多帮奶奶做家务。"


def _config_payload(cfg, **overrides):
    payload = {
        "enabled": cfg["enabled"],
        "default_quota_cny": cfg["default_quota_cny"],
        "input_price_cny_per_million": cfg["input_price_cny_per_million"],
        "output_price_cny_per_million": cfg["output_price_cny_per_million"],
    }
    payload.update(overrides)
    return payload


def _user_id(client, admin_headers, login):
    users = client.get("/api/admin/users", headers=admin_headers).json()
    return next(u["id"] for u in users if u["login"] == login)


@pytest.fixture
def quota_env(client, admin_headers):
    original = client.get("/api/admin/config/quota", headers=admin_headers).json()
    teacher_id = _user_id(client, admin_headers, "teacher")
    teacher2_id = _user_id(client, admin_headers, "teacher2")
    for uid in (teacher_id, teacher2_id):
        client.put(
            f"/api/admin/users/{uid}/quota",
            headers=admin_headers,
            json={"quota_cny": None, "reset_used": True},
        )
    state = {"teacher_id": teacher_id, "teacher2_id": teacher2_id}

    def configure(**overrides):
        resp = client.put(
            "/api/admin/config/quota",
            headers=admin_headers,
            json=_config_payload(original, **overrides),
        )
        assert resp.status_code == 200, resp.text
        return resp.json()

    state["configure"] = configure
    try:
        yield state
    finally:
        restore = _config_payload(original)
        assert client.put("/api/admin/config/quota", headers=admin_headers, json=restore).status_code == 200
        for uid in (teacher_id, teacher2_id):
            assert (
                client.put(
                    f"/api/admin/users/{uid}/quota",
                    headers=admin_headers,
                    json={"quota_cny": None, "reset_used": True},
                ).status_code
                == 200
            )


def _create_submission(client, teacher_headers, seed, title):
    task = client.post(
        "/api/tasks",
        headers=teacher_headers,
        json={"class_id": seed["class_id"], "title": title, "genre": "记叙文"},
    )
    assert task.status_code == 201, task.text
    sub = client.post(
        "/api/submissions",
        headers=teacher_headers,
        json={"task_id": task.json()["id"], "student_id": seed["student_ids"][0], "text": SAMPLE_ESSAY},
    )
    assert sub.status_code == 201, sub.text
    return sub.json()["id"]


def test_quota_admin_config_and_per_user_override(client, admin_headers, teacher_headers, quota_env):
    assert client.get("/api/admin/config/quota", headers=teacher_headers).status_code == 403
    assert client.get("/api/quota/me").status_code == 401

    cfg = quota_env["configure"](
        enabled=True,
        default_quota_cny=12.5,
        input_price_cny_per_million=2.0,
        output_price_cny_per_million=8.0,
    )
    assert cfg["enabled"] is True
    assert cfg["default_quota_cny"] == 12.5
    assert cfg["input_price_cny_per_million"] == 2.0
    assert cfg["output_price_cny_per_million"] == 8.0
    assert cfg["updated_at"]

    status = client.get("/api/quota/me", headers=teacher_headers).json()
    assert status["enabled"] is True
    assert status["quota_cny"] == 12.5
    assert status["custom_quota_cny"] is None
    assert status["remaining_cny"] == 12.5
    assert status["exceeded"] is False

    tid = quota_env["teacher_id"]
    updated = client.put(
        f"/api/admin/users/{tid}/quota", headers=admin_headers, json={"quota_cny": 3.25}
    )
    assert updated.status_code == 200, updated.text
    data = updated.json()
    assert data["quota_cny"] == 3.25
    assert data["effective_quota_cny"] == 3.25
    assert data["used_cny"] == 0
    assert data["remaining_cny"] == 3.25
    status = client.get("/api/quota/me", headers=teacher_headers).json()
    assert status["quota_cny"] == 3.25
    assert status["custom_quota_cny"] == 3.25

    reset = client.put(
        f"/api/admin/users/{tid}/quota", headers=admin_headers, json={"quota_cny": None}
    )
    assert reset.status_code == 200
    assert reset.json()["quota_cny"] is None
    assert reset.json()["effective_quota_cny"] == 12.5

    assert (
        client.put(
            f"/api/admin/users/{tid}/quota", headers=admin_headers, json={"quota_cny": -1}
        ).status_code
        == 422
    )


def test_quota_cost_and_enforcement_on_server_correction(client, admin_headers, teacher_headers, seed, quota_env):
    quota_env["configure"](enabled=True, default_quota_cny=10, input_price_cny_per_million=2, output_price_cny_per_million=8)
    tid = quota_env["teacher_id"]
    db = SessionLocal()
    try:
        charge = record_usage(
            db,
            tid,
            {"prompt_tokens": 500_000, "completion_tokens": 250_000},
            source="server",
            model="test-model",
        )
        db.commit()
    finally:
        db.close()
    assert charge["charged"] is True
    assert charge["cost_cny"] == 3.0
    status = client.get("/api/quota/me", headers=teacher_headers).json()
    assert status["used_cny"] == 3.0
    assert status["remaining_cny"] == 7.0

    # Setting the quota equal to usage exhausts the user's quota immediately.
    resp = client.put(f"/api/admin/users/{tid}/quota", headers=admin_headers, json={"quota_cny": 3.0})
    assert resp.status_code == 200
    status = client.get("/api/quota/me", headers=teacher_headers).json()
    assert status["exceeded"] is True
    assert status["remaining_cny"] == 0

    sub_id = _create_submission(client, teacher_headers, seed, "额度耗尽测试")
    blocked = client.post(f"/api/submissions/{sub_id}/correct", headers=teacher_headers)
    assert blocked.status_code == 402, blocked.text
    assert "额度" in blocked.json()["detail"]

    # Turning quota control off unblocks corrections.
    quota_env["configure"](enabled=False, default_quota_cny=10, input_price_cny_per_million=2, output_price_cny_per_million=8)
    allowed = client.post(f"/api/submissions/{sub_id}/correct", headers=teacher_headers)
    assert allowed.status_code == 202, allowed.text
    job_id = allowed.json()["id"]
    deadline = time.time() + 10
    while time.time() < deadline:
        job = client.get(f"/api/jobs/{job_id}", headers=teacher_headers).json()
        if job["status"] in ("succeeded", "failed"):
            assert job["status"] == "succeeded", job
            break
        time.sleep(0.05)


def test_pipeline_bills_rmb_cost_from_token_usage(client, admin_headers, teacher_headers, seed, quota_env):
    quota_env["configure"](enabled=True, default_quota_cny=100, input_price_cny_per_million=2, output_price_cny_per_million=8)
    tid = quota_env["teacher_id"]
    sub_id = _create_submission(client, teacher_headers, seed, "流水计费测试")

    class FakeProvider:
        def correct(self, payload):
            result, _ = MockLLMProvider().correct(payload)
            return result, {
                "prompt_tokens": 1_000_000,
                "completion_tokens": 500_000,
                "total_tokens": 1_500_000,
                "provider": "fake-model",
            }

    db = SessionLocal()
    try:
        sub = db.get(Submission, sub_id)
        task = db.get(EssayTask, sub.task_id)
        rubric = db.get(RubricTemplate, task.rubric_id) if task.rubric_id else None
        result = run_correction_pipeline(db, sub, task, rubric, provider=FakeProvider(), user_id=tid)
        assert result.token_usage["cost_cny"] == 6.0
        assert result.token_usage["quota_charged"] is True
        assert result.token_usage["billed_to"] == tid
        rows = db.query(QuotaUsage).filter(QuotaUsage.result_id == result.id).all()
        assert len(rows) == 1
        assert rows[0].source == "server"
        assert rows[0].total_tokens == 1_500_000
        assert rows[0].cost_cny == 6.0
    finally:
        db.close()

    status = client.get("/api/quota/me", headers=teacher_headers).json()
    assert status["used_cny"] == 6.0
    assert status["remaining_cny"] == 94.0
    fetched = client.get(f"/api/submissions/{sub_id}/result", headers=teacher_headers).json()
    assert fetched["token_usage"]["cost_cny"] == 6.0
    assert fetched["token_usage"]["quota_charged"] is True

    usages = client.get("/api/admin/quota/usages", headers=admin_headers, params={"user_id": tid}).json()
    assert any(u["result_id"] == fetched["id"] and u["cost_cny"] == 6.0 for u in usages)


def test_sync_bills_local_usage_once(client, admin_headers, teacher2_headers, quota_env):
    quota_env["configure"](enabled=True, default_quota_cny=100, input_price_cny_per_million=2, output_price_cny_per_million=8)
    tid2 = quota_env["teacher2_id"]
    payload = {
        "classes": [{"client_id": -101, "name": "额度测试同步班", "grade": "八年级"}],
        "students": [{"client_id": -102, "class_client_id": -101, "student_no": "01", "name": "额度学生"}],
        "tasks": [
            {
                "client_id": -103,
                "class_client_id": -101,
                "title": "《本地额度测试》",
                "grade": "八年级",
                "genre": "记叙文",
            }
        ],
        "submissions": [
            {
                "client_id": -104,
                "task_client_id": -103,
                "student_client_id": -102,
                "student_name": "额度学生",
                "student_no": "01",
                "source_type": "text",
                "raw_text": SAMPLE_ESSAY,
                "clean_text": SAMPLE_ESSAY,
                "status": "corrected",
                "result": {
                    "version": 1,
                    "ai_result": {
                        "scores": {"content": {"score": 35, "max": 40, "comment": "", "evidence": []}},
                        "summary": "本地 AI 总评",
                        "strengths": [],
                        "improvements": [],
                        "next_steps": "",
                    },
                    "teacher_result": None,
                    "model": "deepseek-chat",
                    "prompt_version": "direct-v1",
                    "token_usage": {
                        "prompt_tokens": 1_000_000,
                        "completion_tokens": 500_000,
                        "total_tokens": 1_500_000,
                        "provider": "deepseek-chat",
                    },
                    "annotations": [],
                },
            }
        ],
    }
    first = client.post("/api/sync", headers=teacher2_headers, json=payload)
    assert first.status_code == 200, first.text
    status = client.get("/api/quota/me", headers=teacher2_headers).json()
    assert status["used_cny"] == 6.0
    assert status["remaining_cny"] == 94.0

    sub_id = first.json()["submissions"][0]["server_id"]
    result = client.get(f"/api/submissions/{sub_id}/result", headers=teacher2_headers).json()
    assert result["token_usage"]["cost_cny"] == 6.0
    assert result["token_usage"]["quota_charged"] is True

    second = client.post("/api/sync", headers=teacher2_headers, json=payload)
    assert second.status_code == 200, second.text
    status = client.get("/api/quota/me", headers=teacher2_headers).json()
    assert status["used_cny"] == 6.0

    db = SessionLocal()
    try:
        rows = db.query(QuotaUsage).filter(QuotaUsage.user_id == tid2, QuotaUsage.source == "local_sync").all()
        assert len(rows) == 1
        assert rows[0].cost_cny == 6.0
    finally:
        db.close()
