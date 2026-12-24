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
    status: str = "active"


class QuotaStatusOut(BaseModel):
    enabled: bool = False
    quota_cny: float = 0.0
    custom_quota_cny: Optional[float] = None
    default_quota_cny: float = 0.0
    used_cny: float = 0.0
    remaining_cny: float = 0.0
    exceeded: bool = False
    input_price_cny_per_million: float = 0.0
    output_price_cny_per_million: float = 0.0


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
    status: str = "error"  # created | replaced | appended | unmatched | error
    reason: str = ""
    student_id: Optional[int] = None
    student_name: str = ""
    student_no: str = ""
    submission: Optional[SubmissionOut] = None


class BatchSubmissionResult(BaseModel):
    total: int = 0
    matched: int = 0
    created: int = 0
    replaced: int = 0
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


# ---------------------------------------------------------------------------
# Local workspace sync (iOS direct / offline mode -> server)
# ---------------------------------------------------------------------------


class SyncClassIn(BaseModel):
    client_id: int
    name: str = Field(min_length=1, max_length=64)
    grade: str = ""


class SyncStudentIn(BaseModel):
    client_id: int
    class_client_id: int
    student_no: str = ""
    name: str = Field(min_length=1, max_length=64)


class SyncTaskIn(BaseModel):
    client_id: int
    class_client_id: int
    title: str = Field(min_length=1, max_length=200)
    grade: str = ""
    genre: str = ""
    word_limit: Optional[int] = None


class SyncResultIn(BaseModel):
    version: Optional[int] = None
    ai_result: Dict[str, Any] = {}
    teacher_result: Optional[Dict[str, Any]] = None
    model: str = ""
    prompt_version: str = ""
    token_usage: Dict[str, Any] = {}
    final_score: Optional[float] = None
    reviewed_at: Optional[datetime] = None
    annotations: List[AnnotationIn] = []


class SyncSubmissionIn(BaseModel):
    client_id: int
    task_client_id: int
    student_client_id: int = 0
    student_name: str = ""
    student_no: str = ""
    source_type: str = "text"
    raw_text: Optional[str] = None
    ocr_text: Optional[str] = None
    clean_text: Optional[str] = None
    status: str = "pending"
    result: Optional[SyncResultIn] = None


class SyncRequest(BaseModel):
    classes: List[SyncClassIn] = []
    students: List[SyncStudentIn] = []
    tasks: List[SyncTaskIn] = []
    submissions: List[SyncSubmissionIn] = []


class SyncMapping(BaseModel):
    client_id: int
    server_id: int


class SyncSubmissionMapping(SyncMapping):
    student_id: int = 0
    image_count: int = 0


class SyncResponse(BaseModel):
    classes: List[SyncMapping] = []
    students: List[SyncMapping] = []
    tasks: List[SyncMapping] = []
    submissions: List[SyncSubmissionMapping] = []


# ---------------------------------------------------------------------------
# Admin console
# ---------------------------------------------------------------------------


class AdminUserOut(UserOut):
    status: str = "active"
    created_at: datetime
    school_name: str = ""
    class_count: int = 0
    quota_cny: Optional[float] = None
    effective_quota_cny: float = 0.0
    used_cny: float = 0.0
    remaining_cny: float = 0.0


class AdminUserUpdate(BaseModel):
    name: Optional[str] = Field(default=None, min_length=1, max_length=64)
    role: Optional[str] = None
    status: Optional[str] = None
    password: Optional[str] = Field(default=None, min_length=6, max_length=128)
    quota_cny: Optional[float] = Field(default=None, ge=0, le=1_000_000)
    use_default_quota: bool = False


class AdminUserQuotaUpdate(BaseModel):
    quota_cny: Optional[float] = Field(default=None, ge=0, le=1_000_000)
    reset_used: bool = False


class AdminQuotaConfigOut(BaseModel):
    enabled: bool = False
    default_quota_cny: float = 0.0
    input_price_cny_per_million: float = 0.0
    output_price_cny_per_million: float = 0.0
    total_used_cny: float = 0.0
    updated_at: Optional[datetime] = None


class AdminQuotaConfigUpdate(BaseModel):
    enabled: bool = False
    default_quota_cny: float = Field(ge=0, le=1_000_000)
    input_price_cny_per_million: float = Field(ge=0, le=100_000)
    output_price_cny_per_million: float = Field(ge=0, le=100_000)


class AdminQuotaUsageOut(BaseModel):
    id: int
    user_id: int
    user_name: str = ""
    user_login: str = ""
    submission_id: Optional[int] = None
    result_id: Optional[int] = None
    source: str = "server"
    model: str = ""
    prompt_tokens: int = 0
    completion_tokens: int = 0
    total_tokens: int = 0
    cost_cny: float = 0.0
    created_at: datetime


class AdminClassOut(BaseModel):
    id: int
    school_id: int
    school_name: str = ""
    name: str
    grade: str = ""
    teacher_id: int
    teacher_name: str = ""
    student_count: int = 0
    task_count: int = 0
    submission_count: int = 0
    created_at: datetime


class AdminTaskOut(BaseModel):
    id: int
    class_id: int
    class_name: str = ""
    school_id: int = 0
    school_name: str = ""
    title: str
    grade: str = ""
    genre: str = ""
    word_limit: Optional[int] = None
    created_by: int
    teacher_name: str = ""
    submission_count: int = 0
    reviewed_count: int = 0
    created_at: datetime


class AdminSubmissionOut(BaseModel):
    id: int
    task_id: int
    task_title: str = ""
    class_id: int = 0
    class_name: str = ""
    school_name: str = ""
    student_id: int
    student_name: str = ""
    source_type: str = "text"
    status: str = "pending"
    created_at: datetime
    updated_at: datetime


class AdminRubricOut(BaseModel):
    id: int
    school_id: Optional[int] = None
    school_name: str = ""
    name: str
    grade: str = ""
    genre: str = ""
    dimension_count: int = 0
    is_default: bool = False
    created_at: datetime


class AdminExportOut(BaseModel):
    id: int
    school_id: int
    school_name: str = ""
    export_type: str
    submission_id: Optional[int] = None
    task_id: Optional[int] = None
    created_by: int
    created_by_name: str = ""
    file_key: str
    file_exists: bool = False
    created_at: datetime


class AdminAuditOut(BaseModel):
    id: int
    user_id: Optional[int] = None
    user_name: str = ""
    action: str
    target: str = ""
    detail: Dict[str, Any] = {}
    created_at: datetime


class AdminClassDetail(BaseModel):
    klass: AdminClassOut
    students: List[StudentOut] = []
    tasks: List[AdminTaskOut] = []


class AdminLlmConfigOut(BaseModel):
    provider: str
    base_url: str
    model: str
    timeout_sec: int
    ocr_provider: str
    api_key_configured: bool = False
    api_key_masked: str = ""
    updated_at: Optional[datetime] = None


class AdminLlmConfigUpdate(BaseModel):
    provider: str
    base_url: str = ""
    model: str = ""
    api_key: Optional[str] = None
    clear_api_key: bool = False
    timeout_sec: int = Field(default=60, ge=5, le=600)
    ocr_provider: str = "mock"


class AdminServerConfigOut(BaseModel):
    app_name: str
    cors_origins: str
    max_upload_mb: int
    access_token_minutes: int
    refresh_token_days: int
    registration_require_approval: bool
    version: str
    database_url: str
    storage_dir: str
    storage_bytes: int = 0
    storage_files: int = 0
    upload_tunnel_url: Optional[str] = None
    updated_at: Optional[datetime] = None


class AdminServerConfigUpdate(BaseModel):
    app_name: str = Field(min_length=1, max_length=128)
    cors_origins: str = "*"
    max_upload_mb: int = Field(ge=1, le=200)
    access_token_minutes: int = Field(ge=5, le=10080)
    refresh_token_days: int = Field(ge=1, le=365)
    registration_require_approval: bool = True


class AdminDataClearIn(BaseModel):
    scope: str
    confirm: str = ""
