"""Seed demo data. Usage: cd server && .venv/bin/python -m app.seed"""

from .constants import DEFAULT_DIMENSIONS
from .database import SessionLocal, init_db
from .models import EssayTask, Klass, RubricTemplate, School, Student, User
from .security import hash_password


def seed() -> None:
    init_db()
    db = SessionLocal()
    try:
        if db.query(School).count() > 0:
            print("Database already seeded; skipping.")
            return
        school = School(name="示例中学", settings={})
        db.add(school)
        db.flush()

        admin = User(
            school_id=school.id,
            role="admin",
            name="教务管理员",
            login="admin",
            password_hash=hash_password("admin123"),
        )
        teacher = User(
            school_id=school.id,
            role="teacher",
            name="李老师",
            login="teacher",
            password_hash=hash_password("teacher123"),
        )
        db.add_all([admin, teacher])
        db.flush()

        klass = Klass(school_id=school.id, name="初二(3)班", grade="八年级", teacher_id=teacher.id)
        db.add(klass)
        db.flush()

        for no, name in [("2026001", "王小明"), ("2026002", "李小红"), ("2026003", "张小刚")]:
            db.add(Student(class_id=klass.id, student_no=no, name=name))

        dims = [dict(d, weight=float(d.get("weight", 1.0)), description=str(d.get("description", ""))) for d in DEFAULT_DIMENSIONS]
        db.add_all(
            [
                RubricTemplate(
                    school_id=None,
                    name="通用五维评分模板（中小学记叙文）",
                    grade="",
                    genre="记叙文",
                    dimensions=dims,
                    is_default=1,
                ),
                RubricTemplate(
                    school_id=school.id,
                    name="示例中学记叙文评分标准",
                    grade="八年级",
                    genre="记叙文",
                    dimensions=dims,
                    is_default=1,
                ),
            ]
        )
        db.flush()

        db.add(
            EssayTask(
                class_id=klass.id,
                title="《我的暑假》",
                grade="八年级",
                genre="记叙文",
                word_limit=600,
                rubric_id=db.query(RubricTemplate).filter(RubricTemplate.school_id == school.id).first().id,
                created_by=teacher.id,
            )
        )
        db.commit()
        print("Seed complete. Demo accounts:")
        print("  admin   / admin123    (role=admin)")
        print("  teacher / teacher123  (role=teacher, class=初二(3)班, task=《我的暑假》)")
    finally:
        db.close()


if __name__ == "__main__":
    seed()
