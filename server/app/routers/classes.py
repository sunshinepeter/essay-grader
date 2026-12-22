import csv
import io
import re
import zipfile
import xml.etree.ElementTree as ET
from typing import List, Tuple

from fastapi import APIRouter, Depends, File, HTTPException, UploadFile, status
from sqlalchemy.orm import Session

from ..database import get_db
from ..deps import get_accessible_class, get_current_user
from ..models import Klass, Student, User
from ..schemas import (
    ClassCreate,
    ClassOut,
    ClassOutWithCount,
    ImportResult,
    StudentCreate,
    StudentOut,
)
from ..services.audit import log_audit
from ..services.cleanup import delete_class_data, delete_student_data

router = APIRouter(prefix="/api/classes", tags=["classes"])


@router.get("", response_model=List[ClassOutWithCount])
def list_classes(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    q = db.query(Klass).filter(Klass.school_id == user.school_id)
    if user.role != "admin":
        q = q.filter(Klass.teacher_id == user.id)
    out: List[ClassOutWithCount] = []
    for k in q.order_by(Klass.id).all():
        item = ClassOutWithCount.model_validate(k)
        item.student_count = db.query(Student).filter(Student.class_id == k.id).count()
        out.append(item)
    return out


@router.post("", response_model=ClassOut, status_code=status.HTTP_201_CREATED)
def create_class(body: ClassCreate, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    klass = Klass(school_id=user.school_id, name=body.name, grade=body.grade, teacher_id=user.id)
    db.add(klass)
    log_audit(db, user, "class.create", target=body.name)
    db.commit()
    db.refresh(klass)
    return klass


@router.delete("/{class_id}")
def delete_class(class_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    klass = get_accessible_class(class_id, db, user)
    name = klass.name
    delete_class_data(db, klass)
    log_audit(db, user, "class.delete", target=name)
    db.commit()
    return {"deleted": True, "class_id": class_id}


@router.get("/{class_id}/students", response_model=List[StudentOut])
def list_students(class_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    get_accessible_class(class_id, db, user)
    return (
        db.query(Student)
        .filter(Student.class_id == class_id)
        .order_by(Student.student_no, Student.id)
        .all()
    )


@router.post("/{class_id}/students", response_model=StudentOut, status_code=status.HTTP_201_CREATED)
def add_student(
    class_id: int, body: StudentCreate, user: User = Depends(get_current_user), db: Session = Depends(get_db)
):
    get_accessible_class(class_id, db, user)
    student = Student(class_id=class_id, student_no=body.student_no, name=body.name)
    db.add(student)
    log_audit(db, user, "student.create", target=body.name)
    db.commit()
    db.refresh(student)
    return student


@router.delete("/{class_id}/students/{student_id}")
def delete_student(
    class_id: int, student_id: int, user: User = Depends(get_current_user), db: Session = Depends(get_db)
):
    get_accessible_class(class_id, db, user)
    student = db.get(Student, student_id)
    if student is None or student.class_id != class_id:
        raise HTTPException(status_code=404, detail="Student not found")
    name = student.name
    delete_student_data(db, student)
    log_audit(db, user, "student.delete", target=name)
    db.commit()
    return {"deleted": True, "student_id": student_id}


def _decode_csv(content: bytes) -> str:
    for enc in ("utf-8-sig", "utf-8", "gbk"):
        try:
            return content.decode(enc)
        except UnicodeDecodeError:
            continue
    raise HTTPException(status_code=400, detail="无法识别文件编码，请使用 UTF-8 编码的 CSV")


XLSX_NS = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
REL_NS = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}"
NAME_RE = re.compile(r"^[\u4e00-\u9fff·•]{2,12}$")
HEADER_WORDS = ("姓名", "名字", "学号", "序号", "学生", "性别", "班级")
TITLE_WORDS = ("花名册", "名单", "名册", "学生信息", "人数", "统计表")


def _looks_like_name(text: str) -> bool:
    return bool(NAME_RE.match(text))


def _xlsx_col_index(ref: str) -> int:
    match = re.match(r"[A-Z]+", ref or "")
    if not match:
        return 0
    idx = 0
    for ch in match.group(0):
        idx = idx * 26 + (ord(ch) - ord("A") + 1)
    return idx - 1


def _xlsx_cell_text(cell, shared: List[str]) -> str:
    cell_type = cell.get("t", "")
    if cell_type == "inlineStr":
        return "".join(t.text or "" for t in cell.iter(XLSX_NS + "t"))
    value = cell.find(XLSX_NS + "v")
    raw = value.text if value is not None and value.text is not None else ""
    if cell_type == "s":
        try:
            return shared[int(raw)]
        except (ValueError, IndexError):
            return ""
    if cell_type == "b":
        return "TRUE" if raw == "1" else "FALSE"
    if raw.endswith(".0"):
        raw = raw[:-2]
    return raw


def _parse_xlsx(content: bytes) -> List[List[str]]:
    try:
        zf = zipfile.ZipFile(io.BytesIO(content))
    except zipfile.BadZipFile:
        raise HTTPException(status_code=400, detail="无法读取 Excel 文件，请确认文件为 .xlsx 格式且未损坏")
    names = zf.namelist()
    shared: List[str] = []
    if "xl/sharedStrings.xml" in names:
        try:
            root = ET.fromstring(zf.read("xl/sharedStrings.xml"))
            for si in root.findall(XLSX_NS + "si"):
                shared.append("".join(t.text or "" for t in si.iter(XLSX_NS + "t")))
        except ET.ParseError:
            shared = []
    sheet_paths: List[str] = []
    try:
        wb = ET.fromstring(zf.read("xl/workbook.xml"))
        rels = ET.fromstring(zf.read("xl/_rels/workbook.xml.rels"))
        rel_map = {rel.get("Id"): rel.get("Target", "") for rel in rels}
        sheets_node = wb.find(XLSX_NS + "sheets")
        if sheets_node is not None:
            for sheet in sheets_node.findall(XLSX_NS + "sheet"):
                target = rel_map.get(sheet.get(REL_NS + "id"), "").lstrip("/")
                if target and not target.startswith("xl/"):
                    target = "xl/" + target
                if target in names:
                    sheet_paths.append(target)
    except (KeyError, ET.ParseError):
        sheet_paths = []
    if not sheet_paths:
        sheet_paths = sorted(n for n in names if n.startswith("xl/worksheets/") and n.endswith(".xml"))
    for path in sheet_paths:
        try:
            root = ET.fromstring(zf.read(path))
        except ET.ParseError:
            continue
        sheet_data = root.find(XLSX_NS + "sheetData")
        if sheet_data is None:
            continue
        rows: List[List[str]] = []
        for row in sheet_data.findall(XLSX_NS + "row"):
            cells: List[str] = []
            for c in row.findall(XLSX_NS + "c"):
                idx = _xlsx_col_index(c.get("r", ""))
                while len(cells) <= idx:
                    cells.append("")
                cells[idx] = _xlsx_cell_text(c, shared).strip()
            if any(cells):
                rows.append(cells)
        if rows:
            return rows
    raise HTTPException(status_code=400, detail="Excel 文件中没有可读取的学生数据")


def _parse_csv_rows(content: bytes) -> List[List[str]]:
    text = _decode_csv(content)
    return [[c.strip() for c in cells] for cells in csv.reader(io.StringIO(text))]


def _extract_students(rows: List[List[str]]) -> List[Tuple[str, str]]:
    parsed: List[Tuple[str, str]] = []
    for raw in rows:
        cells = [str(c).strip() for c in raw]
        non_empty = [c for c in cells if c]
        if not non_empty:
            continue
        if any(c in HEADER_WORDS for c in non_empty):
            continue
        if non_empty[0].lower() in ("student_no", "studentno", "no", "name", "id"):
            continue
        joined = "".join(non_empty)
        if "学号" in joined and "姓名" in joined:
            continue
        if len(non_empty) == 1:
            only = non_empty[0]
            if any(word in only for word in TITLE_WORDS):
                continue
            if _looks_like_name(only) or not re.search(r"[\u4e00-\u9fff]", only) or len(only) <= 4:
                parsed.append(("", only))
            continue
        if re.fullmatch(r"[A-Za-z0-9-]+", non_empty[0]) and _looks_like_name(non_empty[1]):
            parsed.append((non_empty[0], non_empty[1]))
            continue
        names = [c for c in non_empty if _looks_like_name(c)]
        if names:
            for name in names:
                parsed.append(("", name))
            continue
        parsed.append((non_empty[0], non_empty[1]))
    return parsed


@router.post("/{class_id}/students/import", response_model=ImportResult)
async def import_students(
    class_id: int,
    file: UploadFile = File(...),
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    get_accessible_class(class_id, db, user)
    content = await file.read()
    if not content:
        raise HTTPException(status_code=400, detail="文件为空")
    filename = (file.filename or "").lower()
    if filename.endswith(".xlsx") or content[:4] == b"PK\x03\x04":
        rows = _parse_xlsx(content)
    elif filename.endswith(".xls"):
        raise HTTPException(status_code=400, detail="暂不支持旧版 .xls 文件，请在 Excel 中另存为 .xlsx 或 CSV 后再导入")
    else:
        rows = _parse_csv_rows(content)
    parsed = _extract_students(rows)
    existing_by_no = {
        s.student_no: s
        for s in db.query(Student).filter(Student.class_id == class_id).all()
        if s.student_no
    }
    existing_by_name = {s.name: s for s in db.query(Student).filter(Student.class_id == class_id).all()}
    created = 0
    updated = 0
    for student_no, name in parsed:
        if not name:
            continue
        if student_no and student_no in existing_by_no:
            existing_by_no[student_no].name = name
            updated += 1
            continue
        if not student_no and name in existing_by_name:
            updated += 1
            continue
        student = Student(class_id=class_id, student_no=student_no, name=name)
        db.add(student)
        if student_no:
            existing_by_no[student_no] = student
        existing_by_name[name] = student
        created += 1
    log_audit(db, user, "students.import", target="class:{}".format(class_id), detail={"created": created, "updated": updated})
    db.commit()
    return ImportResult(created=created, updated=updated, total=created + updated)
