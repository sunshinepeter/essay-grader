import os
import re
from dataclasses import dataclass
from typing import List, Optional, Sequence

from ..models import Student

LABELED_NAME_RE = re.compile(r"(?:学生姓名|姓名|名字)[ \t:：]*([\u4e00-\u9fff·A-Za-z]{2,20})")


@dataclass
class StudentMatch:
    student: Optional[Student]
    detected_name: str = ""
    reason: str = ""


def _norm(value: str) -> str:
    return re.sub(r"\s+", "", value or "")


def _match_roster(candidate: str, students: Sequence[Student]) -> List[Student]:
    cand = _norm(candidate)
    if not cand:
        return []
    exact = [s for s in students if _norm(s.name) == cand]
    if exact:
        return exact
    contained = [s for s in students if _norm(s.name) and _norm(s.name) in cand]
    if not contained:
        return []
    longest = max(len(_norm(s.name)) for s in contained)
    return [s for s in contained if len(_norm(s.name)) == longest]


def _resolve(matched: Sequence[Student], detected_name: str) -> StudentMatch:
    unique = {s.id: s for s in matched}
    if len(unique) == 1:
        student = next(iter(unique.values()))
        return StudentMatch(student, detected_name or student.name, "")
    if len(unique) > 1:
        names = "、".join(sorted({s.name for s in unique.values()}))
        return StudentMatch(None, detected_name or names, "匹配到多名学生（{}），请手动选择".format(names))
    return StudentMatch(None, detected_name, "")


def _match_from_head(ocr_text: str, students: Sequence[Student]) -> StudentMatch:
    lines = [line.strip() for line in (ocr_text or "").splitlines() if line.strip()]
    head = _norm("".join(lines[:3]))[:100]
    if not head:
        return StudentMatch(None, "", "")
    matched = [s for s in students if _norm(s.name) and _norm(s.name) in head]
    return _resolve(matched, "")


def match_student_by_name(ocr_text: str, students: Sequence[Student], filename: str = "") -> StudentMatch:
    if not students:
        return StudentMatch(None, "", "班级中还没有学生，请先在「管理班级」中添加学生")

    first_labeled_unmatched = ""
    for raw in LABELED_NAME_RE.findall(ocr_text or ""):
        name = raw.strip()
        matched = _match_roster(name, students)
        if matched:
            return _resolve(matched, name)
        if not first_labeled_unmatched:
            first_labeled_unmatched = name

    base = _norm(os.path.splitext(os.path.basename(filename or ""))[0])
    if base:
        by_filename = [s for s in students if _norm(s.name) and _norm(s.name) in base]
        if by_filename:
            return _resolve(by_filename, "")

    by_head = _match_from_head(ocr_text, students)
    if by_head.student is not None or by_head.reason:
        return by_head

    if first_labeled_unmatched:
        return StudentMatch(
            None,
            first_labeled_unmatched,
            "识别到姓名「{}」，但班级中没有该学生".format(first_labeled_unmatched),
        )
    return StudentMatch(None, "", "未识别到学生姓名")
