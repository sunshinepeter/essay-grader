import io
import os

from app.routers import submissions as submissions_router


class _ContentOCR:
    """Test OCR: treats uploaded fake image bytes as the recognized UTF-8 text."""

    def recognize(self, image_paths):
        with open(image_paths[0], "rb") as f:
            raw = f.read()
        return raw.decode("utf-8", errors="ignore")


def _png(text: str) -> bytes:
    return b"\x89PNG\r\n\x1a\n" + text.encode("utf-8")


def _new_task(client, headers, class_id, title):
    resp = client.post(
        "/api/tasks",
        headers=headers,
        json={"class_id": class_id, "title": title, "genre": "记叙文", "word_limit": 600},
    )
    assert resp.status_code == 201, resp.text
    return resp.json()["id"]


def test_batch_upload_matches_students_and_merges_same_student_pages(client, seed, teacher_headers, monkeypatch):
    monkeypatch.setattr(submissions_router, "get_ocr_provider", lambda: _ContentOCR())
    task_id = _new_task(client, teacher_headers, seed["class_id"], "《我的暑假》批量拍照")

    resp = client.post(
        "/api/tasks/{}/submissions/batch".format(task_id),
        headers=teacher_headers,
        files=[
            ("files", ("photo-1.png", io.BytesIO(_png("姓名：王小明\n我的暑假生活\n第一页。")), "image/png")),
            ("files", ("photo-2.png", io.BytesIO(_png("李小红\n我的暑假\n第二页内容。")), "image/png")),
            ("files", ("photo-3.png", io.BytesIO(_png("姓名：王小明\n第二页续写。")), "image/png")),
        ],
    )
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert body["total"] == 3
    assert body["matched"] == 3
    assert body["created"] == 2
    assert body["unmatched"] == 0
    statuses = [i["status"] for i in body["items"]]
    assert statuses == ["created", "created", "appended"]
    assert body["items"][0]["student_name"] == "王小明"
    assert body["items"][0]["detected_name"] == "王小明"
    assert body["items"][1]["student_name"] == "李小红"
    assert body["items"][0]["submission"]["id"] == body["items"][2]["submission"]["id"]
    assert body["items"][0]["submission"]["id"] != body["items"][1]["submission"]["id"]

    subs = client.get("/api/tasks/{}/submissions".format(task_id), headers=teacher_headers).json()
    assert len(subs) == 2
    by_name = {s["student_name"]: s for s in subs}
    wang = by_name["王小明"]
    li = by_name["李小红"]
    assert wang["source_type"] == "image"
    assert wang["status"] == "ocr_done"
    assert len(wang["image_keys"]) == 2
    assert "第一页" in wang["clean_text"] and "第二页续写" in wang["clean_text"]
    assert len(li["image_keys"]) == 1
    assert "李小红" in li["clean_text"]
    for key in wang["image_keys"] + li["image_keys"]:
        assert os.path.exists(os.path.join(os.environ["EG_STORAGE_DIR"], key))

    # batch-created submissions can be corrected directly
    started = client.post("/api/submissions/{}/correct".format(wang["id"]), headers=teacher_headers)
    assert started.status_code == 202, started.text


def test_batch_upload_reports_unmatched_and_invalid_files(client, seed, teacher_headers, outsider_headers, monkeypatch):
    monkeypatch.setattr(submissions_router, "get_ocr_provider", lambda: _ContentOCR())
    task_id = _new_task(client, teacher_headers, seed["class_id"], "《我的暑假》批量异常")

    before = len(client.get("/api/tasks/{}/submissions".format(task_id), headers=teacher_headers).json())
    resp = client.post(
        "/api/tasks/{}/submissions/batch".format(task_id),
        headers=teacher_headers,
        files=[
            ("files", ("unknown.png", io.BytesIO(_png("姓名：赵六\n我的暑假。")), "image/png")),
            ("files", ("noname.png", io.BytesIO(_png("今天天气很好，我去公园玩。")), "image/png")),
            ("files", ("bad.txt", io.BytesIO(b"hello"), "text/plain")),
        ],
    )
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert body["matched"] == 0
    assert body["created"] == 0
    assert body["unmatched"] == 3
    items = body["items"]
    assert [i["status"] for i in items] == ["unmatched", "unmatched", "error"]
    assert items[0]["detected_name"] == "赵六"
    assert "没有该学生" in items[0]["reason"]
    assert "未识别到" in items[1]["reason"]
    assert "jpg/png/webp" in items[2]["reason"]
    after = len(client.get("/api/tasks/{}/submissions".format(task_id), headers=teacher_headers).json())
    assert after == before
    tmp_root = os.path.join(os.environ["EG_STORAGE_DIR"], "tmp")
    if os.path.isdir(tmp_root):
        assert os.listdir(tmp_root) == []

    forbidden = client.post(
        "/api/tasks/{}/submissions/batch".format(task_id),
        headers=outsider_headers,
        files=[("files", ("a.png", io.BytesIO(_png("姓名：王小明\n作文")), "image/png"))],
    )
    assert forbidden.status_code in (403, 404)


def test_batch_upload_falls_back_to_filename(client, seed, teacher_headers, monkeypatch):
    monkeypatch.setattr(submissions_router, "get_ocr_provider", lambda: _ContentOCR())
    task_id = _new_task(client, teacher_headers, seed["class_id"], "《我的暑假》文件名匹配")
    resp = client.post(
        "/api/tasks/{}/submissions/batch".format(task_id),
        headers=teacher_headers,
        files=[("files", ("李小红.png", io.BytesIO(_png("我的暑假\n今天很开心。")), "image/png"))],
    )
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert body["matched"] == 1
    assert body["items"][0]["student_name"] == "李小红"


def test_batch_upload_overwrites_previous_submission_for_same_student(client, seed, teacher_headers, monkeypatch):
    monkeypatch.setattr(submissions_router, "get_ocr_provider", lambda: _ContentOCR())
    task_id = _new_task(client, teacher_headers, seed["class_id"], "《我的暑假》覆盖上传")

    first = client.post(
        "/api/tasks/{}/submissions/batch".format(task_id),
        headers=teacher_headers,
        files=[("files", ("photo-1.png", io.BytesIO(_png("姓名：王小明\n第一次提交的作文。")), "image/png"))],
    )
    assert first.status_code == 200, first.text
    first_body = first.json()
    assert first_body["created"] == 1
    assert first_body["replaced"] == 0
    old_id = first_body["items"][0]["submission"]["id"]
    old_key = first_body["items"][0]["submission"]["image_keys"][0]
    old_path = os.path.join(os.environ["EG_STORAGE_DIR"], old_key)
    assert os.path.exists(old_path)

    second = client.post(
        "/api/tasks/{}/submissions/batch".format(task_id),
        headers=teacher_headers,
        files=[
            ("files", ("photo-1.png", io.BytesIO(_png("姓名：王小明\n第二次提交的第一页。")), "image/png")),
            ("files", ("photo-2.png", io.BytesIO(_png("姓名：王小明\n第二次提交的第二页。")), "image/png")),
        ],
    )
    assert second.status_code == 200, second.text
    body = second.json()
    assert body["matched"] == 2
    assert body["created"] == 1
    assert body["replaced"] == 1
    assert [i["status"] for i in body["items"]] == ["replaced", "appended"]
    new_id = body["items"][0]["submission"]["id"]
    assert new_id != old_id
    assert body["items"][1]["submission"]["id"] == new_id

    assert client.get("/api/submissions/{}".format(old_id), headers=teacher_headers).status_code == 404
    assert not os.path.exists(old_path)
    subs = client.get("/api/tasks/{}/submissions".format(task_id), headers=teacher_headers).json()
    assert len(subs) == 1
    assert subs[0]["id"] == new_id
    assert subs[0]["student_name"] == "王小明"
    assert "第二次提交的第一页" in subs[0]["clean_text"]
    assert "第二次提交的第二页" in subs[0]["clean_text"]
    assert "第一次提交" not in subs[0]["clean_text"]
    assert len(subs[0]["image_keys"]) == 2
    for key in subs[0]["image_keys"]:
        assert os.path.exists(os.path.join(os.environ["EG_STORAGE_DIR"], key))
