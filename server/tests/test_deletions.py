import io
import os
import time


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


def _new_task(client, headers, class_id, title):
    resp = client.post(
        "/api/tasks",
        headers=headers,
        json={"class_id": class_id, "title": title, "genre": "记叙文", "word_limit": 600},
    )
    assert resp.status_code == 201, resp.text
    return resp.json()["id"]


def _new_submission_with_image(client, headers, task_id, student_id):
    sub = client.post(
        "/api/submissions",
        headers=headers,
        json={"task_id": task_id, "student_id": student_id, "text": "我的暑假很有趣。"},
    )
    assert sub.status_code == 201, sub.text
    sub_id = sub.json()["id"]
    payload = b"\x89PNG\r\n\x1a\nfake-image-" + str(sub_id).encode()
    uploaded = client.post(
        "/api/submissions/{}/images".format(sub_id),
        headers=headers,
        files={"file": ("essay.png", io.BytesIO(payload), "image/png")},
    )
    assert uploaded.status_code == 200, uploaded.text
    return sub_id, uploaded.json()["image_keys"][0], payload


def test_submission_image_download_and_delete(client, seed, teacher_headers, outsider_headers):
    task_id = _new_task(client, teacher_headers, seed["class_id"], "《我的暑假》图片删除")
    sub_id, image_key, payload = _new_submission_with_image(client, teacher_headers, task_id, seed["student_ids"][0])
    stored_path = os.path.join(os.environ["EG_STORAGE_DIR"], image_key)
    assert os.path.exists(stored_path)

    resp = client.get("/api/submissions/{}/images/0".format(sub_id), headers=teacher_headers)
    assert resp.status_code == 200
    assert resp.content == payload
    assert client.get("/api/submissions/{}/images/0".format(sub_id)).status_code == 401
    assert client.get("/api/submissions/{}/images/0".format(sub_id), headers=outsider_headers).status_code == 404
    assert client.get("/api/submissions/{}/images/1".format(sub_id), headers=teacher_headers).status_code == 404

    job = client.post("/api/submissions/{}/correct".format(sub_id), headers=teacher_headers)
    assert job.status_code == 202, job.text
    assert _wait_job(client, teacher_headers, job.json()["id"])["status"] == "succeeded"
    assert client.get("/api/submissions/{}/result".format(sub_id), headers=teacher_headers).status_code == 200

    assert client.delete("/api/submissions/{}".format(sub_id), headers=outsider_headers).status_code == 404
    deleted = client.delete("/api/submissions/{}".format(sub_id), headers=teacher_headers)
    assert deleted.status_code == 200, deleted.text
    assert client.get("/api/submissions/{}".format(sub_id), headers=teacher_headers).status_code == 404
    assert client.get("/api/submissions/{}/result".format(sub_id), headers=teacher_headers).status_code == 404
    assert not os.path.exists(stored_path)


def test_delete_task_cascades_submissions(client, seed, teacher_headers):
    task_id = _new_task(client, teacher_headers, seed["class_id"], "《我的暑假》任务删除")
    sub_id, image_key, _ = _new_submission_with_image(client, teacher_headers, task_id, seed["student_ids"][0])
    stored_path = os.path.join(os.environ["EG_STORAGE_DIR"], image_key)

    deleted = client.delete("/api/tasks/{}".format(task_id), headers=teacher_headers)
    assert deleted.status_code == 200, deleted.text
    assert client.get("/api/tasks/{}".format(task_id), headers=teacher_headers).status_code == 404
    assert client.get("/api/submissions/{}".format(sub_id), headers=teacher_headers).status_code == 404
    assert not os.path.exists(stored_path)


def test_create_submission_overwrites_same_student(client, seed, teacher_headers):
    task_id = _new_task(client, teacher_headers, seed["class_id"], "《我的暑假》覆盖提交")
    student_id = seed["student_ids"][1]
    old_id, old_key, _ = _new_submission_with_image(client, teacher_headers, task_id, student_id)
    old_path = os.path.join(os.environ["EG_STORAGE_DIR"], old_key)

    job = client.post("/api/submissions/{}/correct".format(old_id), headers=teacher_headers)
    assert job.status_code == 202, job.text
    assert _wait_job(client, teacher_headers, job.json()["id"])["status"] == "succeeded"
    assert client.get("/api/submissions/{}/result".format(old_id), headers=teacher_headers).status_code == 200

    created = client.post(
        "/api/submissions",
        headers=teacher_headers,
        json={"task_id": task_id, "student_id": student_id, "text": "第二次提交的作文。"},
    )
    assert created.status_code == 201, created.text
    new_id = created.json()["id"]
    assert new_id != old_id
    assert created.json()["clean_text"] == "第二次提交的作文。"

    assert client.get("/api/submissions/{}".format(old_id), headers=teacher_headers).status_code == 404
    assert client.get("/api/submissions/{}/result".format(old_id), headers=teacher_headers).status_code == 404
    assert not os.path.exists(old_path)
    subs = client.get("/api/tasks/{}/submissions".format(task_id), headers=teacher_headers).json()
    assert [s["id"] for s in subs] == [new_id]


def test_delete_student_removes_student_and_submissions(client, seed, teacher_headers, outsider_headers):
    created = client.post("/api/classes", headers=teacher_headers, json={"name": "初二(9)班", "grade": "八年级"})
    assert created.status_code == 201, created.text
    class_id = created.json()["id"]
    student = client.post(
        "/api/classes/{}/students".format(class_id),
        headers=teacher_headers,
        json={"student_no": "901", "name": "临时学生"},
    )
    assert student.status_code == 201, student.text
    student_id = student.json()["id"]
    task_id = _new_task(client, teacher_headers, class_id, "《我的暑假》学生删除")
    sub_id, image_key, _ = _new_submission_with_image(client, teacher_headers, task_id, student_id)
    stored_path = os.path.join(os.environ["EG_STORAGE_DIR"], image_key)

    assert client.delete("/api/classes/{}/students/{}".format(class_id, seed["student_ids"][0]), headers=teacher_headers).status_code == 404
    assert client.delete("/api/classes/{}/students/{}".format(class_id, student_id), headers=outsider_headers).status_code in (403, 404)
    deleted = client.delete("/api/classes/{}/students/{}".format(class_id, student_id), headers=teacher_headers)
    assert deleted.status_code == 200, deleted.text

    students = client.get("/api/classes/{}/students".format(class_id), headers=teacher_headers).json()
    assert students == []
    assert client.get("/api/submissions/{}".format(sub_id), headers=teacher_headers).status_code == 404
    assert not os.path.exists(stored_path)
    detail = client.get("/api/tasks/{}".format(task_id), headers=teacher_headers).json()
    assert detail["submission_count"] == 0
