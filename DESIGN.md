# 作文批改 App 设计文档

- 版本：v0.2（草案）
- 日期：2026-12-21
- 状态：待评审（需求已确认：iPad 原生 App / 手写拍照 + 电子文本分阶段 / 中小学语文作文 / 学校级多用户）
- 变更记录：
  - v0.2：新增「客户端直连大模型」技术方案——iPad 无法连接服务端时，可直接调用教师自行配置的 LLM 地址与 API Key 完成批改（见 5.4）
  - v0.1：初稿

---

## 1. 背景与目标

### 1.1 背景

中小学语文教师批改作文工作量大：每位老师每周批改 30–100 篇、每篇 200–800 字，逐篇精批需要 1–3 分钟；批改反馈周期长，批语容易同质化，学校也缺乏结构化的学情数据。

### 1.2 产品目标

打造一款 **iPad 原生作文批改 App + 学校级服务端**，帮助语文教师完成：

> 导入作文 → AI 初批（评分 + 逐句批注 + 总评）→ 教师复核修订 → 导出/分发 → 学情沉淀

核心价值：

1. **减负**：AI 完成 70%–80% 的机械性批改（错别字、病句、标点、结构标注、维度评分初稿）。
2. **提质**：逐句批注 + 修改建议 + 总评，反馈更细、更一致；教师保留最终裁量权。
3. **沉淀**：学校形成统一的评分标准模板、学生作文档案和班级学情看板。

### 1.3 非目标（首版不做）

- 不替代教师做最终评分（AI 给初评，教师确认后才生效）。
- 不做学生实时互动教学、视频讲解。
- 不承诺全自动"零校对"手写识别。
- 不做对外开放的 SaaS 租户体系（学校内多用户部署；教师可在 iPad 登录页自助注册教师账号，填写相同学校名称即归入同一学校）。

---

## 2. 用户与角色

| 角色 | 说明 | 核心诉求 |
|---|---|---|
| **教师（主用户）** | 语文老师，日常在 iPad 上批改 | 批改快、批语准、可修改、好导出 |
| **教研组长 / 教务管理员** | 管理本校评分标准和教师账号 | 统一标准、查看全校/年级学情 |
| **系统管理员** | 运维部署、账号、备份 | 部署简单、数据安全、可观测 |
| **学生 / 家长（P2）** | 查看教师确认后的批改结果 | 看得懂、能带走（PDF/图片/链接） |

---

## 3. 核心场景与业务流程

### 3.1 主流程

```
教师登录 iPad App
   │
   ├─ 1. 管理班级与学生（手动添加 / CSV 导入）
   ├─ 2. 创建作文任务（题目、年级、体裁、评分标准模板）
   ├─ 3. 录入作文
   │      ├─ 电子文本：粘贴 / 导入 txt·docx / 截图 OCR（P0）
   │      └─ 手写拍照：iPad 相机多页连拍 → 服务端 OCR（P1）
   ├─ 4. 提交 AI 批改（异步任务，进度可见）
   │      ├─ 在线模式：上传/保存在服务端，由服务端调用大模型
   │      └─ 直连模式：无法连接服务端时，iPad 直接调用教师自配的 LLM 地址与 Key
   │      └─ OCR 校对 → 分段分句 → 逐句批注 → 维度评分 → 总评 → 升格建议
   ├─ 5. 教师复核（原文标注 ↔ 批注面板对照，接受/修改/删除，改分）
   ├─ 6. 归档并导出（单篇 PDF 批改报告 / 班级 CSV 成绩表）
   └─ 7. 学情看板（班级维度均值、共性问题、学生进步趋势）
```

### 3.2 关键设计原则

- **人机协同**：AI 是"助教"，所有结果进入"草稿态"，教师确认后才定稿；记录 `AI 原始结果` 与 `教师修订后结果` 两套数据，用于后续校准与评估。
- **原文不可变**：OCR 纠错结果作为独立字段保存，原文与纠错文本并存，批注必须能回贴到原文片段。
- **异步长任务**：OCR、AI 批改不阻塞界面，支持断点、重试、批量提交。
- **双通道 AI 执行**：批改流水线在服务端与 iPad 端各有一套实现，但共用同一份 Prompt、JSON Schema 与校验规则；服务端不可达时客户端切换到"直连大模型"模式（教师自配 LLM 地址与 Key），结果结构一致，恢复连接后可回传服务端。

---

## 4. 功能需求

### 4.1 P0 — MVP（首发必须）

| 模块 | 功能点 |
|---|---|
| 账号与组织 | 管理员创建学校/教师账号；教师管理班级与学生名单（含 CSV 导入）；JWT 登录；iPad 端持久登录 |
| 作文任务 | 创建任务（题目、学段年级、体裁、字数要求、评分模板）；任务列表与进度统计 |
| 作文录入 | 电子文本粘贴；txt/docx 导入；图片 OCR（拍照或相册）；支持一篇作文多页；OCR 结果人工校对界面 |
| AI 批改 | 五维评分（内容立意、结构组织、语言表达、错别字与标点、卷面书写〔仅手写照片〕）；每维分值 + 评分依据；逐句批注（定位原文片段、问题类型、严重度、修改建议与理由）；错别字/病句清单；总评（150–300 字，含亮点 + 改进方向） |
| 教师复核 | 左原文（高亮标注）/ 右批注面板；接受 / 修改 / 删除 AI 批注；调整分数；教师终评生效 |
| 直连模式（离线可用） | 无法连接服务端时，教师在 iPad 上配置 LLM 地址、API Key、模型名后，可直接调用大模型完成电子文本作文的 AI 初评与复核；本地保存任务/作文/批改结果，恢复连接后可回传服务端 |
| 导出 | 单篇 PDF 批改报告（原文 + 批注 + 分数 + 总评，在线或本地生成）；班级成绩 CSV |
| 基础统计 | 任务平均分、维度均值、分数分布 |

### 4.2 P1 — 增强

- 手写拍照链路强化：连续拍照、自动切边/旋转矫正、多页合并、质量检测（模糊/反光提示重拍）。
- 评分标准模板：按学段（小学高年级/初中/高中）、体裁（记叙/议论/说明）配置维度与权重；支持学校统一发布模板。
- 学生作文档案：个人历史作文、进步曲线、常错类别。
- 班级学情：共性问题汇总（错别字 TOP、语病类型分布）、优秀片段库。
- 升格示范：针对问题句给出 1–2 个修改示例（不代写全文）。
- 离线草稿增强：本地缓存完整班级/任务快照；直连模式下用视觉模型完成手写图片 OCR；恢复连接后增量同步与冲突解决（P0 已含文本作文的直连批改与本地暂存，见 5.4）。

### 4.3 P2 — 后续

- 学生/家长查看端（只读链接或小程序），查看教师确认后的报告。
- 语音评语（TTS 朗读总评/批注）。
- 学校已有系统对接（SSO、教务系统、Excel 花名册同步）。
- 作文素材库、题库、跨校教研共享。

---

## 5. 系统架构

### 5.1 总体架构

```
┌─────────────────────────────────┐        ┌──────────────────────────────────────────┐
│   iPad 客户端 (SwiftUI)          │        │              服务端 (单校部署)             │
│  ┌───────────────────────────┐  │        │                                          │
│  │ UI 层 (MVVM)               │  │  HTTPS │  ┌──────────┐   ┌────────────────────┐  │
│  │ 批改工作台 / 复核 / 统计     │  │◄──────►│  │ API 网关  │   │ 任务队列 Redis      │  │
│  ├───────────────────────────┤  │  REST  │  │ FastAPI  │──►│  Celery Workers    │  │
│  │ 本地存储 (SwiftData)       │  │ + WS   │  │ JWT/RBAC │   │  OCR / AI Pipeline │  │
│  ├───────────────────────────┤  │        │  └────┬─────┘   └─────────┬──────────┘  │
│  │ 本地 AI Pipeline（直连模式）│  │        │       │                   │             │
│  │ LLM 配置：地址/Key/模型名   │  │        │  ┌────▼─────┐  ┌──────────▼──────────┐  │
│  │ （Key 仅存 Keychain）       │  │        │  │PostgreSQL│  │ 对象存储 MinIO / S3  │  │
│  ├───────────────────────────┤  │        │  │ 业务数据  │  │ 作文图片 / PDF / 导出│  │
│  │ 相机 / PencilKit / PDF     │  │        │  └──────────┘  └─────────────────────┘  │
│  └──────────────┬────────────┘  │        │                                          │
└─────────────────┼───────────────┘        └───────────────┬──────────────────────────┘
                  │ 直连 HTTPS（仅服务端不可达时启用，      │ 出网 HTTPS
                  │ 使用用户自配的 LLM 地址与 Key）         │
                  ▼                                        ▼
                  └──────────►┌────────────────────────────┐
                              │ 外部 AI 服务                │
                              │ · OCR（云手写识别 / VLM）   │
                              │ · 大模型（批改 / 总评）      │
                              └────────────────────────────┘
```

> iPad 端有两条 AI 通道：**在线模式**经服务端调用大模型；**直连模式**在服务端不可达时由 iPad 直接调用用户自配的 OpenAI 兼容接口（详见 5.4）。

### 5.2 技术选型

| 层 | 选型 | 说明 |
|---|---|---|
| iPad 客户端 | SwiftUI（iPadOS 17+），MVVM + async/await | 原生体验；SwiftData 本地持久化；Keychain 存登录 token 与 LLM Key；URLSession 直连 OpenAI 兼容接口；相机 AVFoundation；PencilKit 手写批注（P1）；PDFKit 导出 |
| 服务端 | Python 3.12 + FastAPI + SQLAlchemy 2 + Alembic | AI/OCR SDK 生态最好；OpenAPI 自动文档；若团队偏 TS 可换 NestJS + BullMQ |
| 数据库 | PostgreSQL 16 | JSONB 存批注/结构化 AI 结果；全文检索（P1） |
| 缓存 / 队列 | Redis + Celery（或 ARQ） | 异步批改任务、限流、任务状态推送 |
| 对象存储 | MinIO（私有化）或 S3/OSS | 作文图片、PDF 报告；服务端签发短期预签名 URL |
| 实时通知 | WebSocket（或 SSE） | 批改任务进度、批量完成提醒 |
| 部署 | Docker Compose（起步）→ K8s（多校） | Nginx/Caddy 终止 HTTPS；单校推荐 4C8G 起步 |
| AI 接入 | 抽象 `LLMProvider` / `OCRProvider` 接口 | 模型可插拔（OpenAI 兼容接口 / 国内大模型），服务端与 iPad 端各自实现同一接口（端上为 URLSession 版），便于按校选择与降级 |
| 客户端直连 AI | OpenAI 兼容 `/chat/completions`（JSON 模式）+ 端上校验 | 教师自行配置 Base URL / API Key / 模型名；服务端不可达时端上直接调用大模型，Key 只存 Keychain，不经过服务端（见 5.4） |

### 5.3 AI 服务选型建议（可插拔，不绑定）

- **OCR（手写）**：优先云厂商手写体 OCR（如阿里云、腾讯云、讯飞手写识别），或视觉语言模型直接识图；实现上同时保留"云 OCR + LLM 纠错还原"与"VLM 直接转录"两条链路，按成本/准确率 A/B 选择。
- **批改大模型**：选择支持 **JSON Schema 结构化输出** 的模型（OpenAI 兼容接口；国内可选通义千问 / DeepSeek / 豆包 / Kimi 等，需满足数据合规要求）。
- **模型分级**：OCR 纠错/错别字检查用小模型；评分+批注+总评用强模型；通过配置按任务切换。

### 5.4 客户端直连大模型（离线 / 直连模式，v0.2 新增）

**目标**：iPad 无法连接学校服务端（断网、校内服务器维护、外出等）时，教师仍可在 iPad 上完成"录入 → AI 初评 → 复核 → 本地导出"的文本作文批改闭环，不依赖服务端转发。

**连接模式**（设置页可配置）：

| 模式 | 行为 |
|---|---|
| 自动（默认） | 批改前探测服务端健康检查；可达走服务端，不可达则自动切换到直连模式，并在界面顶部显示"直连模式"标识 |
| 仅服务端 | 只走服务端；不可达时仅允许录入与本地草稿 |
| 仅直连 | 不依赖服务端，始终由 iPad 直接调用 LLM（适合未部署服务端的个人教师） |

**客户端 LLM 配置**（设置 → AI 模型）：

- `baseURL`：OpenAI 兼容接口地址（如 `https://api.deepseek.com/v1`、`https://dashscope.aliyuncs.com/compatible-mode/v1`、自建网关）。
- `apiKey`：教师自行申请或学校统一发放；**仅存 iPad Keychain（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`），不上传服务端、不写入日志、不随 iCloud 同步**，界面仅显示掩码，支持一键清除。
- `model`：模型名；可分别配置"快速模型"（OCR 纠错/错别字）与"强模型"（评分 + 批注 + 总评）。
- **测试连接**：发送一条最小请求，验证地址 / Key / 模型可用性，返回延迟与具体错误。
- 可选：管理员可在服务端维护"推荐模型配置"（仅含 baseURL 与 model，不含 Key），客户端可一键填入。

**端上 AI Pipeline**（与服务端同构）：

1. 分段分句 → 生成 `sentence_id`；
2. 拼装与 6.3 相同的 Prompt 模板 → 调用 `POST {baseURL}/chat/completions`（`response_format: json_object` 或供应商等价参数）；
3. JSON 解析 → Schema 校验 → `quote` 原文匹配防幻觉 → 分数钳制与权重汇总（规则同服务端 `ai/validation`）；
4. 写入本地 `CorrectionResult`，标记 `execution_mode = local`、`model`、`token_usage`（若接口返回）。

**双端一致性契约**：Prompt 模板、`promptVersion`、输出 JSON Schema、批注类型词表与校验规则沉淀为一份共享契约文件（`shared/ai-contract.json`），服务端 Python 与 iPad Swift 各实现一份加载/校验器，CI 用同一组样卷回放验证两端输出结构一致。

**手写图片**：P0 直连模式仅覆盖电子文本；P1 起可用同一 Base URL 的视觉模型（`image_url` 多模态输入）做 OCR 转录，或提示联网后走服务端 OCR。

**本地存储与同步**：

- SwiftData 本地存：班级 / 学生 / 任务快照、作文文本、批改结果与批注、导出记录；本地主键用 UUID，附 `server_id` 与 `sync_status(pending / synced / conflict)`。
- 直连模式产生的数据默认 `pending`；恢复服务端连接后提示教师同步：按 `server_id` 匹配已有任务 / 学生并上传（走现有 REST API）；若服务端已有该作文的更新版本则标记 `conflict`，由教师选择保留哪一版（默认保留最近复核版）。
- 导出：单篇 PDF 用 PDFKit 在端上生成（版式与服务端 PDF 报告对齐）；班级 CSV 可本地生成。

**安全与合规**：

- 设置页与首次使用弹窗告知：直连模式下作文原文将直接发送到所选 LLM 供应商；有"数据不出境 / 不出校"要求的学校应指定合规供应商或改用服务端统一网关。
- 提示勿在共用 iPad 上保存个人 API Key；支持一键清除 Key。
- 直连模式结果同样为草稿态，导出报告保留"AI 初评，待教师复核 / 教师已复核"标记。

**已知限制**：

- 直连模式无法访问服务端专属数据（其他教师的模板、学校级统计），仅基于本地缓存工作。
- 依赖所选模型稳定输出合法 JSON；解析失败按与服务端相同的策略重试（≤2 次）后降级为"仅评分 + 总评、无逐句批注"。

---

## 6. AI 批改 Pipeline 设计（核心）

### 6.1 流水线

```
图片/文本
  │
  ▼
[1] 预处理：图片质量检测（模糊/过曝）→ 切边/旋转 → OCR
  │
  ▼
[2] 文本还原：LLM 基于 OCR 结果纠错还原（保留原始 OCR 文本字段）
  │          输出 {cleanText, corrections[{from,to,reason}], confidence}
  ▼
[3] 分段分句：按段落 → 句子切分，生成稳定 sentence_id
  │
  ▼
[4] 批注分析：逐句输出结构化批注（见 6.2）
  │
  ▼
[5] 维度评分：读取评分模板 Rubric → 每维度 {score, maxScore, evidence[], comment}
  │            + 总分（按权重）；输出必须落在模板分值范围内
  ▼
[6] 总评生成：亮点（引用原句）+ 改进方向（2-3 条可执行建议）+ 练习建议
  │
  ▼
[7] 校验落库：JSON Schema 校验 → quote 必须能在原文中定位（防幻觉，匹配不上则丢弃或重试）
  │           → 写入 CorrectionResult（AI 原始结果，状态：待复核）
```

> 双端执行：本节流程、Schema、Prompt 与校验规则同时适用于**服务端 Pipeline** 与 **iPad 直连模式**（见 5.4）。iPad 端实现 [3]–[7] 步（文本输入场景跳过 [1][2]），两端共用同一 `promptVersion` 与 `shared/ai-contract.json` 契约文件；结果中记录 `execution_mode(server / local)`，离线结果回传后可与在线结果做同口径评测。

### 6.2 批注结构化输出 Schema（示例）

```json
{
  "annotations": [
    {
      "id": "a1",
      "sentenceId": "p2-s3",
      "quote": "我们玩得很开心，然后回家了。",
      "type": "用词不当 | 错别字 | 语病 | 标点 | 内容空泛 | 结构 | 修辞建议 | 其他",
      "severity": "error | warning | suggestion",
      "problem": "一句话说明问题",
      "suggestion": "修改建议（具体、可操作）",
      "revised": "修改示例句（可选）"
    }
  ],
  "scores": {
    "content":     { "score": 22, "max": 30, "comment": "…", "evidence": ["p1-s2"] },
    "structure":   { "score": 13, "max": 20, "comment": "…" },
    "language":    { "score": 15, "max": 20, "comment": "…" },
    "mechanics":   { "score": 8,  "max": 10, "comment": "…" },
    "handwriting": { "score": 8,  "max": 10, "comment": "…（仅手写照片时启用）" }
  },
  "summary": "总评 150–300 字",
  "strengths": ["亮点1（引用原句）", "亮点2"],
  "improvements": ["改进方向1（可执行）", "改进方向2"],
  "nextSteps": "下一步练习建议"
}
```

### 6.3 Prompt 工程与质量控制

- **版本化**：Prompt 模板入库（`prompt_version` 字段落到每次批改结果中），支持回归测试与 A/B。
- **防幻觉**：批注的 `quote` 必须通过原文子串匹配（容错去空白/标点）；校验失败自动重试（≤2 次）或丢弃该条。
- **评分校验**：`score ∈ [0, max]`；各维度按模板权重汇总总分；分数异常（与教师历史评分偏差过大）标记提示。
- **降级与重试**：LLM 超时/输出非法 JSON → 指数退避重试；主模型失败切备用模型；任务级失败可人工重跑。
- **直连模式同规则**：iPad 端直连大模型时复用同一 Prompt、Schema 校验、quote 匹配与重试策略，并在结果中记录 `execution_mode`、`model`、`prompt_version`，保证离线结果同步回服务端后统计与回归评测口径一致。
- **成本控制**：脏文本缓存；批量相似请求合并；按学段长度限制 max_tokens；记录每次调用的 token 消耗（成本看板）。
- **评测体系**：
  - 建设分学段标注样卷集（每学段 50–100 篇，教师标注参考答案与分数）；
  - 指标：批注精确率/召回率、维度分与教师分的一致性（Pearson / Spearman / 平均绝对误差）、教师采纳率（复核时保留的 AI 批注占比）；
  - 每次 Prompt/模型变更必须跑回归评测。

---

## 7. 数据模型（概要）

| 表 | 关键字段 | 说明 |
|---|---|---|
| `schools` | id, name, settings | 学校（单校部署也保留，便于多校扩展） |
| `users` | id, school_id, role(admin/teacher), name, email/phone, password_hash, status | 账号 |
| `classes` | id, school_id, name, grade, teacher_id | 班级 |
| `students` | id, class_id, student_no, name | 学生（最小化个人信息，不存敏感信息） |
| `essay_tasks` | id, class_id, title, grade, genre, word_limit, rubric_id, created_by, due_at | 作文任务 |
| `rubric_templates` | id, school_id, name, grade, genre, dimensions JSONB | 评分模板（维度/分值/权重） |
| `submissions` | id, task_id, student_id, source_type(text/image/both), raw_text, ocr_text, clean_text, image_keys JSONB, status | 单篇作文；状态机：`pending → ocr_done → correcting → corrected → reviewed → archived` |
| `correction_jobs` | id, submission_id, job_type, status, error, retries, started_at, finished_at | 异步任务 |
| `correction_results` | id, submission_id, version, ai_result JSONB, teacher_result JSONB, execution_mode(server/local), model, prompt_version, token_usage, final_score, reviewed_by, reviewed_at | AI 原始结果 + 教师修订结果；记录批改由服务端还是客户端直连执行 |
| `annotations` | id, submission_id, sentence_id, quote, type, severity, problem, suggestion, revised, source(ai/teacher), status(accepted/edited/rejected) | 拆表便于查询统计 |
| `exports` | id, submission_id/task_id, file_key, type(pdf/csv), created_by | 导出文件 |
| `audit_logs` | id, user_id, action, target, detail JSONB, created_at | 审计日志（AI 结果修改留痕） |

存储约定：图片与 PDF 存对象存储，数据库只存 key；软删除；所有 AI 结构化结果保留原文 JSON 快照。

**客户端本地库（SwiftData，直连模式）**：

- 表结构与服务端对齐：`LocalClass / LocalStudent / LocalTask / LocalSubmission / LocalResult / LocalAnnotation / LocalExport`，主键为 UUID，附 `server_id`（可为空）、`sync_status(pending / synced / conflict)`、`updated_at`、`execution_mode`；导出文件存 App 沙盒 `Documents/exports/`。
- LLM 配置（baseURL / model / apiKey）不属于业务库：baseURL 与 model 存 `UserDefaults`，**apiKey 只存 Keychain**，不进入 SwiftData、备份与日志。

---

## 8. API 设计概要（REST + JWT）

| 分组 | 方法 & 路径 | 说明 |
|---|---|---|
| 认证 | `POST /api/auth/login`、`POST /api/auth/register`、`POST /api/auth/refresh`、`POST /api/auth/logout` | JWT（access 短效 + refresh）；`register` 自助注册教师账号并直接返回 token（角色固定 teacher，按 `school_name` 加入或创建学校） |
| 班级学生 | `GET/POST /api/classes`、`GET/POST /api/classes/{id}/students`、`POST /api/classes/{id}/students/import` | CSV 导入学生 |
| 任务 | `GET/POST /api/tasks`、`GET/PATCH /api/tasks/{id}` | 作文任务 |
| 模板 | `GET/POST/PATCH /api/rubrics` | 评分模板 |
| 作文 | `POST /api/submissions`（文本/元信息）、`POST /api/tasks/{id}/submissions/batch`（多图批量上传：逐张 OCR 识别姓名并自动匹配班级学生，同一学生多页合并）、`POST /api/submissions/{id}/images`（预签名直传）、`POST /api/submissions/{id}/ocr` | 录入与 OCR |
| 批改 | `POST /api/submissions/{id}/correct`（返回 job_id）、`GET /api/jobs/{job_id}`、`GET /api/submissions/{id}/result` | 异步批改；WebSocket `/ws/jobs` 推送进度 |
| 复核 | `PATCH /api/submissions/{id}/review` | 提交教师终评：批注增删改、分数、总评 |
| 导出 | `POST /api/exports`（单篇 PDF / 班级 CSV）、`GET /api/exports/{id}` | 生成后返回下载链接 |
| 统计 | `GET /api/stats/tasks/{id}`、`GET /api/stats/classes/{id}` | 维度均值、分布、共性问题 |
| 管理 | `GET/POST /api/admin/users` | 管理员建账号（P0 简化） |
| 客户端直连（不经服务端） | `GET {baseURL}/models`、`POST {baseURL}/chat/completions` | 仅由 iPad 以 `Authorization: Bearer <用户自配 Key>` 调用；用于测试连接与离线批改；服务端不参与、不存储 Key |

约定：统一错误结构；上传走预签名 URL 直传对象存储；分页 cursor；全部接口带 `school_id` 租户隔离校验。

**客户端本地模式说明**：服务端不可达时，iPad 不调用上述 `/api/*`，而是读取本地 SwiftData 快照并直接请求用户配置的 OpenAI 兼容接口；后续同步仍复用上表 REST API（增量同步、冲突标记可在后续版本以 `sync_status` 字段扩展）。

---

## 9. 客户端页面设计（iPad 双栏 / iPhone 单栏自适应）

> 客户端为 iPhone / iPad 通用 App（iOS 17+）。iPad 横竖屏使用左右分栏；iPhone 等紧凑宽度设备改为单栏：登录页单列、批改工作台在顶部以「作文原文 / 批注与评分」分段切换、班级管理为单列列表、底部操作栏与设置按钮自动换行。

| 页面 | 要点 |
|---|---|
| 登录 | 学校/账号密码；记住登录态（Keychain） |
| 首页 / 任务列表 | 按班级筛选；卡片显示批改进度（已批改/总数）、待复核数量；顶部状态条显示当前模式（在线 / 直连模式 / 离线） |
| 任务详情 / 作文列表 | 学生 × 状态；批量提交 AI 批改；批量导出；筛选（待批改/已批改/待复核）；直连模式下使用本地缓存数据并标注"本地"来源 |
| 作文录入 | 三种入口：粘贴文本 / 导入文件 / 拍照或选图；拍照支持多页连拍、自动裁边提示；OCR 结果可校对 |
| **批改工作台（核心）** | 分栏布局：左侧原文按段/句渲染，批注高亮配色（红=错误、黄=警告、蓝=建议）；右侧批注卡片列表 + 维度评分表；点击批注 ↔ 原文联动高亮；Apple Pencil 在原文上手写圈注（P1） |
| 教师复核 | 批注卡片可 接受/修改/删除/新增；分数可调（显示 AI 分与教师分对比）；一键"确认定稿" |
| 报告预览与分享 | PDF 预览、系统分享（AirDrop/文件/打印）；模板含学校抬头 |
| 统计看板 | 班级总分分布、五维雷达/柱状图、错别字/语病 TOP 列表、学生进步曲线（P1） |
| 设置 | 连接模式（自动 / 仅服务端 / 仅直连）；AI 模型配置（Base URL / API Key〔Keychain，掩码显示〕/ 模型名 / 测试连接 / 清除 Key）；评分模板选择；账号信息；本地缓存与待同步条目管理；导出记录 |

交互原则：批改操作单手可达；所有 AI 结果有"待确认"视觉状态；任何教师修改自动保存草稿。

---

## 10. 非功能需求

| 类别 | 指标 |
|---|---|
| 性能 | OCR 单页 ≤ 5s；600 字作文 AI 批改 ≤ 30s（P95）；列表页首屏 ≤ 1s；支持批量 50 篇排队处理 |
| 并发 | 单校 100 教师同时在线；批改队列峰值 ≥ 20 并发任务（Worker 可水平扩展） |
| 可用性 | 服务端 99.5%（校内）；客户端离线草稿不丢数据，服务端不可达时可切换直连大模型完成文本作文批改；AI 外部服务故障时任务排队可重试 |
| 安全 | HTTPS；RBAC（admin/teacher）；租户隔离；对象存储预签名短时效；敏感字段日志脱敏；密码 bcrypt/argon2；客户端 LLM API Key 仅存 Keychain、不上传服务端、不写日志 |
| 合规 | 未成年人个人信息最小化采集；数据境内存储；可私有化部署；AI 生成内容标记（报告体现"AI 初批 + 教师复核"）；导出可追溯 |
| 可观测 | 结构化日志 + 请求 ID；任务队列监控；AI 调用成功率/延迟/token 成本看板；每日自动备份 PostgreSQL 与对象存储 |
| 可维护 | OpenAPI 文档；数据库迁移 Alembic；Prompt 模板与代码分离 |

---

## 11. 部署与分发

- **服务端**：Docker Compose（Nginx/Caddy + API + Worker + PostgreSQL + Redis + MinIO）；单校 4C8G 起步；提供一键部署脚本与环境变量模板；每日备份脚本。
- **iPad App**：Apple Developer Program（学校组织账号）；内测走 TestFlight，正式分发走 App Store；需准备隐私清单（Privacy Manifest）、学生数据处理说明、教育类目审核材料。
- **环境**：dev / staging（试用校）/ prod（本校）。

---

## 12. 里程碑建议

| 阶段 | 周期（估） | 交付物 |
|---|---|---|
| M0 需求确认与原型 | 1–2 周 | 原型图（批改工作台/复核）、评分模板草案、标注样卷集与 Prompt 基线实验 |
| M1 MVP | 4–6 周 | 服务端（账号/班级/任务/文本与图片录入/OCR/AI 批改/导出）+ iPad 端主流程（含文本作文直连大模型模式与本地暂存）；1 个班内测 |
| M2 试点打磨 | 3–4 周 | 教师复核体验打磨、统计看板、批量能力；2–3 个班试点并收集采纳率数据 |
| M3 校级发布 | 3–4 周 | 手写拍照链路强化、模板管理、校级部署与备份、TestFlight 分发、培训文档 |

---

## 13. 风险与开放问题

| 风险 | 影响 | 应对 |
|---|---|---|
| 手写 OCR 准确率（字迹潦草、涂改、拍照质量） | 批改对象错误 | 质量检测 + 重拍引导；OCR 原文与纠错文本并存；人工校对节点；多引擎 fallback |
| AI 评分与教师标准不一致 | 教师不信任、弃用 | AI 只作初评；教师终评；按校模板校准；展示评分依据；持续用教师采纳率/分差调 Prompt |
| 大模型成本与延迟 | 批量批改慢/贵 | 模型分级、分段并行、缓存、批量队列、成本看板 |
| 未成年人数据合规 | 合规风险 | 最小化采集、境内存储、私有化选项、权限隔离、审计日志；直连模式首次开启弹窗告知原文将发送至用户所选 LLM 供应商 |
| 直连模式下 API Key 在设备端泄露或被滥用 | 凭据泄露、费用损失 | Key 仅存 Keychain、不落日志不上传；掩码显示与一键清除；提示勿在共用设备保存；学校可统一发放限额 Key 或要求走服务端网关 |
| 客户端直连与服务端批改结果不一致 | 统计口径混乱、教师困惑 | 两端共用同一份 Prompt / JSON Schema / 校验契约与 `promptVersion`；结果记录 `execution_mode`；用同一组样卷对两端做回归评测 |
| 直连模型不支持稳定 JSON 输出或网络受限 | 离线批改失败 | 测试连接时校验 JSON 模式支持；失败重试 ≤2 次后降级为"仅评分 + 总评"；界面给出更换模型/联网提示 |
| iPad 原生开发与 App Store 审核周期 | 上线延迟 | TestFlight 先内测；隐私清单提前准备 |

**待确认的开放问题**

1. 大模型 / OCR 供应商：是否有校内指定的国产模型（数据不出校/不出境要求）？
2. 是否需要私有化部署到学校机房（无公网），还是租用云服务器？
3. P2 学生/家长查看端是否为首期硬需求？
4. 学校现有学生名单格式（Excel/教务系统）是否需要直接对接？
5. 是否需要支持英语作文（后续扩展成本评估）？

---

## 14. 下一步

1. 评审本文档并确认第 13 节开放问题（含直连模式默认连接策略、是否允许教师自配外部 LLM）；
2. 输出 iPad 端低保真原型（批改工作台、复核页、任务列表、设置-AI 模型配置）；
3. 准备 20–30 篇标注样卷，跑 Prompt 基线实验，验证批注质量与评分一致性；
4. 落地 `shared/ai-contract.json`（Prompt、Schema、校验规则），搭建服务端骨架（FastAPI + PostgreSQL + Redis）与 iPad 工程骨架（含直连模式与本地 SwiftData 存储），进入 M1 开发。
