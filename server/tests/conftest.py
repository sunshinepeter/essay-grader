import os
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

_TMP = tempfile.mkdtemp(prefix="eg-test-")
os.environ["EG_DATABASE_URL"] = "sqlite:///" + os.path.join(_TMP, "test.db")
os.environ["EG_STORAGE_DIR"] = os.path.join(_TMP, "storage")
os.environ["EG_LLM_PROVIDER"] = "mock"
os.environ["EG_OCR_PROVIDER"] = "mock"
os.environ["EG_REGISTRATION_REQUIRE_APPROVAL"] = "false"
os.environ["EG_JWT_SECRET"] = "test-secret-0123456789abcdef0123456789abcdef"
os.environ.pop("EG_LLM_API_KEY", None)

import pytest
from fastapi.testclient import TestClient

from app.constants import DEFAULT_DIMENSIONS
from app.database import SessionLocal, init_db
from app.main import app
from app.models import Klass, RubricTemplate, School, Student, User
from app.security import hash_password


@pytest.fixture(scope="session")
def client():
    with TestClient(app) as c:
        yield c


@pytest.fixture(scope="session")
def seed(client):
    init_db()
    db = SessionLocal()
    try:
        school = School(name="测试中学", settings={})
        db.add(school)
        db.flush()
        admin = User(school_id=school.id, role="admin", name="管理员", login="admin", password_hash=hash_password("admin123"))
        teacher = User(school_id=school.id, role="teacher", name="张老师", login="teacher", password_hash=hash_password("teacher123"))
        teacher2 = User(school_id=school.id, role="teacher", name="李老师", login="teacher2", password_hash=hash_password("teacher123"))
        db.add_all([admin, teacher, teacher2])

        school2 = School(name="别的中学", settings={})
        db.add(school2)
        db.flush()
        outsider = User(school_id=school2.id, role="teacher", name="外校老师", login="outsider", password_hash=hash_password("teacher123"))
        db.add(outsider)
        db.flush()

        klass = Klass(school_id=school.id, name="初二(3)班", grade="八年级", teacher_id=teacher.id)
        db.add(klass)
        db.flush()
        db.add_all(
            [
                Student(class_id=klass.id, student_no="001", name="王小明"),
                Student(class_id=klass.id, student_no="002", name="李小红"),
            ]
        )

        dims = [dict(d, weight=float(d.get("weight", 1.0)), description=str(d.get("description", ""))) for d in DEFAULT_DIMENSIONS]
        rubric = RubricTemplate(
            school_id=school.id,
            name="八年级记叙文评分标准",
            grade="八年级",
            genre="记叙文",
            dimensions=dims,
            is_default=1,
        )
        db.add(rubric)
        db.commit()
        data = {
            "school_id": school.id,
            "class_id": klass.id,
            "rubric_id": rubric.id,
            "student_ids": [s.id for s in db.query(Student).filter(Student.class_id == klass.id).order_by(Student.id).all()],
        }
        return data
    finally:
        db.close()


def login(client, login_name: str, password: str) -> dict:
    resp = client.post("/api/auth/login", json={"login": login_name, "password": password})
    assert resp.status_code == 200, resp.text
    token = resp.json()["access_token"]
    return {"Authorization": "Bearer " + token}


@pytest.fixture(scope="session")
def teacher_headers(client, seed):
    return login(client, "teacher", "teacher123")


@pytest.fixture(scope="session")
def admin_headers(client, seed):
    return login(client, "admin", "admin123")


@pytest.fixture(scope="session")
def teacher2_headers(client, seed):
    return login(client, "teacher2", "teacher123")


@pytest.fixture(scope="session")
def outsider_headers(client, seed):
    return login(client, "outsider", "teacher123")
