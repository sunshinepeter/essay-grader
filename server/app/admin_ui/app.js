const state = {
  token: localStorage.getItem('eg_admin_token') || '',
  user: null,
  page: 'overview',
  dataTab: 'classes',
  users: [],
  classes: [],
  modalConfirmResolve: null,
  typedConfirmResolve: null,
  typedExpected: '',
};

const PAGE_META = {
  overview: ['概览', '后台运行状态与待办事项'],
  approvals: ['注册审核', '审核新注册教师账号，通过后才可登录使用'],
  users: ['用户与权限', '管理账号角色、启用状态、密码与删除账号'],
  quota: ['额度管理', '以人民币计价的 AI 批改额度开关、默认额度与用户额度'],
  classes: ['班级管理', '查看后台全部班级、学生与作文任务'],
  data: ['数据中心', '浏览与清理后台班级、任务、提交、模板与导出数据'],
  llm: ['AI 模型配置', '配置服务端批改所调用的大模型与 OCR Provider'],
  server: ['服务器配置', '调整服务端参数并查看运行信息'],
};

const API = {
  async request(method, path, body, opts = {}) {
    const headers = { 'Content-Type': 'application/json' };
    if (state.token && !opts.noAuth) headers.Authorization = 'Bearer ' + state.token;
    let res;
    try {
      res = await fetch(path, {
        method,
        headers,
        body: body !== undefined && body !== null ? JSON.stringify(body) : undefined,
      });
    } catch (e) {
      throw new Error('网络请求失败，请检查服务器是否运行');
    }
    if (res.status === 401 && !opts.noAuth) {
      handleSessionExpired();
      throw new Error('登录已过期，请重新登录');
    }
    const text = await res.text();
    let data = null;
    try { data = text ? JSON.parse(text) : null; } catch (e) { data = text; }
    if (!res.ok) {
      let detail = data && data.detail ? data.detail : (typeof data === 'string' && data ? data : `请求失败（HTTP ${res.status}）`);
      if (Array.isArray(detail)) detail = detail.map((d) => d.msg || JSON.stringify(d)).join('；');
      throw new Error(detail);
    }
    return data;
  },
  get(path) { return this.request('GET', path); },
  post(path, body) { return this.request('POST', path, body); },
  put(path, body) { return this.request('PUT', path, body); },
  patch(path, body) { return this.request('PATCH', path, body); },
  del(path) { return this.request('DELETE', path); },
};

function $(id) { return document.getElementById(id); }

function esc(value) {
  if (value === null || value === undefined) return '';
  return String(value)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function fmtDate(value) {
  if (!value) return '—';
  const d = new Date(value.endsWith('Z') ? value : value + 'Z');
  if (isNaN(d.getTime())) return esc(value);
  const pad = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

function fmtCNY(value, digits = 2) {
  const n = Number(value || 0);
  if (!isFinite(n)) return '¥0.00';
  return '¥' + n.toFixed(digits);
}

function fmtTokens(value) {
  const n = Number(value || 0);
  if (n >= 1000000) return (n / 1000000).toFixed(2) + 'M';
  if (n >= 1000) return (n / 1000).toFixed(1) + 'K';
  return String(n);
}

function fmtBytes(bytes) {
  const n = Number(bytes || 0);
  if (n < 1024) return n + ' B';
  if (n < 1024 * 1024) return (n / 1024).toFixed(1) + ' KB';
  if (n < 1024 * 1024 * 1024) return (n / 1024 / 1024).toFixed(1) + ' MB';
  return (n / 1024 / 1024 / 1024).toFixed(2) + ' GB';
}

function roleBadge(role) {
  return role === 'admin'
    ? '<span class="badge badge-blue">管理员</span>'
    : '<span class="badge badge-gray">教师</span>';
}

function statusBadge(status) {
  const map = {
    active: ['badge-green', '正常'],
    pending: ['badge-orange', '待审核'],
    disabled: ['badge-gray', '已停用'],
    rejected: ['badge-red', '已拒绝'],
  };
  const item = map[status] || ['badge-gray', status || '未知'];
  return `<span class="badge ${item[0]}">${esc(item[1])}</span>`;
}

function toast(message, type = '') {
  const root = $('toastRoot');
  const el = document.createElement('div');
  el.className = 'toast ' + type;
  el.textContent = message;
  root.appendChild(el);
  setTimeout(() => el.remove(), 3200);
}

function loadingHtml(text = '加载中…') {
  return `<div class="card loading">${esc(text)}</div>`;
}

function modalBodyOpen(title, bodyHtml, footerHtml = '') {
  $('modalTitle').textContent = title;
  $('modalBody').innerHTML = bodyHtml;
  $('modalFooter').innerHTML = footerHtml;
  $('modal').hidden = false;
}

function settleModal(value) {
  const r = state.modalConfirmResolve;
  const tr = state.typedConfirmResolve;
  state.modalConfirmResolve = null;
  state.typedConfirmResolve = null;
  state.typedExpected = '';
  if (r) r(value);
  if (tr) tr(value);
}

function closeModal() {
  $('modal').hidden = true;
  settleModal(null);
}

function confirmDialog(title, message, confirmText = '确认删除') {
  return new Promise((resolve) => {
    state.modalConfirmResolve = resolve;
    modalBodyOpen(
      title,
      `<p style="margin:4px 0 8px;line-height:1.7;color:var(--text-2)">${esc(message)}</p>`,
      `<button class="btn btn-ghost" data-action="modal-close">取消</button>
       <button class="btn btn-danger" data-action="modal-confirm">${esc(confirmText)}</button>`
    );
  });
}

function typedConfirmDialog(title, guide, expected, confirmText) {
  return new Promise((resolve) => {
    state.typedConfirmResolve = resolve;
    state.typedExpected = expected;
    modalBodyOpen(
      title,
      `<p style="margin:4px 0 12px;line-height:1.7;color:var(--text-2)">${esc(guide)}</p>
       <label class="field"><span>请输入「${esc(expected)}」以确认</span>
       <input id="typedConfirmInput" type="text" autocomplete="off" placeholder="${esc(expected)}" /></label>`,
      `<button class="btn btn-ghost" data-action="modal-close">取消</button>
       <button class="btn btn-danger" data-action="typed-confirm">${esc(confirmText)}</button>`
    );
    const input = $('typedConfirmInput');
    if (input) input.focus();
  });
}

function showLogin() {
  $('appShell').hidden = true;
  $('loginView').hidden = false;
}

function showApp() {
  $('loginView').hidden = true;
  $('appShell').hidden = false;
  $('meName').textContent = state.user?.name || '管理员';
  $('meLogin').textContent = state.user?.login || 'admin';
  $('meAvatar').textContent = (state.user?.name || '管').slice(0, 1);
}

function handleSessionExpired() {
  state.token = '';
  state.user = null;
  localStorage.removeItem('eg_admin_token');
  closeModal();
  showLogin();
}

function setPendingBadge(count) {
  const badge = $('pendingBadge');
  if (count > 0) {
    badge.textContent = String(count);
    badge.hidden = false;
  } else {
    badge.hidden = true;
  }
}

async function refreshPendingBadge() {
  try {
    const rows = await API.get('/api/admin/users?status=pending');
    setPendingBadge(rows.length);
  } catch (e) { /* ignore badge errors */ }
}

async function loadPage(page) {
  if (!PAGE_META[page]) page = 'overview';
  state.page = page;
  document.querySelectorAll('.nav-item').forEach((el) => {
    el.classList.toggle('active', el.dataset.page === page);
  });
  const meta = PAGE_META[page];
  $('pageTitle').textContent = meta[0];
  $('pageSubtitle').textContent = meta[1];
  $('pageContent').innerHTML = loadingHtml();
  try {
    if (page === 'overview') await renderOverview();
    else if (page === 'approvals') await renderApprovals();
    else if (page === 'users') await renderUsers();
    else if (page === 'quota') await renderQuota();
    else if (page === 'classes') await renderClasses();
    else if (page === 'data') await renderData();
    else if (page === 'llm') await renderLlm();
    else if (page === 'server') await renderServer();
  } catch (e) {
    $('pageContent').innerHTML = `<div class="error-card">加载失败：${esc(e.message)}</div>`;
  }
}

// ---------------------------------------------------------------------------
// Overview
// ---------------------------------------------------------------------------

function statCard(label, value, sub, color) {
  return `<div class="stat-card">
    <div class="stat-top"><span class="stat-label">${esc(label)}</span>
      <span class="stat-dot" style="background:${color || 'var(--primary)'}"></span></div>
    <div class="stat-value">${esc(value)}</div>
    <div class="stat-sub">${esc(sub || '')}</div>
  </div>`;
}

function auditRows(logs) {
  if (!logs || !logs.length) return `<tr><td colspan="4" class="empty-cell">暂无操作记录</td></tr>`;
  return logs.map((l) => `<tr>
    <td class="cell-muted">${esc(fmtDate(l.created_at))}</td>
    <td>${esc(l.user_name)}</td>
    <td><span class="badge badge-gray">${esc(l.action)}</span></td>
    <td class="cell-muted">${esc(l.target || '—')}</td>
  </tr>`).join('');
}

async function renderOverview() {
  const [data, pending] = await Promise.all([
    API.get('/api/admin/overview'),
    API.get('/api/admin/users?status=pending'),
  ]);
  setPendingBadge(pending.length);
  const c = data.counts;
  const s = data.storage;
  const pendingHtml = pending.length
    ? `<div class="table-wrap"><table>
        <thead><tr><th>姓名</th><th>账号</th><th>学校</th><th>注册时间</th><th>操作</th></tr></thead>
        <tbody>${pending.slice(0, 5).map((u) => `<tr>
          <td class="cell-main">${esc(u.name)}</td>
          <td>${esc(u.login)}</td>
          <td class="cell-muted">${esc(u.school_name || '—')}</td>
          <td class="cell-muted">${esc(fmtDate(u.created_at))}</td>
          <td><div class="cell-actions">
            <button class="btn btn-sm btn-success" data-action="approve-user" data-id="${u.id}">通过</button>
            <button class="btn btn-sm btn-danger" data-action="reject-user" data-id="${u.id}">拒绝</button>
          </div></td>
        </tr>`).join('')}</tbody></table></div>`
    : `<div class="empty-cell">当前没有待审核的注册申请</div>`;

  $('pageContent').innerHTML = `
    <div class="stats-grid">
      ${statCard('待审核用户', c.pending_users, '点击左侧「注册审核」处理', 'var(--warning)')}
      ${statCard('全部用户', c.users, `其中活跃 ${c.active_users} 人`, 'var(--primary)')}
      ${statCard('管理员', c.admins, '可访问后台', 'var(--purple)')}
      ${statCard('学校', c.schools, '含个人学校', 'var(--cyan)')}
      ${statCard('班级', c.classes, '后台全部班级', 'var(--primary)')}
      ${statCard('学生', c.students, '班级花名册', 'var(--cyan)')}
      ${statCard('作文任务', c.tasks, '全部学校', 'var(--purple)')}
      ${statCard('作文提交', c.submissions, `批改结果 ${c.results} 份`, 'var(--primary)')}
      ${statCard('评分模板', c.rubrics, '含全局模板', 'var(--warning)')}
      ${statCard('导出文件', c.exports, 'PDF / CSV', 'var(--success)')}
      ${statCard('审计日志', c.audit_logs, '后台操作留痕', 'var(--text-2)')}
      ${statCard('存储占用', fmtBytes(s.storage_bytes), `${s.storage_files} 个文件`, 'var(--cyan)')}
    </div>
    <div class="card">
      <div class="card-title-row">
        <div><h3 class="card-title">待审核注册</h3><p class="card-desc">新注册教师账号需审核通过后才可登录</p></div>
        <button class="btn btn-secondary btn-sm" data-page="approvals">查看全部</button>
      </div>
      ${pendingHtml}
    </div>
    <div class="card">
      <div class="card-title-row"><div><h3 class="card-title">最近操作</h3><p class="card-desc">最新 12 条审计日志</p></div></div>
      <div class="table-wrap"><table>
        <thead><tr><th>时间</th><th>操作人</th><th>动作</th><th>对象</th></tr></thead>
        <tbody>${auditRows(data.recent_audit)}</tbody>
      </table></div>
    </div>`;
}

// ---------------------------------------------------------------------------
// Approvals
// ---------------------------------------------------------------------------

function userActionButtons(u, includeEdit = true) {
  const parts = [];
  if (u.status === 'pending') {
    parts.push(`<button class="btn btn-sm btn-success" data-action="approve-user" data-id="${u.id}">通过</button>`);
    parts.push(`<button class="btn btn-sm btn-danger" data-action="reject-user" data-id="${u.id}">拒绝</button>`);
  }
  if (includeEdit) {
    parts.push(`<button class="btn btn-sm btn-ghost" data-action="edit-user" data-id="${u.id}">编辑</button>`);
  }
  if (u.id !== state.user?.id) {
    parts.push(`<button class="btn btn-sm btn-danger" data-action="delete-user" data-id="${u.id}">删除</button>`);
  }
  return `<div class="cell-actions">${parts.join('')}</div>`;
}

async function renderApprovals() {
  const [pending, rejected] = await Promise.all([
    API.get('/api/admin/users?status=pending'),
    API.get('/api/admin/users?status=rejected'),
  ]);
  setPendingBadge(pending.length);
  const pendingTable = pending.length
    ? `<div class="table-wrap"><table>
        <thead><tr><th>姓名</th><th>账号</th><th>学校</th><th>角色</th><th>注册时间</th><th>操作</th></tr></thead>
        <tbody>${pending.map((u) => `<tr>
          <td><div class="cell-main">${esc(u.name)}</div><div class="cell-sub">ID ${u.id}</div></td>
          <td>${esc(u.login)}</td>
          <td class="cell-muted">${esc(u.school_name || '—')}</td>
          <td>${roleBadge(u.role)}</td>
          <td class="cell-muted">${esc(fmtDate(u.created_at))}</td>
          <td>${userActionButtons(u)}</td>
        </tr>`).join('')}</tbody></table></div>`
    : `<div class="empty-cell">暂无待审核的注册申请</div>`;
  const rejectedTable = rejected.length
    ? `<div class="table-wrap"><table>
        <thead><tr><th>姓名</th><th>账号</th><th>学校</th><th>注册时间</th><th>操作</th></tr></thead>
        <tbody>${rejected.map((u) => `<tr>
          <td><div class="cell-main">${esc(u.name)}</div><div class="cell-sub">ID ${u.id}</div></td>
          <td>${esc(u.login)}</td>
          <td class="cell-muted">${esc(u.school_name || '—')}</td>
          <td class="cell-muted">${esc(fmtDate(u.created_at))}</td>
          <td>${userActionButtons(u)}</td>
        </tr>`).join('')}</tbody></table></div>`
    : `<div class="empty-cell">暂无被拒绝的申请</div>`;

  $('pageContent').innerHTML = `
    <div class="card">
      <div class="card-title-row">
        <div><h3 class="card-title">待审核注册（${pending.length}）</h3>
        <p class="card-desc">通过后账号状态变为「正常」，教师可立即在 App 登录；拒绝后对方无法登录。</p></div>
        <button class="btn btn-ghost btn-sm" data-action="refresh-page">刷新</button>
      </div>
      ${pendingTable}
    </div>
    <div class="card">
      <div class="card-title-row">
        <div><h3 class="card-title">已拒绝（${rejected.length}）</h3>
        <p class="card-desc">如误操作，可直接重新通过审核或删除账号。</p></div>
      </div>
      ${rejectedTable}
    </div>`;
}

// ---------------------------------------------------------------------------
// Users & permissions
// ---------------------------------------------------------------------------

function renderUsersTable() {
  const q = ($('usersSearch')?.value || '').trim().toLowerCase();
  const role = $('usersRoleFilter')?.value || '';
  const status = $('usersStatusFilter')?.value || '';
  const rows = state.users.filter((u) => {
    if (role && u.role !== role) return false;
    if (status && u.status !== status) return false;
    if (q && !(u.name || '').toLowerCase().includes(q) && !(u.login || '').toLowerCase().includes(q) && !(u.school_name || '').toLowerCase().includes(q)) return false;
    return true;
  });
  const container = $('usersTable');
  if (!container) return;
  if (!rows.length) {
    container.innerHTML = `<div class="empty-cell">没有符合条件的用户</div>`;
    return;
  }
  container.innerHTML = `<div class="table-wrap"><table>
    <thead><tr><th>姓名 / 账号</th><th>学校</th><th>角色</th><th>状态</th><th>班级数</th><th>注册时间</th><th>操作</th></tr></thead>
    <tbody>${rows.map((u) => `<tr>
      <td><div class="cell-main">${esc(u.name)}${u.id === state.user?.id ? ' <span class="badge badge-blue">当前</span>' : ''}</div>
        <div class="cell-sub">${esc(u.login)} · ID ${u.id}</div></td>
      <td class="cell-muted">${esc(u.school_name || '—')}</td>
      <td>${roleBadge(u.role)}</td>
      <td>${statusBadge(u.status)}</td>
      <td>${u.class_count}</td>
      <td class="cell-muted">${esc(fmtDate(u.created_at))}</td>
      <td>${userActionButtons(u)}</td>
    </tr>`).join('')}</tbody></table></div>`;
}

async function renderUsers() {
  state.users = await API.get('/api/admin/users');
  $('pageContent').innerHTML = `
    <div class="card">
      <div class="card-title-row">
        <div><h3 class="card-title">全部用户（${state.users.length}）</h3>
        <p class="card-desc">管理员可调整角色与权限、重置密码、停用或删除账号；不能修改或删除当前登录账号。</p></div>
        <button class="btn btn-primary btn-sm" data-action="create-user">新增用户</button>
      </div>
      <div class="toolbar">
        <input id="usersSearch" class="filter-input wide" type="search" placeholder="搜索姓名、账号或学校" />
        <select id="usersRoleFilter" class="filter-select">
          <option value="">全部角色</option><option value="admin">管理员</option><option value="teacher">教师</option>
        </select>
        <select id="usersStatusFilter" class="filter-select">
          <option value="">全部状态</option>
          <option value="active">正常</option><option value="pending">待审核</option>
          <option value="disabled">已停用</option><option value="rejected">已拒绝</option>
        </select>
        <div class="spacer"></div>
        <button class="btn btn-ghost btn-sm" data-action="refresh-page">刷新</button>
      </div>
      <div id="usersTable"></div>
    </div>`;
  renderUsersTable();
  ['usersSearch', 'usersRoleFilter', 'usersStatusFilter'].forEach((id) => {
    const el = $(id);
    if (el) el.addEventListener('input', renderUsersTable);
  });
}

function openUserEditModal(id) {
  const u = state.users.find((x) => x.id === id);
  if (!u) return;
  const isSelf = u.id === state.user?.id;
  modalBodyOpen(`编辑用户 · ${u.name}`, `
    <div class="form-grid">
      <label class="field span-2"><span>姓名</span>
        <input id="modalUserName" type="text" value="${esc(u.name)}" ${isSelf ? 'disabled' : ''} /></label>
      <label class="field"><span>角色 / 权限</span>
        <select id="modalUserRole" ${isSelf ? 'disabled' : ''}>
          <option value="teacher" ${u.role === 'teacher' ? 'selected' : ''}>教师（仅可管理自己的班级）</option>
          <option value="admin" ${u.role === 'admin' ? 'selected' : ''}>管理员（可访问后台、管理全校/后台数据）</option>
        </select></label>
      <label class="field"><span>账号状态</span>
        <select id="modalUserStatus" ${isSelf ? 'disabled' : ''}>
          <option value="active" ${u.status === 'active' ? 'selected' : ''}>正常（可登录）</option>
          <option value="pending" ${u.status === 'pending' ? 'selected' : ''}>待审核</option>
          <option value="disabled" ${u.status === 'disabled' ? 'selected' : ''}>已停用</option>
          <option value="rejected" ${u.status === 'rejected' ? 'selected' : ''}>已拒绝</option>
        </select></label>
      <label class="field span-2"><span>重置密码（留空则不修改）</span>
        <input id="modalUserPassword" type="password" autocomplete="new-password" placeholder="至少 6 位" ${isSelf ? 'disabled' : ''} /></label>
    </div>
    ${isSelf ? '<p class="card-desc" style="margin-top:10px">当前登录账号不可在此修改角色或状态。</p>' : `<label class="field" style="margin-top:12px"><span>登录账号</span>
        <input type="text" value="${esc(u.login)}" disabled /></label>`}
  `, `<button class="btn btn-ghost" data-action="modal-close">取消</button>
      ${isSelf ? '' : `<button class="btn btn-primary" data-action="save-user" data-id="${u.id}">保存修改</button>`}`);
}

async function openCreateUserModal() {
  modalBodyOpen('新增用户', `
    <div class="form-grid">
      <label class="field"><span>姓名</span><input id="createUserName" type="text" placeholder="例如：王老师" /></label>
      <label class="field"><span>账号</span><input id="createUserLogin" type="text" placeholder="2-64 个字符" autocomplete="off" /></label>
      <label class="field"><span>初始密码</span><input id="createUserPassword" type="password" placeholder="至少 6 位" autocomplete="new-password" /></label>
      <label class="field"><span>角色</span>
        <select id="createUserRole"><option value="teacher">教师</option><option value="admin">管理员</option></select></label>
    </div>
    <p class="card-desc" style="margin-top:10px">新增用户归属当前管理员的学校并直接生效，可用于线下分配账号。</p>
  `, `<button class="btn btn-ghost" data-action="modal-close">取消</button>
      <button class="btn btn-primary" data-action="submit-create-user">创建用户</button>`);
}

async function updateUserStatus(id, status, actionLabel) {
  const u = state.users.find((x) => x.id === id);
  const label = actionLabel || (status === 'active' ? '通过审核' : '拒绝申请');
  const ok = await confirmDialog(label, `确认将用户「${u ? u.name : id}」状态设为「${status === 'active' ? '正常' : '已拒绝'}」吗？`, label);
  if (!ok) return;
  await API.patch(`/api/admin/users/${id}`, { status });
  toast(`${label}成功`, 'ok');
  await refreshPendingBadge();
  await loadPage(state.page);
}

async function deleteUser(id) {
  const u = state.users.find((x) => x.id === id);
  const ok = await confirmDialog('删除用户', `确认删除用户「${u ? u.name : id}」吗？其创建的班级与作文数据也会一并删除，操作不可恢复。`, '确认删除');
  if (!ok) return;
  await API.del(`/api/admin/users/${id}`);
  toast('用户已删除', 'ok');
  await refreshPendingBadge();
  await loadPage(state.page);
}

// ---------------------------------------------------------------------------
// Classes
// ---------------------------------------------------------------------------

function renderClassesTable() {
  const q = ($('classesSearch')?.value || '').trim().toLowerCase();
  const rows = state.classes.filter((c) => !q || (c.name || '').toLowerCase().includes(q) || (c.grade || '').toLowerCase().includes(q) || (c.school_name || '').toLowerCase().includes(q) || (c.teacher_name || '').toLowerCase().includes(q));
  const container = $('classesTable');
  if (!container) return;
  if (!rows.length) {
    container.innerHTML = `<div class="empty-cell">暂无班级数据</div>`;
    return;
  }
  container.innerHTML = `<div class="table-wrap"><table>
    <thead><tr><th>学校</th><th>班级 / 年级</th><th>教师</th><th>学生</th><th>任务</th><th>提交</th><th>创建时间</th><th>操作</th></tr></thead>
    <tbody>${rows.map((c) => `<tr>
      <td class="cell-muted">${esc(c.school_name || '—')}</td>
      <td><div class="cell-main">${esc(c.name)}</div><div class="cell-sub">${esc(c.grade || '未设置年级')}</div></td>
      <td>${esc(c.teacher_name || '—')}</td>
      <td>${c.student_count}</td><td>${c.task_count}</td><td>${c.submission_count}</td>
      <td class="cell-muted">${esc(fmtDate(c.created_at))}</td>
      <td><div class="cell-actions">
        <button class="btn btn-sm btn-secondary" data-action="class-detail" data-id="${c.id}">详情</button>
        <button class="btn btn-sm btn-danger" data-action="delete-class" data-id="${c.id}">删除</button>
      </div></td>
    </tr>`).join('')}</tbody></table></div>`;
}

async function renderClasses() {
  state.classes = await API.get('/api/admin/classes');
  $('pageContent').innerHTML = `
    <div class="card">
      <div class="card-title-row">
        <div><h3 class="card-title">后台全部班级（${state.classes.length}）</h3>
        <p class="card-desc">查看所有学校的班级、学生名单与作文任务；删除班级会级联删除其学生、任务、提交与图片。</p></div>
      </div>
      <div class="toolbar">
        <input id="classesSearch" class="filter-input wide" type="search" placeholder="搜索班级、年级、教师或学校" />
        <div class="spacer"></div>
        <button class="btn btn-ghost btn-sm" data-action="refresh-page">刷新</button>
      </div>
      <div id="classesTable"></div>
    </div>`;
  renderClassesTable();
  const search = $('classesSearch');
  if (search) search.addEventListener('input', renderClassesTable);
}

async function showClassDetail(id) {
  const d = await API.get(`/api/admin/classes/${id}`);
  const k = d.klass;
  const students = d.students.length
    ? `<div class="modal-list">${d.students.map((s) => `<div class="modal-list-row">
        <span>${esc(s.name)} <span style="color:var(--text-3);font-size:12px">${esc(s.student_no || '无学号')}</span></span>
        <button class="btn btn-sm btn-danger" data-action="delete-student" data-id="${s.id}" data-class-id="${k.id}">删除</button>
      </div>`).join('')}</div>`
    : `<div class="card-desc">暂无学生</div>`;
  const tasks = d.tasks.length
    ? `<div class="modal-list">${d.tasks.map((t) => `<div class="modal-list-row">
        <span>${esc(t.title)} <span style="color:var(--text-3);font-size:12px">提交 ${t.submission_count} · 已复核 ${t.reviewed_count}</span></span>
        <button class="btn btn-sm btn-danger" data-action="delete-task" data-id="${t.id}" data-class-id="${k.id}">删除</button>
      </div>`).join('')}</div>`
    : `<div class="card-desc">暂无作文任务</div>`;
  modalBodyOpen(`班级详情 · ${k.name}`, `
    <div class="kv-grid" style="margin-bottom:6px">
      <div class="kv"><div class="kv-label">学校</div><div class="kv-value">${esc(k.school_name || '—')}</div></div>
      <div class="kv"><div class="kv-label">班级 / 年级</div><div class="kv-value">${esc(k.name)} · ${esc(k.grade || '未设置')}</div></div>
      <div class="kv"><div class="kv-label">创建教师</div><div class="kv-value">${esc(k.teacher_name || '—')}</div></div>
      <div class="kv"><div class="kv-label">学生 / 任务 / 提交</div><div class="kv-value">${k.student_count} / ${k.task_count} / ${k.submission_count}</div></div>
    </div>
    <div class="modal-section-title">学生名单（${d.students.length}）</div>
    ${students}
    <div class="modal-section-title">作文任务（${d.tasks.length}）</div>
    ${tasks}
  `, `<button class="btn btn-ghost" data-action="modal-close">关闭</button>
      <button class="btn btn-danger" data-action="delete-class" data-id="${k.id}">删除班级</button>`);
}

async function deleteClass(id, fromModal = false) {
  const c = state.classes.find((x) => x.id === id);
  const ok = await confirmDialog('删除班级', `确认删除班级「${c ? c.name : id}」吗？其学生、作文任务、提交、图片与导出文件会一并删除，不可恢复。`, '确认删除班级');
  if (!ok) return;
  await API.del(`/api/admin/classes/${id}`);
  if (fromModal) closeModal();
  toast('班级已删除', 'ok');
  await loadPage(state.page === 'classes' ? 'classes' : state.page);
}

async function deleteStudent(id, classId) {
  const ok = await confirmDialog('删除学生', '确认删除该学生吗？该学生的作文提交与批改结果也会一并删除。', '确认删除');
  if (!ok) return;
  await API.del(`/api/admin/students/${id}`);
  toast('学生已删除', 'ok');
  await loadPage('classes');
  if (classId) await showClassDetail(classId);
}

async function deleteTask(id, classId) {
  const ok = await confirmDialog('删除任务', '确认删除该作文任务吗？任务下所有提交、批改结果与图片也会一并删除。', '确认删除');
  if (!ok) return;
  await API.del(`/api/admin/tasks/${id}`);
  toast('任务已删除', 'ok');
  await loadPage('classes');
  if (classId) await showClassDetail(classId);
}

// ---------------------------------------------------------------------------
// Data center
// ---------------------------------------------------------------------------

async function renderData() {
  const overview = await API.get('/api/admin/overview');
  const c = overview.counts;
  $('pageContent').innerHTML = `
    <div class="stats-grid">
      ${statCard('班级', c.classes, '全部学校', 'var(--primary)')}
      ${statCard('学生', c.students, '花名册', 'var(--cyan)')}
      ${statCard('作文任务', c.tasks, '', 'var(--purple)')}
      ${statCard('作文提交', c.submissions, '', 'var(--primary)')}
      ${statCard('批改结果', c.results, `批注 ${c.annotations} 条`, 'var(--success)')}
      ${statCard('评分模板', c.rubrics, '', 'var(--warning)')}
      ${statCard('导出记录', c.exports, '', 'var(--success)')}
      ${statCard('审计日志', c.audit_logs, '', 'var(--text-2)')}
    </div>
    <div class="card">
      <div class="card-title-row">
        <div><h3 class="card-title">后台数据浏览</h3><p class="card-desc">按类别查看并删除后台记录</p></div>
        <button class="btn btn-ghost btn-sm" data-action="refresh-page">刷新</button>
      </div>
      <div class="tabs" id="dataTabs">
        ${[['classes', '班级'], ['tasks', '作文任务'], ['submissions', '作文提交'], ['rubrics', '评分模板'], ['exports', '导出文件'], ['audit', '审计日志']]
          .map(([key, label]) => `<button class="tab ${state.dataTab === key ? 'active' : ''}" data-action="data-tab" data-tab="${key}">${label}</button>`).join('')}
      </div>
      <div id="dataList" style="margin-top:12px">${loadingHtml()}</div>
    </div>
    <div class="card danger-zone">
      <div class="card-title-row">
        <div><h3 class="card-title" style="color:var(--danger)">危险操作</h3>
        <p class="card-desc">以下操作会永久删除后台数据且不可恢复，需要输入「确认清空」二次确认。</p></div>
      </div>
      ${[
        ['classes', '清空所有班级与作文数据', '删除全部班级，并级联删除学生、任务、提交、批改结果、图片与导出文件'],
        ['submissions', '清空全部作文提交', '仅删除所有作文提交及其批改结果、批注和图片，保留班级、学生与任务'],
        ['exports', '清空全部导出文件', '删除所有 PDF / CSV 导出记录及磁盘文件'],
        ['rubrics', '清空全部评分模板', '删除所有评分模板（含全局模板），任务将回退到默认维度'],
        ['audit_logs', '清空审计日志', '删除全部后台操作审计记录'],
      ].map(([scope, title, desc]) => `<div class="danger-row">
        <div><div class="danger-title">${esc(title)}</div><div class="danger-desc">${esc(desc)}</div></div>
        <button class="btn btn-danger btn-sm" data-action="clear-data" data-scope="${scope}" data-title="${esc(title)}">${esc(title)}</button>
      </div>`).join('')}
    </div>`;
  await loadDataTab();
}

async function loadDataTab() {
  const container = $('dataList');
  if (!container) return;
  document.querySelectorAll('#dataTabs .tab').forEach((el) => {
    el.classList.toggle('active', el.dataset.tab === state.dataTab);
  });
  container.innerHTML = loadingHtml();
  const tab = state.dataTab;
  try {
    let html = '';
    if (tab === 'classes') {
      const rows = await API.get('/api/admin/classes');
      html = `<div class="table-wrap"><table><thead><tr><th>学校</th><th>班级</th><th>教师</th><th>学生</th><th>任务</th><th>提交</th><th>创建时间</th><th>操作</th></tr></thead><tbody>${
        rows.length ? rows.map((c) => `<tr>
          <td class="cell-muted">${esc(c.school_name)}</td>
          <td class="cell-main">${esc(c.name)} <span class="cell-sub">${esc(c.grade)}</span></td>
          <td>${esc(c.teacher_name || '—')}</td><td>${c.student_count}</td><td>${c.task_count}</td><td>${c.submission_count}</td>
          <td class="cell-muted">${esc(fmtDate(c.created_at))}</td>
          <td><div class="cell-actions">
            <button class="btn btn-sm btn-secondary" data-action="class-detail" data-id="${c.id}">详情</button>
            <button class="btn btn-sm btn-danger" data-action="delete-class" data-id="${c.id}">删除</button>
          </div></td></tr>`).join('') : '<tr><td colspan="8" class="empty-cell">暂无班级</td></tr>'
      }</tbody></table></div>`;
    } else if (tab === 'tasks') {
      const rows = await API.get('/api/admin/tasks');
      html = `<div class="table-wrap"><table><thead><tr><th>学校 / 班级</th><th>任务</th><th>教师</th><th>提交 / 已复核</th><th>创建时间</th><th>操作</th></tr></thead><tbody>${
        rows.length ? rows.map((t) => `<tr>
          <td class="cell-muted">${esc(t.school_name)} · ${esc(t.class_name)}</td>
          <td><div class="cell-main">${esc(t.title)}</div><div class="cell-sub">${esc(t.genre || '—')}${t.word_limit ? ' · ' + t.word_limit + ' 字' : ''}</div></td>
          <td>${esc(t.teacher_name || '—')}</td>
          <td>${t.submission_count} / ${t.reviewed_count}</td>
          <td class="cell-muted">${esc(fmtDate(t.created_at))}</td>
          <td><button class="btn btn-sm btn-danger" data-action="delete-task" data-id="${t.id}">删除</button></td></tr>`).join('') : '<tr><td colspan="6" class="empty-cell">暂无作文任务</td></tr>'
      }</tbody></table></div>`;
    } else if (tab === 'submissions') {
      const rows = await API.get('/api/admin/submissions');
      html = `<div class="table-wrap"><table><thead><tr><th>学生</th><th>作文任务</th><th>学校 / 班级</th><th>状态</th><th>提交时间</th><th>操作</th></tr></thead><tbody>${
        rows.length ? rows.map((s) => `<tr>
          <td class="cell-main">${esc(s.student_name)}</td>
          <td>${esc(s.task_title)}</td>
          <td class="cell-muted">${esc(s.school_name)} · ${esc(s.class_name)}</td>
          <td><span class="badge badge-gray">${esc(s.status)}</span></td>
          <td class="cell-muted">${esc(fmtDate(s.created_at))}</td>
          <td><button class="btn btn-sm btn-danger" data-action="delete-submission" data-id="${s.id}">删除</button></td></tr>`).join('') : '<tr><td colspan="6" class="empty-cell">暂无作文提交</td></tr>'
      }</tbody></table></div>`;
    } else if (tab === 'rubrics') {
      const rows = await API.get('/api/admin/rubrics');
      html = `<div class="table-wrap"><table><thead><tr><th>学校</th><th>模板名称</th><th>年级 / 体裁</th><th>维度</th><th>默认</th><th>创建时间</th><th>操作</th></tr></thead><tbody>${
        rows.length ? rows.map((r) => `<tr>
          <td class="cell-muted">${esc(r.school_name)}</td>
          <td class="cell-main">${esc(r.name)}</td>
          <td>${esc(r.grade || '—')} / ${esc(r.genre || '—')}</td>
          <td>${r.dimension_count}</td>
          <td>${r.is_default ? '<span class="badge badge-blue">默认</span>' : '<span class="badge badge-gray">否</span>'}</td>
          <td class="cell-muted">${esc(fmtDate(r.created_at))}</td>
          <td><button class="btn btn-sm btn-danger" data-action="delete-rubric" data-id="${r.id}">删除</button></td></tr>`).join('') : '<tr><td colspan="7" class="empty-cell">暂无评分模板</td></tr>'
      }</tbody></table></div>`;
    } else if (tab === 'exports') {
      const rows = await API.get('/api/admin/exports');
      html = `<div class="table-wrap"><table><thead><tr><th>学校</th><th>类型</th><th>关联</th><th>创建人</th><th>文件</th><th>创建时间</th><th>操作</th></tr></thead><tbody>${
        rows.length ? rows.map((e) => `<tr>
          <td class="cell-muted">${esc(e.school_name)}</td>
          <td><span class="badge badge-purple">${esc(e.export_type.toUpperCase())}</span></td>
          <td>${e.submission_id ? '提交 #' + e.submission_id : (e.task_id ? '任务 #' + e.task_id : '—')}</td>
          <td>${esc(e.created_by_name || '—')}</td>
          <td>${e.file_exists ? '<span class="badge badge-green">文件存在</span>' : '<span class="badge badge-gray">已缺失</span>'}</td>
          <td class="cell-muted">${esc(fmtDate(e.created_at))}</td>
          <td><button class="btn btn-sm btn-danger" data-action="delete-export" data-id="${e.id}">删除</button></td></tr>`).join('') : '<tr><td colspan="7" class="empty-cell">暂无导出记录</td></tr>'
      }</tbody></table></div>`;
    } else if (tab === 'audit') {
      const rows = await API.get('/api/admin/audit-logs?limit=300');
      html = `<div class="toolbar"><span class="card-desc">显示最近 ${rows.length} 条操作记录</span><div class="spacer"></div>
        <button class="btn btn-sm btn-danger" data-action="clear-audit-inline">清空审计日志</button></div>
        <div class="table-wrap"><table><thead><tr><th>时间</th><th>操作人</th><th>动作</th><th>对象</th><th>详情</th></tr></thead><tbody>${
        rows.length ? rows.map((l) => `<tr>
          <td class="cell-muted">${esc(fmtDate(l.created_at))}</td>
          <td>${esc(l.user_name)}</td>
          <td><span class="badge badge-gray">${esc(l.action)}</span></td>
          <td class="cell-muted">${esc(l.target || '—')}</td>
          <td class="cell-muted" style="max-width:260px;word-break:break-all">${esc(JSON.stringify(l.detail || {}))}</td></tr>`).join('') : '<tr><td colspan="5" class="empty-cell">暂无审计日志</td></tr>'
      }</tbody></table></div>`;
    }
    container.innerHTML = html;
  } catch (e) {
    container.innerHTML = `<div class="error-card">${esc(e.message)}</div>`;
  }
}

async function clearDataScope(scope, title) {
  const value = await typedConfirmDialog(title, `此操作会永久删除对应数据且不可恢复。${title}。`, '确认清空', '确认清空');
  if (value === null) return;
  const res = await API.post('/api/admin/data/clear', { scope, confirm: value });
  toast(`已清空 ${title}（${res.count} 条）`, 'ok');
  await loadPage('data');
}

async function deleteSubmission(id) {
  const ok = await confirmDialog('删除提交', '确认删除该作文提交吗？其批改结果、批注、图片与导出记录也会一并删除。', '确认删除');
  if (!ok) return;
  await API.del(`/api/admin/submissions/${id}`);
  toast('提交已删除', 'ok');
  await loadPage('data');
}

async function deleteRubric(id) {
  const ok = await confirmDialog('删除评分模板', '确认删除该评分模板吗？使用中的任务将回落为默认评分维度。', '确认删除');
  if (!ok) return;
  await API.del(`/api/admin/rubrics/${id}`);
  toast('模板已删除', 'ok');
  await loadPage('data');
}

async function deleteExport(id) {
  const ok = await confirmDialog('删除导出记录', '确认删除该导出记录及对应的磁盘文件吗？', '确认删除');
  if (!ok) return;
  await API.del(`/api/admin/exports/${id}`);
  toast('导出记录已删除', 'ok');
  await loadPage('data');
}

async function clearAuditLogs() {
  const ok = await confirmDialog('清空审计日志', '确认清空全部审计日志吗？此操作不可恢复。', '确认清空');
  if (!ok) return;
  await API.del('/api/admin/audit-logs');
  toast('审计日志已清空', 'ok');
  await loadPage(state.page === 'data' ? 'data' : state.page);
}

// ---------------------------------------------------------------------------
// LLM config
// ---------------------------------------------------------------------------

async function renderLlm() {
  const cfg = await API.get('/api/admin/config/llm');
  const keyHint = cfg.api_key_configured
    ? `当前已配置：${cfg.api_key_masked}（出于安全原因不回显完整 Key，留空保持不变）`
    : '当前尚未配置 API Key';
  const providerOptions = [
    ['mock', 'mock · 离线确定性输出（开发/演示/测试）'],
    ['openai', 'openai · OpenAI 兼容 /chat/completions'],
    ['openai_compatible', 'openai_compatible · 同 openai'],
  ];
  const ocrOptions = [
    ['mock', 'mock · 固定示例文本（不调用模型）'],
    ['openai_vision', 'openai_vision · 视觉模型识图（旧版兜底）'],
    ['vision', 'vision · 同 openai_vision'],
  ];
  $('pageContent').innerHTML = `
    <div class="card">
      <div class="card-title-row">
        <div><h3 class="card-title">AI 批改模型配置</h3>
        <p class="card-desc">修改后立即生效并持久化到数据库；环境变量中的 EG_ 配置作为初始默认值。</p></div>
        <span class="badge ${cfg.api_key_configured ? 'badge-green' : 'badge-orange'}">${cfg.api_key_configured ? 'API Key 已配置' : 'API Key 未配置'}</span>
      </div>
      <div class="form-grid">
        <label class="field"><span>LLM Provider</span>
          <select id="llmProvider">${providerOptions.map(([v, l]) => `<option value="${v}" ${cfg.provider === v ? 'selected' : ''}>${l}</option>`).join('')}</select></label>
        <label class="field"><span>模型名称</span>
          <input id="llmModel" type="text" value="${esc(cfg.model)}" placeholder="例如 deepseek-chat" /></label>
        <label class="field span-2"><span>Base URL</span>
          <input id="llmBaseUrl" type="text" value="${esc(cfg.base_url)}" placeholder="例如 https://api.deepseek.com/v1" /></label>
        <label class="field span-2"><span>API Key</span>
          <input id="llmApiKey" type="password" autocomplete="new-password" placeholder="${cfg.api_key_configured ? esc(cfg.api_key_masked) + ' · 留空保持不变' : '请输入 API Key'}" />
          <small>${esc(keyHint)}。API Key 仅保存在服务端数据库，接口只返回掩码，不写入日志，也不会在前端回显。</small></label>
        <label class="field"><span>请求超时（秒）</span>
          <input id="llmTimeout" type="number" min="5" max="600" value="${cfg.timeout_sec}" /></label>
        <label class="field"><span>OCR Provider（旧版服务端兜底）</span>
          <select id="llmOcr">${ocrOptions.map(([v, l]) => `<option value="${v}" ${cfg.ocr_provider === v ? 'selected' : ''}>${l}</option>`).join('')}</select></label>
        <label class="field span-2" style="flex-direction:row;align-items:center;gap:8px">
          <input id="llmClearKey" type="checkbox" style="width:16px;height:16px;accent-color:var(--danger)" />
          <span>清除已保存的 API Key</span></label>
      </div>
      <div class="form-actions">
        <button class="btn btn-primary" data-action="llm-save">保存配置</button>
        <button class="btn btn-secondary" data-action="llm-test">测试连接</button>
        <span class="card-desc">${cfg.updated_at ? '上次更新：' + esc(fmtDate(cfg.updated_at)) : '尚未通过后台修改'}</span>
      </div>
      <div id="llmTestResult"></div>
    </div>
    <div class="card">
      <h3 class="card-title">当前生效配置</h3>
      <div class="kv-grid" style="margin-top:12px">
        <div class="kv"><div class="kv-label">Provider</div><div class="kv-value">${esc(cfg.provider)}</div></div>
        <div class="kv"><div class="kv-label">模型</div><div class="kv-value">${esc(cfg.model || '—')}</div></div>
        <div class="kv"><div class="kv-label">Base URL</div><div class="kv-value">${esc(cfg.base_url || '—')}</div></div>
        <div class="kv"><div class="kv-label">API Key</div><div class="kv-value">${cfg.api_key_configured ? esc(cfg.api_key_masked) : '未配置'}</div></div>
        <div class="kv"><div class="kv-label">超时</div><div class="kv-value">${cfg.timeout_sec} 秒</div></div>
        <div class="kv"><div class="kv-label">OCR Provider</div><div class="kv-value">${esc(cfg.ocr_provider)}</div></div>
      </div>
      <p class="note" style="margin-top:14px">提示：文本作文批改由 iOS App 在直连模式下直接调用用户自配模型；此处配置用于服务端批改与旧版 OCR 兜底。切换 Provider 后请点击「测试连接」确认可用。</p>
    </div>`;
}

async function saveLlmConfig() {
  const apiKey = ($('llmApiKey')?.value || '').trim();
  const body = {
    provider: $('llmProvider').value,
    base_url: ($('llmBaseUrl')?.value || '').trim(),
    model: ($('llmModel')?.value || '').trim(),
    timeout_sec: Number($('llmTimeout')?.value || 60),
    ocr_provider: $('llmOcr').value,
    clear_api_key: !!$('llmClearKey')?.checked,
  };
  if (apiKey) body.api_key = apiKey;
  await API.put('/api/admin/config/llm', body);
  toast('AI 模型配置已保存', 'ok');
  await renderLlm();
}

async function testLlmConfig() {
  const box = $('llmTestResult');
  if (box) box.innerHTML = `<div class="result-box" style="background:var(--fill);color:var(--text-2)">正在测试连接…</div>`;
  const res = await API.post('/api/admin/config/llm/test');
  if (!box) return;
  if (res.ok) {
    box.innerHTML = `<div class="result-box result-ok">连接成功（${esc(res.provider || '')}${res.model ? ' · ' + esc(res.model) : ''}，延迟 ${esc(res.latency_ms)} ms）：${esc(res.reply || res.message || '接口可用')}</div>`;
  } else {
    box.innerHTML = `<div class="result-box result-bad">连接失败：${esc(res.message || '未知错误')}</div>`;
  }
}

// ---------------------------------------------------------------------------
// Server config
// ---------------------------------------------------------------------------

async function renderServer() {
  const cfg = await API.get('/api/admin/config/server');
  $('pageContent').innerHTML = `
    <div class="card">
      <div class="card-title-row">
        <div><h3 class="card-title">服务器参数</h3>
        <p class="card-desc">修改后立即生效并持久化到数据库；数据库地址、存储目录等启动参数保持只读。</p></div>
        <span class="health-pill"><i></i>v${esc(cfg.version)}</span>
      </div>
      <div class="form-grid">
        <label class="field span-2"><span>应用名称</span>
          <input id="srvAppName" type="text" value="${esc(cfg.app_name)}" /></label>
        <label class="field span-2"><span>CORS 允许来源（逗号分隔，* 表示全部）</span>
          <input id="srvCors" type="text" value="${esc(cfg.cors_origins)}" placeholder="*" /></label>
        <label class="field"><span>上传大小限制（MB）</span>
          <input id="srvMaxUpload" type="number" min="1" max="200" value="${cfg.max_upload_mb}" /></label>
        <label class="field"><span>Access Token 有效期（分钟）</span>
          <input id="srvAccessMinutes" type="number" min="5" max="10080" value="${cfg.access_token_minutes}" /></label>
        <label class="field"><span>Refresh Token 有效期（天）</span>
          <input id="srvRefreshDays" type="number" min="1" max="365" value="${cfg.refresh_token_days}" /></label>
        <div class="field"><span>注册审核</span>
          <label class="switch-row" style="background:var(--fill);border-radius:10px;padding:9px 12px">
            <span style="font-size:13px;color:var(--text)">新注册账号需管理员审核</span>
            <input id="srvRequireApproval" type="checkbox" ${cfg.registration_require_approval ? 'checked' : ''} />
          </label></div>
      </div>
      <div class="form-actions">
        <button class="btn btn-primary" data-action="srv-save">保存配置</button>
        <span class="card-desc">${cfg.updated_at ? '上次更新：' + esc(fmtDate(cfg.updated_at)) : '尚未通过后台修改'}</span>
      </div>
      <p class="note" style="margin-top:14px">CORS 允许来源在服务进程启动时加载，修改后需重启服务端进程（launchctl / docker restart）后生效；其余参数保存后立即生效。</p>
    </div>
    <div class="card">
      <h3 class="card-title">运行信息</h3>
      <div class="kv-grid" style="margin-top:12px">
        <div class="kv"><div class="kv-label">数据库</div><div class="kv-value">${esc(cfg.database_url)}</div></div>
        <div class="kv"><div class="kv-label">存储目录</div><div class="kv-value">${esc(cfg.storage_dir)}</div></div>
        <div class="kv"><div class="kv-label">存储占用</div><div class="kv-value">${esc(fmtBytes(cfg.storage_bytes))} · ${cfg.storage_files} 个文件</div></div>
        <div class="kv"><div class="kv-label">上传隧道地址</div><div class="kv-value">${esc(cfg.upload_tunnel_url || '未检测到（未启动或已过期）')}</div></div>
      </div>
    </div>`;
}

async function saveServerConfig() {
  const body = {
    app_name: ($('srvAppName')?.value || '').trim(),
    cors_origins: ($('srvCors')?.value || '*').trim() || '*',
    max_upload_mb: Number($('srvMaxUpload')?.value || 15),
    access_token_minutes: Number($('srvAccessMinutes')?.value || 240),
    refresh_token_days: Number($('srvRefreshDays')?.value || 14),
    registration_require_approval: !!$('srvRequireApproval')?.checked,
  };
  await API.put('/api/admin/config/server', body);
  toast('服务器配置已保存', 'ok');
  await renderServer();
}

// ---------------------------------------------------------------------------
// RMB quota management
// ---------------------------------------------------------------------------

function quotaModeBadge(u) {
  return u.quota_cny === null || u.quota_cny === undefined
    ? '<span class="badge badge-gray">跟随默认</span>'
    : '<span class="badge badge-blue">自定义</span>';
}

function quotaUsageRows(rows) {
  if (!rows.length) return '<tr><td colspan="8" class="empty-cell">暂无额度消耗记录</td></tr>';
  return rows.map((r) => `<tr>
    <td class="cell-muted">${esc(fmtDate(r.created_at))}</td>
    <td><div class="cell-main">${esc(r.user_name)}</div><div class="cell-sub">${esc(r.user_login || '—')}</div></td>
    <td><span class="badge ${r.source === 'local_sync' ? 'badge-purple' : 'badge-cyan'}">${r.source === 'local_sync' ? '本地同步' : '服务端'}</span></td>
    <td class="cell-muted">${esc(r.model || '—')}</td>
    <td class="cell-muted">${fmtTokens(r.prompt_tokens)} / ${fmtTokens(r.completion_tokens)}</td>
    <td>${fmtTokens(r.total_tokens)}</td>
    <td><strong>${esc(fmtCNY(r.cost_cny, 4))}</strong></td>
    <td class="cell-muted">${r.submission_id ? '提交 #' + r.submission_id : '—'}</td>
  </tr>`).join('');
}

async function renderQuota() {
  const [cfg, users, usages] = await Promise.all([
    API.get('/api/admin/config/quota'),
    API.get('/api/admin/users'),
    API.get('/api/admin/quota/usages?limit=100'),
  ]);
  state.users = users;
  const enabled = !!cfg.enabled;
  const activeCount = users.filter((u) => u.used_cny > 0).length;
  const userRows = users.length
    ? users.map((u) => {
        const custom = u.quota_cny !== null && u.quota_cny !== undefined;
        const quota = Number(u.effective_quota_cny || 0);
        const used = Number(u.used_cny || 0);
        const exhausted = enabled && used >= quota - 1e-9;
        return `<tr>
          <td><div class="cell-main">${esc(u.name)}${u.id === state.user?.id ? ' <span class="badge badge-blue">当前</span>' : ''}</div>
            <div class="cell-sub">${esc(u.login)} · ID ${u.id} · ${roleBadge(u.role)}</div></td>
          <td>${quotaModeBadge(u)}${custom ? `<div class="cell-sub">自定义 ${esc(fmtCNY(u.quota_cny, 4))}</div>` : `<div class="cell-sub">默认 ${esc(fmtCNY(cfg.default_quota_cny, 4))}</div>`}</td>
          <td><strong>${esc(fmtCNY(quota, 4))}</strong></td>
          <td>${esc(fmtCNY(used, 4))}</td>
          <td>${esc(fmtCNY(u.remaining_cny, 4))}${exhausted ? ' <span class="badge badge-red">已用尽</span>' : ''}</td>
          <td><div class="cell-actions">
            <button class="btn btn-sm btn-secondary" data-action="edit-quota" data-id="${u.id}">设置额度</button>
            <button class="btn btn-sm btn-ghost" data-action="reset-user-quota" data-id="${u.id}">重置用量</button>
          </div></td>
        </tr>`;
      }).join('')
    : '<tr><td colspan="6" class="empty-cell">暂无用户</td></tr>';

  $('pageContent').innerHTML = `
    <div class="card">
      <div class="card-title-row">
        <div><h3 class="card-title">全局额度控制</h3>
        <p class="card-desc">开启后，用户已用额度达到其额度上限时将无法再发起 AI 批改（服务端返回 402）；所有金额均以人民币（CNY）计价。</p></div>
        <span class="badge ${enabled ? 'badge-green' : 'badge-gray'}">${enabled ? '额度控制已开启' : '额度控制已关闭'}</span>
      </div>
      <div class="form-grid">
        <div class="field span-2"><span>额度控制开关</span>
          <label class="switch-row" style="background:var(--fill);border-radius:10px;padding:9px 12px">
            <span style="font-size:13px;color:var(--text)">启用按人民币计价的 AI 批改额度限制</span>
            <input id="quotaEnabled" type="checkbox" ${enabled ? 'checked' : ''} />
          </label></div>
        <label class="field"><span>默认用户额度（人民币 元）</span>
          <input id="quotaDefault" type="number" min="0" max="1000000" step="0.01" value="${cfg.default_quota_cny}" /></label>
        <label class="field"><span>累计已用（全部用户）</span>
          <input type="text" value="${esc(fmtCNY(cfg.total_used_cny, 4))}" disabled /></label>
        <label class="field"><span>输入 Token 单价（元 / 百万 Token）</span>
          <input id="quotaInputPrice" type="number" min="0" step="0.01" value="${cfg.input_price_cny_per_million}" /></label>
        <label class="field"><span>输出 Token 单价（元 / 百万 Token）</span>
          <input id="quotaOutputPrice" type="number" min="0" step="0.01" value="${cfg.output_price_cny_per_million}" /></label>
      </div>
      <div class="form-actions">
        <button class="btn btn-primary" data-action="quota-save-config">保存配置</button>
        <button class="btn btn-ghost" data-action="refresh-page">刷新</button>
        <span class="card-desc">${cfg.updated_at ? '上次更新：' + esc(fmtDate(cfg.updated_at)) : '尚未通过后台修改'}</span>
      </div>
      <p class="note" style="margin-top:14px">费用按 Token 用量计算：输入 Token ÷ 1,000,000 × 输入单价 + 输出 Token ÷ 1,000,000 × 输出单价。服务端批改与 iOS 直连模式同步回服务器的批改结果都会按同一公式计费；额度控制关闭时仍会记录用量，但不会拦截批改。</p>
    </div>
    <div class="card">
      <div class="card-title-row">
        <div><h3 class="card-title">用户额度（${users.length} 位用户，${activeCount} 位有消耗）</h3>
        <p class="card-desc">可为单个用户设置自定义额度（留空则跟随全局默认额度）；重置用量只清零已用金额，不删除历史消耗记录。</p></div>
      </div>
      <div class="table-wrap"><table>
        <thead><tr><th>用户</th><th>额度类型</th><th>生效额度</th><th>已用</th><th>剩余</th><th>操作</th></tr></thead>
        <tbody>${userRows}</tbody>
      </table></div>
    </div>
    <div class="card">
      <div class="card-title-row">
        <div><h3 class="card-title">最近额度消耗（最新 100 条）</h3>
        <p class="card-desc">记录服务端批改与本地同步批改的 Token 用量与人民币费用。</p></div>
      </div>
      <div class="table-wrap"><table>
        <thead><tr><th>时间</th><th>用户</th><th>来源</th><th>模型</th><th>输入 / 输出 Token</th><th>总 Token</th><th>费用</th><th>关联提交</th></tr></thead>
        <tbody>${quotaUsageRows(usages)}</tbody>
      </table></div>
    </div>`;
}

async function saveQuotaConfig() {
  const enabled = !!$('quotaEnabled')?.checked;
  const defaultQuota = Number($('quotaDefault')?.value);
  const inputPrice = Number($('quotaInputPrice')?.value);
  const outputPrice = Number($('quotaOutputPrice')?.value);
  if (!isFinite(defaultQuota) || defaultQuota < 0 || defaultQuota > 1000000) {
    toast('默认额度需为 0 - 1000000 元', 'err');
    return;
  }
  if (!isFinite(inputPrice) || inputPrice < 0 || inputPrice > 100000) {
    toast('输入 Token 单价需为 0 - 100000 元', 'err');
    return;
  }
  if (!isFinite(outputPrice) || outputPrice < 0 || outputPrice > 100000) {
    toast('输出 Token 单价需为 0 - 100000 元', 'err');
    return;
  }
  await API.put('/api/admin/config/quota', {
    enabled,
    default_quota_cny: defaultQuota,
    input_price_cny_per_million: inputPrice,
    output_price_cny_per_million: outputPrice,
  });
  toast('额度配置已保存', 'ok');
  await renderQuota();
}

function openQuotaModal(id) {
  const u = state.users.find((x) => x.id === id);
  if (!u) return;
  const custom = u.quota_cny !== null && u.quota_cny !== undefined;
  modalBodyOpen(`设置用户额度 · ${u.name}`, `
    <div class="form-grid">
      <label class="field span-2"><span>自定义额度（人民币 元；留空则跟随全局默认）</span>
        <input id="modalQuotaInput" type="number" min="0" max="1000000" step="0.01" value="${custom ? u.quota_cny : ''}" placeholder="留空 = 跟随默认额度" /></label>
    </div>
    <p class="card-desc" style="margin-top:10px">当前已用 ${esc(fmtCNY(u.used_cny, 4))}，生效额度 ${esc(fmtCNY(u.effective_quota_cny, 4))}。额度设为 0 表示不允许继续批改（明确的零额度），留空才表示跟随全局默认额度。</p>
  `, `<button class="btn btn-ghost" data-action="modal-close">取消</button>
      <button class="btn btn-primary" data-action="save-user-quota" data-id="${u.id}">保存额度</button>`);
  const input = $('modalQuotaInput');
  if (input) input.focus();
}

async function saveUserQuota(id) {
  const raw = ($('modalQuotaInput')?.value ?? '').trim();
  let quota = null;
  if (raw !== '') {
    quota = Number(raw);
    if (!isFinite(quota) || quota < 0 || quota > 1000000) {
      toast('额度需为 0 - 1000000 元', 'err');
      return;
    }
  }
  await API.put(`/api/admin/users/${id}/quota`, { quota_cny: quota });
  closeModal();
  toast(quota === null ? '已恢复跟随全局默认额度' : '用户额度已更新', 'ok');
  await renderQuota();
}

async function resetUserQuotaUsage(id) {
  const u = state.users.find((x) => x.id === id);
  const ok = await confirmDialog('重置已用额度', `确认将用户「${u ? u.name : id}」的已用额度清零吗？当前已用 ${fmtCNY(u?.used_cny, 4)}，历史消耗记录会保留。`, '确认重置');
  if (!ok) return;
  await API.put(`/api/admin/users/${id}/quota`, { reset_used: true });
  toast('已用额度已重置', 'ok');
  await renderQuota();
}

// ---------------------------------------------------------------------------
// Event wiring
// ---------------------------------------------------------------------------

document.addEventListener('click', async (e) => {
  const navEl = e.target.closest('.nav-item[data-page]');
  if (navEl) {
    await loadPage(navEl.dataset.page);
    return;
  }
  const pageBtn = e.target.closest('[data-page]');
  const actionEl = e.target.closest('[data-action]');
  if (pageBtn && !actionEl) {
    await loadPage(pageBtn.dataset.page);
    return;
  }
  if (!actionEl) return;
  const action = actionEl.dataset.action;
  const id = Number(actionEl.dataset.id || 0);
  try {
    switch (action) {
      case 'logout':
        handleSessionExpired();
        break;
      case 'refresh-page':
        await loadPage(state.page);
        break;
      case 'modal-close':
        closeModal();
        break;
      case 'modal-confirm':
        if (state.modalConfirmResolve) {
          state.modalConfirmResolve(true);
          state.modalConfirmResolve = null;
          state.typedConfirmResolve = null;
          $('modal').hidden = true;
        }
        break;
      case 'typed-confirm': {
        const input = $('typedConfirmInput');
        const value = (input?.value || '').trim();
        if (value !== state.typedExpected) {
          toast(`请输入「${state.typedExpected}」以确认`, 'err');
          return;
        }
        const r = state.typedConfirmResolve;
        state.modalConfirmResolve = null;
        state.typedConfirmResolve = null;
        $('modal').hidden = true;
        if (r) r(value);
        break;
      }
      case 'approve-user':
        await updateUserStatus(id, 'active', '通过审核');
        break;
      case 'reject-user':
        await updateUserStatus(id, 'rejected', '拒绝申请');
        break;
      case 'edit-user':
        openUserEditModal(id);
        break;
      case 'delete-user':
        await deleteUser(id);
        break;
      case 'create-user':
        await openCreateUserModal();
        break;
      case 'save-user': {
        const name = ($('modalUserName')?.value || '').trim();
        const role = $('modalUserRole').value;
        const status = $('modalUserStatus').value;
        const password = ($('modalUserPassword')?.value || '').trim();
        const body = { name, role, status };
        if (password) {
          if (password.length < 6) { toast('密码至少 6 位', 'err'); return; }
          body.password = password;
        }
        await API.patch(`/api/admin/users/${id}`, body);
        closeModal();
        toast('用户信息已更新', 'ok');
        await refreshPendingBadge();
        await loadPage(state.page);
        break;
      }
      case 'submit-create-user': {
        const body = {
          name: ($('createUserName')?.value || '').trim(),
          login: ($('createUserLogin')?.value || '').trim(),
          password: ($('createUserPassword')?.value || ''),
          role: $('createUserRole').value,
        };
        if (!body.name) { toast('请填写姓名', 'err'); return; }
        if (body.login.length < 2) { toast('账号至少 2 个字符', 'err'); return; }
        if (body.password.length < 6) { toast('密码至少 6 位', 'err'); return; }
        await API.post('/api/admin/users', body);
        closeModal();
        toast('用户已创建', 'ok');
        await loadPage(state.page);
        break;
      }
      case 'class-detail':
        await showClassDetail(id);
        break;
      case 'delete-class':
        await deleteClass(id, !$('modal').hidden);
        break;
      case 'delete-student':
        await deleteStudent(id, Number(actionEl.dataset.classId || 0));
        break;
      case 'delete-task':
        await deleteTask(id, Number(actionEl.dataset.classId || 0));
        break;
      case 'data-tab':
        state.dataTab = actionEl.dataset.tab;
        await loadDataTab();
        break;
      case 'delete-submission':
        await deleteSubmission(id);
        break;
      case 'delete-rubric':
        await deleteRubric(id);
        break;
      case 'delete-export':
        await deleteExport(id);
        break;
      case 'clear-audit-inline':
        await clearAuditLogs();
        break;
      case 'clear-data':
        await clearDataScope(actionEl.dataset.scope, actionEl.dataset.title);
        break;
      case 'llm-save':
        await saveLlmConfig();
        break;
      case 'llm-test':
        await testLlmConfig();
        break;
      case 'srv-save':
        await saveServerConfig();
        break;
      case 'quota-save-config':
        await saveQuotaConfig();
        break;
      case 'edit-quota':
        openQuotaModal(id);
        break;
      case 'save-user-quota':
        await saveUserQuota(id);
        break;
      case 'reset-user-quota':
        await resetUserQuotaUsage(id);
        break;
      default:
        break;
    }
  } catch (err) {
    toast(err.message || '操作失败', 'err');
  }
});

$('loginForm').addEventListener('submit', async (e) => {
  e.preventDefault();
  const errorBox = $('loginError');
  const button = $('loginSubmit');
  errorBox.hidden = true;
  button.disabled = true;
  button.textContent = '登录中…';
  try {
    const login = ($('loginUsername').value || '').trim();
    const password = $('loginPassword').value || '';
    const data = await API.request('POST', '/api/auth/login', { login, password }, { noAuth: true });
    if (!data.user || data.user.role !== 'admin') {
      errorBox.textContent = '该账号不是管理员，无法登录后台';
      errorBox.hidden = false;
      return;
    }
    state.token = data.access_token;
    state.user = data.user;
    localStorage.setItem('eg_admin_token', state.token);
    showApp();
    await refreshPendingBadge();
    await loadPage('overview');
  } catch (err) {
    errorBox.textContent = err.message || '登录失败';
    errorBox.hidden = false;
  } finally {
    button.disabled = false;
    button.textContent = '登录后台';
  }
});

async function init() {
  if (!state.token) {
    showLogin();
    return;
  }
  try {
    const me = await API.get('/api/auth/me');
    if (!me || me.role !== 'admin') throw new Error('该账号不是管理员');
    state.user = me;
    showApp();
    await refreshPendingBadge();
    await loadPage('overview');
  } catch (e) {
    handleSessionExpired();
  }
}

init();
