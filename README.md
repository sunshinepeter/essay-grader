# 杏坛点睛 · 作文批改 App（Essay Grader）

面向中小学语文教师的原生作文批改应用（iPhone / iPad 通用）：**录入作文 → AI 初评（评分 + 逐句批注 + 总评）→ 教师复核 → 导出报告 → 学情统计**。
完整设计见 [DESIGN.md](./DESIGN.md)（v0.2，含客户端直连大模型离线方案）。

当前仓库内容：

| 目录 | 说明 | 状态 |
|---|---|---|
| `DESIGN.md` | 产品与技术设计文档 | v0.2 |
| `shared/` | 双端共享 AI 契约 `ai-contract.json`（Prompt / 词表 / 校验规则 / 默认维度 / 重试降级策略）与回放样卷 `fixtures/` | v1.0 |
| `server/` | FastAPI 后端（M1 MVP），启动时加载 `shared/ai-contract.json` | 已实现并通过 35 项自动化测试（含后台管理） |
| `ios/` | SwiftUI 客户端（iPhone / iPad 通用，M1 骨架，含直连大模型模式），构建时把 `shared/ai-contract.json` 复制进 App Bundle | 已实现并编译通过 |
| `macos/` | 原生 macOS 管理客户端（SwiftUI，调用同一套 `/api/admin/*` 接口） | 已实现并打包为 `.app` |

## 下载安装

前往 [GitHub Releases](https://github.com/sunshinepeter/essay-grader/releases/latest) 下载最新构建：

- **macOS 管理端**：`XingtanDianjing-Admin-macOS.zip`，解压后将 `杏坛点睛管理端.app` 拖入「应用程序」。应用为 ad-hoc 签名、未公证，首次打开如被拦截，请右键「打开」或执行 `xattr -dr com.apple.quarantine /Applications/杏坛点睛管理端.app`。
- **iOS 客户端**：`XingtanDianjing-iOS-unsigned.ipa`，未签名 IPA，需要用 Sideloadly / AltStore / 爱思助手等工具使用自己的 Apple ID 重签安装（免费 Apple ID 有效期约 7 天），或直接用 Xcode 打开 `ios/EssayGrader.xcodeproj` 运行到真机。
- `SHA256SUMS.txt` 为发布包的校验值。

推送 `v*` 标签（例如 `git tag v0.3.0 && git push origin v0.3.0`）会触发 [.github/workflows/release.yml](./.github/workflows/release.yml) 自动构建两个客户端并创建 Release。

---

## 服务端 `server/`

技术栈：Python 3.9+（3.12 生产镜像）、FastAPI、SQLAlchemy 2、SQLite（开发）/ PostgreSQL（生产）、PyJWT、fpdf2、httpx。
AI 与 OCR 均为可插拔 Provider：默认 `mock`（离线确定性输出，便于开发/演示/测试），可切换为任意 OpenAI 兼容接口。

### 本地启动

```bash
cd server
python3 -m venv .venv
.venv/bin/pip install -i https://pypi.tuna.tsinghua.edu.cn/simple -r requirements.txt   # 国内可用清华镜像
.venv/bin/python -m app.seed                    # 写入演示数据（admin / teacher 等）
.venv/bin/python -m uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

- 后台管理：<http://127.0.0.1:8000/admin/>（仅 `admin` 角色可登录；`/` 会自动跳转后台）
- 健康检查：<http://127.0.0.1:8000/api/health>
- Swagger 文档：<http://127.0.0.1:8000/docs>
- 演示账号：
  - 管理员 `admin / admin123`
  - 教师 `teacher / teacher123`（班级「初二(3)班」3 名学生、任务《我的暑假》）

### 后台管理（`/admin/`）

内置飞书风格的单页管理后台（纯静态 HTML/CSS/JS，无额外构建依赖），包含：

- **概览**：用户 / 班级 / 作文 / 模板 / 导出 / 存储占用统计，待审核提醒与最近操作审计。
- **注册审核**：新注册教师默认进入「待审核」，管理员可通过 / 拒绝 / 删除；通过后教师才能登录。可在「服务器配置」关闭注册审核。
- **用户与权限**：新增用户、修改姓名 / 角色（教师 / 管理员）/ 状态（正常 / 待审核 / 已停用 / 已拒绝）、重置密码、删除用户（级联清理其班级数据）；不能修改或删除当前登录的管理员自己。
- **班级管理**：查看全部学校班级，弹窗查看学生名单与作文任务，可单独删除学生、任务或整个班级。
- **数据中心**：按类别浏览 / 删除班级、任务、提交、评分模板、导出文件、审计日志；危险区支持按范围清空（需输入「确认清空」二次确认）。
- **AI 模型配置**：配置 LLM Provider / Base URL / 模型 / API Key / 超时 / OCR Provider，支持一键测试连接；API Key 只保存在服务端且接口仅返回掩码，不写日志。
- **服务器配置**：配置应用名称、CORS、上传限制、Token 有效期、是否开启注册审核，并展示数据库（脱敏）、存储目录、存储占用、上传隧道地址与版本号。

配置通过 `system_settings` 表持久化并覆盖环境变量默认值（启动时由 `apply_saved_settings` 重新加载）。若修改了 CORS 需重启服务端进程。

### macOS 管理客户端（`macos/EssayGraderAdmin`）

除浏览器页面外，仓库内置原生 macOS 桌面管理客户端「杏坛点睛管理端」（SwiftUI，macOS 14+），功能与 Web 后台对齐：概览、注册审核、用户与权限、班级管理、数据中心、AI 模型配置、服务器配置。

```bash
cd macos/EssayGraderAdmin
./build_app.sh                                  # Release 构建并打包 dist/杏坛点睛管理端.app（含图标与签名）
cp -R "dist/杏坛点睛管理端.app" /Applications/    # 安装到「应用程序」
open "/Applications/杏坛点睛管理端.app"
```

- 默认连接 `http://127.0.0.1:8000`，可在登录页展开「服务器地址」改为公网或局域网地址。
- 登录后 Access Token 保存在 macOS 钥匙串（Keychain，service `com.essaygrader.admin.client`），服务器地址保存在 `UserDefaults`；后端返回 401 时自动回到登录页。
- LLM API Key 只在保存时上传服务端，界面仅显示掩码，不在本地持久化明文。

### 配置（环境变量，前缀 `EG_`，见 `.env.example`）

| 变量 | 默认 | 说明 |
|---|---|---|
| `EG_DATABASE_URL` | `sqlite:///./essay_grader.db` | 生产示例：`postgresql+psycopg://essay:essay@db:5432/essay` |
| `EG_JWT_SECRET` | 开发默认值 | **生产必须改为 32+ 位随机串** |
| `EG_STORAGE_DIR` | `./storage` | 上传图片、导出 PDF/CSV 目录 |
| `EG_LLM_PROVIDER` | `mock` | `mock` 或 `openai`（OpenAI 兼容 `/chat/completions`） |
| `EG_LLM_BASE_URL` / `EG_LLM_API_KEY` / `EG_LLM_MODEL` | - | 切到 `openai` 时必填 |
| `EG_OCR_PROVIDER` | `mock` | `mock` 或 `openai_vision`（视觉模型识图） |
| `EG_REGISTRATION_REQUIRE_APPROVAL` | `true` | 新注册教师是否需要管理员在后台审核通过后才能登录 |
| `EG_PDF_FONT_PATH` | 自动探测 | 可选，指定导出 PDF 使用的中文字体（.ttf/.ttc） |

### 测试

```bash
cd server && .venv/bin/python -m pytest tests -q
```

覆盖：登录/刷新/鉴权、教师自助注册（`tests/test_register.py`：测试环境关闭审核时注册即登录、重复账号 409、非法输入 400、同校共享 school_id、独立教师自动建校）、后台管理（`tests/test_admin.py`：管理接口权限、注册待审核→通过→登录→拒绝/停用/删除、用户角色与密码管理及管理员自我保护、班级详情与级联删除、清空数据二次确认、LLM 配置 Key 掩码与审计不落密钥、服务器配置持久化）、管理员建号、班级与学生 CSV 导入、评分模板校验、任务 CRUD、跨教师/跨校隔离（403/404）、文本作文批改异步任务、防幻觉（批注 quote 必须能回贴原文）、维度裁剪（文本作文不评「卷面书写」）、教师复核（批注增删改、分数钳制、终评落库）、PDF/CSV 导出与下载鉴权、图片上传 + OCR 流程、批量拍照上传（`tests/test_batch_upload.py`：逐张 OCR 按姓名自动匹配学生、同一学生多页合并为一份作文、未匹配/非法文件逐条回报、文件名兜底匹配、跨教师鉴权）、重跑生成新版本、统计接口；以及共享 AI 契约一致性（`tests/test_contract.py`：服务端常量/校验/用户 Prompt 与 `shared/ai-contract.json` 及回放样卷逐字段一致，OpenAI 兼容 Provider 解析失败重试 ≤2 次后降级为「仅评分 + 总评」）。

> 共享契约：`shared/ai-contract.json` 是双端唯一的 Prompt / 输出 Schema / 批注词表 / 校验规则来源，可用 `EG_AI_CONTRACT_PATH` 覆盖路径；Docker 构建上下文为仓库根目录（`server/docker-compose.yml` 已配置 `context: ..`）以包含 `shared/`。

### API 概览

| 分组 | 路径 |
|---|---|
| 认证 | `POST /api/auth/login`、`POST /api/auth/register`（教师自助注册；开启审核时返回 `pending`，审核通过前不可登录）、`POST /api/auth/refresh`、`GET /api/auth/me` |
| 后台管理 | 页面 `/admin/`；接口 `GET /api/admin/overview`、`GET/POST /api/admin/users`、`PATCH/DELETE /api/admin/users/{id}`、班级/任务/提交/模板/导出/审计日志列表与删除、`POST /api/admin/data/clear`、`GET/PUT /api/admin/config/llm`、`POST /api/admin/config/llm/test`、`GET/PUT /api/admin/config/server`（均仅管理员） |
| 班级学生 | `GET/POST /api/classes`、`GET/POST /api/classes/{id}/students`、`POST /api/classes/{id}/students/import`（CSV，支持 UTF-8/GBK） |
| 评分模板 | `GET/POST /api/rubrics` |
| 任务 | `GET/POST /api/tasks`、`GET/PATCH /api/tasks/{id}` |
| 作文 | `POST /api/submissions`、`GET /api/submissions/{id}`、`GET /api/tasks/{id}/submissions`、`POST /api/tasks/{id}/submissions/batch`（多图批量上传：逐张 OCR 识别姓名并自动匹配班级学生，同一学生多页合并）、`POST /api/submissions/{id}/images`、`POST /api/submissions/{id}/ocr` |
| 批改/复核 | `POST /api/submissions/{id}/correct`（202 + job_id）、`GET /api/jobs/{id}`、`GET /api/submissions/{id}/result`、`PATCH /api/submissions/{id}/review` |
| 导出 | `POST /api/exports`（`pdf` 单篇报告 / `csv` 班级成绩表）、`GET /api/exports/{id}/download` |
| 统计 | `GET /api/stats/tasks/{id}`、`GET /api/stats/classes/{id}` |

### Docker

```bash
cd server
docker compose up --build -d      # API + PostgreSQL；首次启动后执行一次种子：
docker compose exec api python -m app.seed
```

### 生产化待办（M2+）

- 任务队列目前为进程内线程池（`app/services/jobs.py`），生产替换为 Redis + Celery/ARQ Worker；
- 图片存本地磁盘，生产替换为对象存储（MinIO/S3/OSS）+ 预签名直传；
- 数据库迁移引入 Alembic；WebSocket/SSE 推送任务进度。

---

## 客户端 `ios/`（iPhone / iPad 通用）

SwiftUI（iOS / iPadOS 17+），MVVM + async/await。工程为手工维护的 Xcode 工程 `EssayGrader.xcodeproj`（Xcode 16+ 同步文件夹，新增 Swift 文件无需改 pbxproj），`TARGETED_DEVICE_FAMILY = "1,2"`。

- **自适应布局**：按 `horizontalSizeClass` 适配。iPad 保持双栏（登录页品牌栏 + 表单、批改工作台原文 / 批注左右分栏、班级管理左侧班级列表 + 右侧学生）；iPhone 变为单栏（登录页单列滚动并收起品牌栏、批改工作台顶部「作文原文 / 批注与评分」分段切换且批改完成后自动切到批注页、班级管理单列 List、底部操作栏与设置页按钮自动换行），应用图标、启动屏复用同一资源目录，Info.plist 补充 iPhone 竖屏 / 横屏方向。
- 默认服务端地址在 `AppConfig.defaultServerURL`（`Core/AppState.swift`）中配置，当前指向公网隧道地址；登录页与设置页也可随时修改，本地模拟器调试时可改为 `http://127.0.0.1:8000`（App 启动时会自动把已保存的 127.0.0.1 / localhost 或失效临时隧道地址迁移回默认地址）。
- **批量拍照自动匹配学生**：任务详情 → 添加作文 →「批量拍照」可一次选择/拍摄最多 30 张手写作文照片；服务端逐张 OCR 识别姓名（支持「姓名：张三」标签、作文首行/开头姓名、文件名兜底）并按班级名单自动匹配学生，同一学生的多张照片合并为一份多页作文；未匹配或识别失败的照片会在结果中逐条说明原因，可切回「单篇录入」手动指定学生。
- 核心页面：登录/注册（登录页顶部切换，注册需填姓名、账号、密码并可选填学校名称；开启后台注册审核时提交后提示等待管理员审核，审核通过后才能登录（关闭审核则注册后自动登录）；同名学校共享学校 ID，不填则自动创建个人学校）、任务列表、任务详情（学生作文列表/录入/手写拍照 OCR/批改/导出）、批改工作台（原文高亮 ↔ 批注卡片 ↔ 评分复核 ↔ 确认复核）、学情看板、设置；「管理班级」支持建班、加学生、CSV 导入。
- **直连大模型模式（DESIGN.md 5.4）**：无法连接服务端时，可点登录页「进入直连大模型模式」或在登录后切到「设置 → 连接模式 → 仅直连大模型」；在「设置 → AI 模型」配置 OpenAI 兼容地址、模型名与 API Key（Key 仅存 Keychain，可测试连接并显示延迟、清除），App 直接调用大模型完成文本作文批改（同服务端 prompt / JSON 校验规则），任务、作文、结果与复核保存在本机，支持本地导出 PDF 报告、班级成绩 CSV 与本地学情统计。
- **契约与降级**：客户端校验逻辑由 `shared/ai-contract.json` 驱动（Xcode 构建阶段 `Copy shared ai-contract.json` 将其复制进 App Bundle）；模型输出非法 JSON 时自动重试 ≤2 次，仍失败则降级为「仅评分 + 总评、无逐句批注」并在界面提示。
- **模式与合规**：连接模式（自动 / 仅服务端 / 仅直连）在界面顶部常驻标识；首次进入直连模式弹窗告知「作文原文将直接发送至所选 LLM 供应商」，设置页提示勿在共用设备（iPad / iPhone）保存个人 Key；「仅服务端」离线时仅允许录入与暂存草稿，不发起端上 LLM 调用。

代码结构：`Core/`（Models、APIClient、AppState、OfflineStore、DirectLLM、AIContract、LocalPDF、LocalCSV、KeychainStore）+ `Features/`（LoginView、TaskListView、ClassManagerView、TaskDetailView、LocalTaskDetailView、ReviewWorkspaceView、StatsHomeView、SettingsView、Components）。

命令行编译验证（无需签名）：

```bash
cd ios
# 有匹配 SDK 的模拟器运行时：
xcodebuild -project EssayGrader.xcodeproj -scheme EssayGrader \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build

# 若本机仅装了较低版本模拟器运行时（例如 SDK 26.4 + 运行时 18.6），上面的 destination 会报不匹配，
# 可直接指定 SDK 编译（产物在 CONFIGURATION_BUILD_DIR）：
xcodebuild -project EssayGrader.xcodeproj -target EssayGrader -sdk iphonesimulator -configuration Debug \
  CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO ARCHS=arm64 \
  CONFIGURATION_BUILD_DIR=/tmp/essaygrader-build build
# 安装到已启动的 iPhone / iPad 模拟器：
xcrun simctl install booted /tmp/essaygrader-build/EssayGrader.app
xcrun simctl launch booted com.essaygrader.app
```
