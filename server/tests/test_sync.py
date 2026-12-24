def _result_payload(teacher: bool = False):
    ai = {
        "scores": {
            "content": {"score": 34, "max": 40, "comment": "内容具体", "evidence": ["奶奶家"]},
            "language": {"score": 27, "max": 30, "comment": "语言流畅", "evidence": []},
            "structure": {"score": 18, "max": 20, "comment": "结构完整", "evidence": []},
            "mechanics": {"score": 8, "max": 10, "comment": "少量错字", "evidence": []},
        },
        "total_score": 87,
        "total_max": 100,
        "summary": "AI 总评",
        "strengths": ["描写具体"],
        "improvements": ["减少重复"],
        "next_steps": "多读书",
    }
    payload = {
        "version": 1,
        "ai_result": ai,
        "teacher_result": None,
        "model": "deepseek-chat",
        "prompt_version": "direct-v1",
        "final_score": None,
        "reviewed_at": None,
        "annotations": [
            {
                "sentence_id": "p2-s1",
                "quote": "我因该多帮奶奶做家务",
                "type": "错别字",
                "severity": "error",
                "problem": "“因该”应为“应该”",
                "suggestion": "改为“应该”",
                "revised": "我应该多帮奶奶做家务",
                "source": "ai",
                "status": "pending",
            }
        ],
    }
    if teacher:
        teacher_result = dict(ai)
        teacher_result["scores"] = dict(ai["scores"])
        teacher_result["scores"]["content"] = {"score": 36, "max": 40, "comment": "老师复核", "evidence": []}
        teacher_result["total_score"] = 89
        teacher_result["summary"] = "老师复核总评"
        payload["teacher_result"] = teacher_result
        payload["final_score"] = 89
        payload["reviewed_at"] = "2026-12-23T08:00:00Z"
        payload["annotations"][0]["status"] = "accepted"
    return payload


def _sync_payload(teacher: bool = False):
    return {
        "classes": [{"client_id": -1, "name": "直连同步班", "grade": "八年级"}],
        "students": [
            {"client_id": -2, "class_client_id": -1, "student_no": "01", "name": "直连学生甲"},
            {"client_id": -3, "class_client_id": -1, "student_no": "", "name": "直连学生乙"},
        ],
        "tasks": [
            {
                "client_id": -4,
                "class_client_id": -1,
                "title": "《本地直连作文》",
                "grade": "八年级",
                "genre": "记叙文",
                "word_limit": 600,
            }
        ],
        "submissions": [
            {
                "client_id": -5,
                "task_client_id": -4,
                "student_client_id": -2,
                "student_name": "直连学生甲",
                "student_no": "01",
                "source_type": "both",
                "raw_text": "我的暑假很快乐",
                "ocr_text": "我的暑假很快乐",
                "clean_text": "我的暑假很快乐。我因该多帮奶奶做家务。",
                "status": "reviewed" if teacher else "corrected",
                "result": _result_payload(teacher),
            }
        ],
    }


def test_sync_local_workspace_idempotent_and_imports_result(client, teacher_headers):
    payload = _sync_payload(teacher=True)
    resp = client.post("/api/sync", headers=teacher_headers, json=payload)
    assert resp.status_code == 200, resp.text
    data = resp.json()
    assert len(data["classes"]) == 1
    assert len(data["students"]) == 2
    assert len(data["tasks"]) == 1
    assert len(data["submissions"]) == 1
    class_id = data["classes"][0]["server_id"]
    student_mapping = {m["client_id"]: m["server_id"] for m in data["students"]}
    task_id = data["tasks"][0]["server_id"]
    sub_mapping = data["submissions"][0]
    sub_id = sub_mapping["server_id"]
    assert sub_mapping["student_id"] == student_mapping[-2]

    # Retry with the same local payload must not duplicate anything and must replace annotations in place.
    again = client.post("/api/sync", headers=teacher_headers, json=payload)
    assert again.status_code == 200, again.text
    data2 = again.json()
    assert data2["classes"][0]["server_id"] == class_id
    assert data2["students"][0]["server_id"] == student_mapping[-2]
    assert data2["tasks"][0]["server_id"] == task_id
    assert data2["submissions"][0]["server_id"] == sub_id

    classes = client.get("/api/classes", headers=teacher_headers).json()
    target = [c for c in classes if c["name"] == "直连同步班"]
    assert len(target) == 1

    tasks = client.get("/api/tasks", headers=teacher_headers, params={"class_id": class_id}).json()
    assert [t["id"] for t in tasks] == [task_id]
    assert tasks[0]["reviewed_count"] == 1

    subs = client.get("/api/tasks/{}/submissions".format(task_id), headers=teacher_headers).json()
    assert len(subs) == 1
    assert subs[0]["id"] == sub_id
    assert subs[0]["status"] == "reviewed"
    assert subs[0]["student_name"] == "直连学生甲"

    result = client.get("/api/submissions/{}/result".format(sub_id), headers=teacher_headers).json()
    assert result["ai_result"]["total_score"] == 87.0
    assert result["ai_result"]["total_max"] == 100.0
    assert result["teacher_result"]["total_score"] == 89.0
    assert result["final_score"] == 89.0
    assert result["model"] == "deepseek-chat"
    assert result["prompt_version"] == "direct-v1"
    assert result["reviewed_by"] is not None
    assert result["reviewed_at"] is not None
    assert len(result["annotations"]) == 1
    assert result["annotations"][0]["status"] == "accepted"
    assert result["annotations"][0]["quote"] == "我因该多帮奶奶做家务"

    bulk = client.get("/api/tasks/{}/results".format(task_id), headers=teacher_headers)
    assert bulk.status_code == 200, bulk.text
    bulk_data = bulk.json()
    assert len(bulk_data) == 1
    assert bulk_data[0]["submission_id"] == sub_id
    assert bulk_data[0]["teacher_result"]["total_score"] == 89.0
    assert bulk_data[0]["annotations"][0]["quote"] == "我因该多帮奶奶做家务"

    stats = client.get("/api/stats/tasks/{}".format(task_id), headers=teacher_headers).json()
    assert stats["submission_count"] == 1
    assert stats["reviewed_count"] == 1
    assert stats["scored_count"] == 1


def test_sync_local_ai_only_and_offline_text_edit(client, teacher_headers):
    payload = _sync_payload(teacher=False)
    payload["classes"][0]["name"] = "直连同步班二"
    payload["students"][0]["name"] = "学生丙"
    payload["students"][1]["name"] = "学生丁"
    payload["tasks"][0]["title"] = "《本地初评作文》"
    payload["submissions"][0]["client_id"] = -10
    payload["submissions"][0]["student_name"] = "学生丙"
    payload["submissions"][0]["student_no"] = ""
    payload["submissions"][0]["student_client_id"] = 0
    resp = client.post("/api/sync", headers=teacher_headers, json=payload)
    assert resp.status_code == 200, resp.text
    data = resp.json()
    sub_id = data["submissions"][0]["server_id"]
    assert data["submissions"][0]["student_id"] == data["students"][0]["server_id"]

    sub = client.get("/api/submissions/{}".format(sub_id), headers=teacher_headers).json()
    assert sub["status"] == "corrected"
    result = client.get("/api/submissions/{}/result".format(sub_id), headers=teacher_headers).json()
    assert result["teacher_result"] is None
    assert result["final_score"] is None
    assert result["reviewed_by"] is None
    assert result["annotations"][0]["status"] == "pending"

    # A cached server submission edited offline: client sends positive ids and no result.
    edit = {
        "classes": [],
        "students": [],
        "tasks": [],
        "submissions": [
            {
                "client_id": sub_id,
                "task_client_id": data["tasks"][0]["server_id"],
                "student_client_id": data["submissions"][0]["student_id"],
                "student_name": "学生丙",
                "student_no": "",
                "source_type": "text",
                "raw_text": "离线修改后的原文",
                "ocr_text": None,
                "clean_text": "离线修改后的原文",
                "status": "ocr_done",
                "result": None,
            }
        ],
    }
    edited = client.post("/api/sync", headers=teacher_headers, json=edit)
    assert edited.status_code == 200, edited.text
    assert edited.json()["submissions"][0]["server_id"] == sub_id
    assert edited.json()["submissions"][0]["image_count"] == 0
    fresh = client.get("/api/submissions/{}".format(sub_id), headers=teacher_headers).json()
    assert fresh["clean_text"] == "离线修改后的原文"
    assert fresh["status"] == "corrected"

    # Result can be fetched again and remains intact after a text-only sync.
    again = client.get("/api/submissions/{}/result".format(sub_id), headers=teacher_headers).json()
    assert again["ai_result"]["total_score"] == 87.0


def test_sync_new_local_submission_overwrites_existing_server_submission(client, teacher_headers):
    payload = _sync_payload(teacher=False)
    payload["classes"][0]["name"] = "直连覆盖同步班"
    payload["students"][0]["name"] = "覆盖学生甲"
    payload["students"][1]["name"] = "覆盖学生乙"
    payload["tasks"][0]["title"] = "《本地覆盖作文》"
    payload["submissions"][0]["client_id"] = -20
    payload["submissions"][0]["student_name"] = "覆盖学生甲"
    payload["submissions"][0]["student_no"] = ""
    payload["submissions"][0]["student_client_id"] = -2
    first = client.post("/api/sync", headers=teacher_headers, json=payload)
    assert first.status_code == 200, first.text
    data = first.json()
    sub_id = data["submissions"][0]["server_id"]
    assert client.get("/api/submissions/{}/result".format(sub_id), headers=teacher_headers).status_code == 200

    replacement = {
        "classes": [],
        "students": [],
        "tasks": [],
        "submissions": [
            {
                "client_id": -21,
                "task_client_id": data["tasks"][0]["server_id"],
                "student_client_id": data["submissions"][0]["student_id"],
                "student_name": "覆盖学生甲",
                "student_no": "",
                "source_type": "text",
                "raw_text": "第二次本地提交",
                "ocr_text": None,
                "clean_text": "第二次本地提交",
                "status": "ocr_done",
                "result": None,
            }
        ],
    }
    second = client.post("/api/sync", headers=teacher_headers, json=replacement)
    assert second.status_code == 200, second.text
    assert second.json()["submissions"][0]["server_id"] == sub_id
    subs = client.get(
        "/api/tasks/{}/submissions".format(data["tasks"][0]["server_id"]), headers=teacher_headers
    ).json()
    assert len(subs) == 1
    assert subs[0]["id"] == sub_id
    assert subs[0]["clean_text"] == "第二次本地提交"
    assert subs[0]["status"] == "ocr_done"
    assert client.get("/api/submissions/{}/result".format(sub_id), headers=teacher_headers).status_code == 404

