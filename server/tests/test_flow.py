import io
import time

SAMPLE_ESSAY = (
    "我的暑假\n"
    "今年暑假，我回到了乡下奶奶家。那里的天很蓝，水很清。\n"
    "我和小伙伴们在河边玩耍，然后捉迷藏，然后在夕阳下回家。\n"
    "奶奶做的饭菜很香，我因该多帮奶奶做家务。\n"
    "这个暑假让我很难忘"
)


def _wait_job(client, headers, job_id, timeout=10.0):
    deadline = time.time() + timeout
    body = None
    while time.time() < deadline:
        resp = client.get("/api/jobs/{}".format(job_id), headers=headers)
        assert resp.status_code == 200, resp.text
        body = resp.json()
        if body["status"] in ("succeeded", "failed"):
            return body
        time.sleep(0.05)
    return body


def test_health(client):
    resp = client.get("/api/health")
    assert resp.status_code == 200
    assert resp.json()["status"] == "ok"


def test_auth_login_me_refresh(client, seed):
    assert client.get("/api/auth/me").status_code == 401
    assert client.post("/api/auth/login", json={"login": "teacher", "password": "wrong"}).status_code == 401

    resp = client.post("/api/auth/login", json={"login": "teacher", "password": "teacher123"})
    assert resp.status_code == 200
    data = resp.json()
    assert data["user"]["login"] == "teacher"
    assert data["user"]["role"] == "teacher"
    headers = {"Authorization": "Bearer " + data["access_token"]}

    me = client.get("/api/auth/me", headers=headers)
    assert me.status_code == 200
    assert me.json()["name"] == "张老师"

    refreshed = client.post("/api/auth/refresh", json={"refresh_token": data["refresh_token"]})
    assert refreshed.status_code == 200
    assert refreshed.json()["access_token"]

    # access token cannot be used as refresh token
    bad = client.post("/api/auth/refresh", json={"refresh_token": data["access_token"]})
    assert bad.status_code == 401
    assert client.get("/api/auth/me", headers={"Authorization": "Bearer invalid.token.value"}).status_code == 401


def test_admin_users(client, admin_headers, teacher_headers):
    assert client.get("/api/admin/users", headers=teacher_headers).status_code == 403
    users = client.get("/api/admin/users", headers=admin_headers)
    assert users.status_code == 200
    assert len(users.json()) >= 3

    resp = client.post(
        "/api/admin/users",
        headers=admin_headers,
        json={"login": "newteacher", "password": "pass1234", "name": "新老师", "role": "teacher"},
    )
    assert resp.status_code == 201, resp.text
    dup = client.post(
        "/api/admin/users",
        headers=admin_headers,
        json={"login": "newteacher", "password": "pass1234", "name": "新老师", "role": "teacher"},
    )
    assert dup.status_code == 409
    bad_role = client.post(
        "/api/admin/users",
        headers=admin_headers,
        json={"login": "weird", "password": "pass1234", "name": "怪角色", "role": "student"},
    )
    assert bad_role.status_code == 422


def test_classes_students_and_csv_import(client, seed, teacher_headers):
    classes = client.get("/api/classes", headers=teacher_headers)
    assert classes.status_code == 200
    assert any(c["id"] == seed["class_id"] and c["student_count"] == 2 for c in classes.json())

    created = client.post("/api/classes", headers=teacher_headers, json={"name": "初二(4)班", "grade": "八年级"})
    assert created.status_code == 201
    new_class_id = created.json()["id"]

    csv_content = "学号,姓名\n101,赵一\n102,钱二\n103,孙三\n".encode("utf-8-sig")
    imp = client.post(
        "/api/classes/{}/students/import".format(new_class_id),
        headers=teacher_headers,
        files={"file": ("students.csv", io.BytesIO(csv_content), "text/csv")},
    )
    assert imp.status_code == 200, imp.text
    assert imp.json() == {"created": 3, "updated": 0, "total": 3}

    csv_update = "学号,姓名\n101,赵一一\n102,钱二\n".encode("utf-8-sig")
    imp2 = client.post(
        "/api/classes/{}/students/import".format(new_class_id),
        headers=teacher_headers,
        files={"file": ("students.csv", io.BytesIO(csv_update), "text/csv")},
    )
    assert imp2.json() == {"created": 0, "updated": 2, "total": 2}

    listed = client.get("/api/classes/{}/students".format(new_class_id), headers=teacher_headers)
    assert listed.status_code == 200
    names = [s["name"] for s in listed.json()]
    assert names == ["赵一一", "钱二", "孙三"]

    added = client.post(
        "/api/classes/{}/students".format(new_class_id),
        headers=teacher_headers,
        json={"student_no": "104", "name": "李四"},
    )
    assert added.status_code == 201


def test_rubrics_create_and_validation(client, seed, teacher_headers):
    rows = client.get("/api/rubrics", headers=teacher_headers)
    assert rows.status_code == 200
    assert any(r["id"] == seed["rubric_id"] for r in rows.json())

    bad = client.post(
        "/api/rubrics",
        headers=teacher_headers,
        json={
            "name": "坏模板",
            "dimensions": [
                {"key": "a", "name": "A", "max_score": 10},
                {"key": "a", "name": "A2", "max_score": 10},
            ],
        },
    )
    assert bad.status_code == 422

    ok = client.post(
        "/api/rubrics",
        headers=teacher_headers,
        json={
            "name": "三项模板",
            "grade": "七年级",
            "genre": "记叙文",
            "dimensions": [
                {"key": "content", "name": "内容", "max_score": 40},
                {"key": "language", "name": "语言", "max_score": 40},
                {"key": "structure", "name": "结构", "max_score": 20},
            ],
        },
    )
    assert ok.status_code == 201, ok.text
    assert len(ok.json()["dimensions"]) == 3


def test_task_create_list_patch(client, seed, teacher_headers):
    created = client.post(
        "/api/tasks",
        headers=teacher_headers,
        json={"class_id": seed["class_id"], "title": "《我的暑假》", "genre": "记叙文", "word_limit": 600},
    )
    assert created.status_code == 201, created.text
    task = created.json()
    assert task["rubric_id"] == seed["rubric_id"]
    assert task["grade"] == "八年级"

    listed = client.get("/api/tasks", headers=teacher_headers, params={"class_id": seed["class_id"]})
    assert listed.status_code == 200
    assert any(t["id"] == task["id"] for t in listed.json())

    patched = client.patch("/api/tasks/{}".format(task["id"]), headers=teacher_headers, json={"word_limit": 800})
    assert patched.status_code == 200
    assert patched.json()["word_limit"] == 800

    detail = client.get("/api/tasks/{}".format(task["id"]), headers=teacher_headers)
    assert detail.status_code == 200
    assert detail.json()["submission_count"] == 0


def test_authz_isolation(client, seed, teacher_headers, teacher2_headers, outsider_headers):
    assert client.get("/api/classes/{}/students".format(seed["class_id"]), headers=teacher2_headers).status_code == 403
    assert client.get("/api/classes/{}/students".format(seed["class_id"]), headers=outsider_headers).status_code == 404
    assert client.get("/api/classes/{}/students".format(seed["class_id"]), headers=teacher_headers).status_code == 200
    assert client.get("/api/classes/999999/students", headers=teacher_headers).status_code == 404


def test_full_correction_review_export_flow(client, seed, teacher_headers, teacher2_headers):
    task_resp = client.post(
        "/api/tasks",
        headers=teacher_headers,
        json={"class_id": seed["class_id"], "title": "《我的暑假》正式批改", "genre": "记叙文", "word_limit": 600},
    )
    assert task_resp.status_code == 201
    task_id = task_resp.json()["id"]
    student_id = seed["student_ids"][0]

    # create submission
    sub_resp = client.post(
        "/api/submissions",
        headers=teacher_headers,
        json={"task_id": task_id, "student_id": student_id, "text": SAMPLE_ESSAY},
    )
    assert sub_resp.status_code == 201, sub_resp.text
    sub = sub_resp.json()
    assert sub["status"] == "pending"
    assert sub["student_name"] == "王小明"
    sub_id = sub["id"]

    # cannot review before correction
    early = client.patch(
        "/api/submissions/{}/review".format(sub_id),
        headers=teacher_headers,
        json={"annotations": [], "scores": {}},
    )
    assert early.status_code == 409
    assert client.get("/api/submissions/{}/result".format(sub_id), headers=teacher_headers).status_code == 404

    # run correction
    started = client.post("/api/submissions/{}/correct".format(sub_id), headers=teacher_headers)
    assert started.status_code == 202, started.text
    job_id = started.json()["id"]

    job = _wait_job(client, teacher_headers, job_id)
    assert job["status"] == "succeeded", job
    assert job["finished_at"] is not None

    # teacher2 cannot inspect this job/submission
    assert client.get("/api/jobs/{}".format(job_id), headers=teacher2_headers).status_code == 403

    result_resp = client.get("/api/submissions/{}/result".format(sub_id), headers=teacher_headers)
    assert result_resp.status_code == 200, result_resp.text
    result = result_resp.json()
    ai = result["ai_result"]

    # scores: text source -> handwriting dimension dropped, total clamped to rubric max
    assert set(ai["scores"].keys()) == {"content", "structure", "language", "mechanics"}
    assert ai["total_max"] == 90.0
    for key, item in ai["scores"].items():
        assert 0 <= item["score"] <= item["max"]
    assert ai["total_score"] == round(sum(v["score"] for v in ai["scores"].values()), 1)
    assert ai["summary"]

    # annotations: non-empty, quotes exist in original text (anti-hallucination), types found by mock
    anns = result["annotations"]
    assert len(anns) >= 2
    raw_no_ws = "".join(SAMPLE_ESSAY.split())
    for a in anns:
        assert "".join(a["quote"].split()) in raw_no_ws
        assert a["source"] == "ai"
        assert a["status"] == "pending"
    types = {a["type"] for a in anns}
    assert "错别字" in types
    assert "标点" in types

    sub_after = client.get("/api/submissions/{}".format(sub_id), headers=teacher_headers).json()
    assert sub_after["status"] == "corrected"

    # review: keep first AI annotation edited, delete the rest, add teacher annotation, override + out-of-range score
    keep = anns[0]
    scores_payload = {}
    for key, item in ai["scores"].items():
        scores_payload[key] = {"score": item["score"], "max": item["max"], "comment": "教师确认"}
    first_key = next(k for k in scores_payload if k != "content")
    scores_payload[first_key]["score"] = 999  # must be clamped to max
    scores_payload["content"]["score"] = 25

    review_payload = {
        "annotations": [
            {
                "id": keep["id"],
                "sentence_id": keep["sentence_id"],
                "quote": keep["quote"],
                "type": keep["type"],
                "severity": "warning",
                "problem": "教师改写后的问题描述",
                "suggestion": "教师改写后的建议",
                "revised": "教师修改示例",
                "status": "edited",
            },
            {
                "sentence_id": "p1-s1",
                "quote": "今年暑假，我回到了乡下奶奶家。",
                "type": "修辞建议",
                "severity": "suggestion",
                "problem": "开头可以更有画面感",
                "suggestion": "加入景物或声音描写",
                "revised": "蝉鸣声里，我回到了乡下奶奶家。",
                "status": "accepted",
            },
        ],
        "scores": scores_payload,
        "summary": "教师总评：叙事完整，注意错别字。",
        "strengths": ["情感真实"],
        "improvements": ["消灭错别字"],
        "next_steps": "每天练字十分钟",
    }
    reviewed = client.patch("/api/submissions/{}/review".format(sub_id), headers=teacher_headers, json=review_payload)
    assert reviewed.status_code == 200, reviewed.text
    rv = reviewed.json()
    tr = rv["teacher_result"]
    assert tr["scores"][first_key]["score"] == tr["scores"][first_key]["max"]
    assert tr["scores"]["content"]["score"] == 25
    assert tr["total_score"] == round(sum(v["score"] for v in tr["scores"].values()), 1)
    assert rv["final_score"] == tr["total_score"]
    assert rv["reviewed_by"] is not None and rv["reviewed_at"] is not None

    rv_anns = rv["annotations"]
    assert len(rv_anns) == 2
    edited = next(a for a in rv_anns if a["id"] == keep["id"])
    assert edited["status"] == "edited"
    assert edited["source"] == "ai"
    assert edited["problem"] == "教师改写后的问题描述"
    new_ann = next(a for a in rv_anns if a["id"] != keep["id"])
    assert new_ann["source"] == "teacher"
    assert new_ann["quote"] == "今年暑假，我回到了乡下奶奶家。"

    sub_reviewed = client.get("/api/submissions/{}".format(sub_id), headers=teacher_headers).json()
    assert sub_reviewed["status"] == "reviewed"

    task_detail = client.get("/api/tasks/{}".format(task_id), headers=teacher_headers).json()
    assert task_detail["submission_count"] == 1
    assert task_detail["reviewed_count"] == 1

    # exports: pdf
    pdf_resp = client.post("/api/exports", headers=teacher_headers, json={"export_type": "pdf", "submission_id": sub_id})
    assert pdf_resp.status_code == 201, pdf_resp.text
    pdf_out = pdf_resp.json()
    assert pdf_out["download_url"].endswith("/download")
    pdf_file = client.get(pdf_out["download_url"], headers=teacher_headers)
    assert pdf_file.status_code == 200
    assert pdf_file.headers["content-type"].startswith("application/pdf")
    assert pdf_file.content[:5] == b"%PDF-"
    assert len(pdf_file.content) > 3000
    # outsiders cannot download
    assert client.get(pdf_out["download_url"], headers=teacher2_headers).status_code == 200  # same school export visible
    assert client.get(pdf_out["download_url"]).status_code == 401

    # exports: csv
    csv_resp = client.post("/api/exports", headers=teacher_headers, json={"export_type": "csv", "task_id": task_id})
    assert csv_resp.status_code == 201, csv_resp.text
    csv_file = client.get(csv_resp.json()["download_url"], headers=teacher_headers)
    assert csv_file.status_code == 200
    csv_text = csv_file.content.decode("utf-8-sig")
    assert "王小明" in csv_text
    assert "李小红" in csv_text  # unsubmitted students still listed
    assert "维度-内容立意" in csv_text
    assert "教师总评" not in csv_text  # csv is a grade sheet, not a report
    assert str(tr["total_score"]) in csv_text

    assert client.post("/api/exports", headers=teacher_headers, json={"export_type": "pdf"}).status_code == 422
    assert client.post("/api/exports", headers=teacher_headers, json={"export_type": "csv"}).status_code == 422
    assert client.post("/api/exports", headers=teacher_headers, json={"export_type": "xml"}).status_code == 422

    # stats
    stats_resp = client.get("/api/stats/tasks/{}".format(task_id), headers=teacher_headers)
    assert stats_resp.status_code == 200, stats_resp.text
    st = stats_resp.json()
    assert st["submission_count"] == 1
    assert st["reviewed_count"] == 1
    assert st["avg_percent"] is not None
    assert sum(st["distribution"].values()) == 1
    assert any(d["key"] == "content" for d in st["dimensions"])
    assert st["annotation_types"].get("修辞建议") == 1
    assert st["annotation_types"].get("错别字") is None or st["annotation_types"].get("错别字", 0) in (0, 1)

    cls_stats = client.get("/api/stats/classes/{}".format(seed["class_id"]), headers=teacher_headers)
    assert cls_stats.status_code == 200
    cs = cls_stats.json()
    assert cs["task_count"] >= 1
    assert cs["scored_count"] >= 1
    assert any(t["task_id"] == task_id for t in cs["tasks"])
    assert client.get("/api/stats/classes/{}".format(seed["class_id"]), headers=teacher2_headers).status_code == 403


def test_image_upload_ocr_and_handwriting_dimension(client, seed, teacher_headers):
    task_resp = client.post(
        "/api/tasks",
        headers=teacher_headers,
        json={"class_id": seed["class_id"], "title": "《我的暑假》手写版", "genre": "记叙文", "word_limit": 600},
    )
    task_id = task_resp.json()["id"]
    student_id = seed["student_ids"][1]

    # create a submission with text first? For image flow, create via text then... use OCR-only path:
    # SubmissionCreate requires text, so use a minimal placeholder then replace via OCR.
    sub_resp = client.post(
        "/api/submissions",
        headers=teacher_headers,
        json={"task_id": task_id, "student_id": student_id, "text": "占位"},
    )
    assert sub_resp.status_code == 201
    sub_id = sub_resp.json()["id"]

    fake_png = b"\x89PNG\r\n\x1a\n" + b"0" * 256
    up = client.post(
        "/api/submissions/{}/images".format(sub_id),
        headers=teacher_headers,
        files={"file": ("page1.png", io.BytesIO(fake_png), "image/png")},
    )
    assert up.status_code == 200, up.text
    assert up.json()["source_type"] == "both"
    assert len(up.json()["image_keys"]) == 1

    bad_ext = client.post(
        "/api/submissions/{}/images".format(sub_id),
        headers=teacher_headers,
        files={"file": ("page1.exe", io.BytesIO(fake_png), "application/octet-stream")},
    )
    assert bad_ext.status_code == 422

    ocr = client.post("/api/submissions/{}/ocr".format(sub_id), headers=teacher_headers)
    assert ocr.status_code == 200, ocr.text
    assert ocr.json()["ocr_text"]
    assert ocr.json()["clean_text"] == ocr.json()["ocr_text"]
    assert ocr.json()["status"] == "ocr_done"

    started = client.post("/api/submissions/{}/correct".format(sub_id), headers=teacher_headers)
    assert started.status_code == 202
    job = _wait_job(client, teacher_headers, started.json()["id"])
    assert job["status"] == "succeeded", job

    result = client.get("/api/submissions/{}/result".format(sub_id), headers=teacher_headers).json()
    assert "handwriting" in result["ai_result"]["scores"]
    assert result["ai_result"]["total_max"] == 100.0

    # OCR on a text-only submission returns 400
    plain = client.post(
        "/api/submissions",
        headers=teacher_headers,
        json={"task_id": task_id, "student_id": seed["student_ids"][0], "text": "纯文本作文。"},
    ).json()
    assert client.post("/api/submissions/{}/ocr".format(plain["id"]), headers=teacher_headers).status_code == 400


def test_rerun_correction_creates_new_version(client, seed, teacher_headers):
    task_resp = client.post(
        "/api/tasks",
        headers=teacher_headers,
        json={"class_id": seed["class_id"], "title": "重跑测试", "genre": "记叙文"},
    )
    task_id = task_resp.json()["id"]
    sub = client.post(
        "/api/submissions",
        headers=teacher_headers,
        json={"task_id": task_id, "student_id": seed["student_ids"][0], "text": "今天天气很好。我去公园玩了。"},
    ).json()
    first = client.post("/api/submissions/{}/correct".format(sub["id"]), headers=teacher_headers).json()
    assert _wait_job(client, teacher_headers, first["id"])["status"] == "succeeded"
    second = client.post("/api/submissions/{}/correct".format(sub["id"]), headers=teacher_headers).json()
    assert _wait_job(client, teacher_headers, second["id"])["status"] == "succeeded"
    latest = client.get("/api/submissions/{}/result".format(sub["id"]), headers=teacher_headers).json()
    assert latest["version"] == 2


def test_bad_tokens_and_missing_entities(client, teacher_headers):
    assert client.get("/api/tasks", headers={"Authorization": "Bearer nope"}).status_code == 401
    assert client.get("/api/tasks/999999", headers=teacher_headers).status_code == 404
    assert client.get("/api/submissions/999999", headers=teacher_headers).status_code == 404
    assert client.get("/api/jobs/999999", headers=teacher_headers).status_code == 404
    assert client.get("/api/submissions/999999/result", headers=teacher_headers).status_code == 404
