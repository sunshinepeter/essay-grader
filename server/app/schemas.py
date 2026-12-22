from datetime import datetime
from typing import Any, Dict, List, Optional

from pydantic import BaseModel, ConfigDict, Field


class UserOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    school_id: int
    role: str
    name: str
    login: str


class TokenOut(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str = "bearer"
    user: UserOut


class LoginIn(BaseModel):
    login: str
    password: str


class RegisterIn(BaseModel):
    name: str = ""
    login: str = ""
    password: str = ""
    school_name: str = ""


class RefreshIn(BaseModel):
    refresh_token: str


class UserCreate(BaseModel):
    login: str = Field(min_length=2, max_length=64)
    password: str = Field(min_length=6, max_length=128)
    name: str = Field(min_length=1, max_length=64)
    role: str = "teacher"


class StudentCreate(BaseModel):
    student_no: str = ""
    name: str = Field(min_length=1, max_length=64)


class StudentOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    class_id: int
    student_no: str
    name: str


class ClassCreate(BaseModel):
    name: str = Field(min_length=1, max_length=64)
    grade: str = ""


class ClassOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    school_id: int
    name: str
    grade: str
    teacher_id: int


class ClassOutWithCount(ClassOut):
    student_count: int = 0


class RubricDimension(BaseModel):
    key: str
    name: str
    max_score: float
    weight: float = 1.0
    description: str = ""


class RubricCreate(BaseModel):
    name: str
    grade: str = ""
    genre: str = ""
    dimensions: List[RubricDimension]
    is_default: bool = False


class RubricOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    school_id: Optional[int] = None
    name: str
    grade: str
    genre: str
    dimensions: List[RubricDimension]
    is_default: bool = False


class TaskCreate(BaseModel):
    class_id: int
    title: str = Field(min_length=1, max_length=200)
    grade: str = ""
    genre: str = ""
    word_limit: Optional[int] = None
    rubric_id: Optional[int] = None
    due_at: Optional[datetime] = None


class TaskPatch(BaseModel):
    title: Optional[str] = None
    grade: Optional[str] = None
    genre: Optional[str] = None
    word_limit: Optional[int] = None
    rubric_id: Optional[int] = None
    due_at: Optional[datetime] = None


class TaskOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    class_id: int
    title: str
    grade: str
    genre: str
    word_limit: Optional[int] = None
    rubric_id: Optional[int] = None
    created_by: int
    due_at: Optional[datetime] = None
    created_at: datetime
    submission_count: int = 0
    reviewed_count: int = 0
    corrected_count: int = 0


class SubmissionCreate(BaseModel):
    task_id: int
    student_id: int
    text: str = Field(min_length=1)


class SubmissionUpdate(BaseModel):
    text: str = Field(min_length=1)


class SubmissionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    task_id: int
    student_id: int
    source_type: str
    raw_text: Optional[str] = None
    ocr_text: Optional[str] = None
    clean_text: Optional[str] = None
    image_keys: List[str] = []
    status: str
    created_at: datetime
    updated_at: datetime
    student_name: str = ""
    student_no: str = ""


class BatchSubmissionItem(BaseModel):
    filename: str = ""
    detected_name: str = ""
    status: str = "error"  # created | appended | unmatched | error
    reason: str = ""
    student_id: Optional[int] = None
    student_name: str = ""
    student_no: str = ""
    submission: Optional[SubmissionOut] = None


class BatchSubmissionResult(BaseModel):
    total: int = 0
    matched: int = 0
    created: int = 0
    unmatched: int = 0
    items: List[BatchSubmissionItem] = []


class ScoreItem(BaseModel):
    score: float
    max: float
    comment: str = ""
    evidence: List[str] = []


class AnnotationOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: Optional[int] = None
    sentence_id: str = ""
    quote: str = ""
    type: str = "其他"
    severity: str = "suggestion"
    problem: str = ""
    suggestion: str = ""
    revised: str = ""
    source: str = "ai"
    status: str = "pending"


class AnnotationIn(BaseModel):
    id: Optional[int] = None
    sentence_id: str = ""
    quote: str = ""
    type: str = "其他"
    severity: str = "suggestion"
    problem: str = ""
    suggestion: str = ""
    revised: str = ""
    source: str = "teacher"
    status: str = "accepted"


class ReviewIn(BaseModel):
    annotations: List[AnnotationIn] = []
    scores: Dict[str, ScoreItem] = {}
    summary: str = ""
    strengths: List[str] = []
    improvements: List[str] = []
    next_steps: str = ""


class CorrectionResultOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    submission_id: int
    version: int
    ai_result: Dict[str, Any] = {}
    teacher_result: Optional[Dict[str, Any]] = None
    model: str = ""
    prompt_version: str = ""
    token_usage: Dict[str, Any] = {}
    final_score: Optional[float] = None
    reviewed_by: Optional[int] = None
    reviewed_at: Optional[datetime] = None
    annotations: List[AnnotationOut] = []


class JobOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    submission_id: int
    job_type: str
    status: str
    error: Optional[str] = None
    retries: int = 0
    started_at: Optional[datetime] = None
    finished_at: Optional[datetime] = None
    created_at: datetime


class ExportCreate(BaseModel):
    export_type: str  # pdf | csv
    submission_id: Optional[int] = None
    task_id: Optional[int] = None


class ExportOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: int
    export_type: str
    submission_id: Optional[int] = None
    task_id: Optional[int] = None
    download_url: str = ""
    created_at: datetime


class ImportResult(BaseModel):
    created: int = 0
    updated: int = 0
    total: int = 0
