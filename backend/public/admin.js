// ═══════════════════════════════════════
// 🔐 AUTH + LOGIN
// ═══════════════════════════════════════

// Press Enter to login
document.addEventListener('keydown', e => {
  if (e.key === 'Enter' && document.getElementById('username')) login();
});

async function login() {
  const username = document.getElementById('username').value.trim();
  const password = document.getElementById('password').value.trim();
  const msg = document.getElementById('msg');
  const btn = document.getElementById('loginBtn');

  msg.className = '';
  msg.style.display = 'none';

  if (!username || !password) {
    msg.textContent = 'Please enter username and password.';
    msg.className = 'error';
    return;
  }

  btn.classList.add('loading');
  btn.innerHTML = '<span class="spinner"></span>Signing in...';

  try {
    const res = await fetch('/api/superadmin/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      credentials: 'include', // send/receive the httpOnly auth cookie
      body: JSON.stringify({ username, password })
    });

    const data = await res.json();
    if (res.ok && data.success) {
      // Token now lives in an httpOnly cookie set by the server — nothing to
      // store here. Just redirect to the dashboard.
      msg.textContent = 'Login successful! Redirecting...';
      msg.className = 'success';

      setTimeout(() => window.location.href = 'dashboard.html', 800);
    } else {
      throw new Error(data.error || 'Invalid username or password');
    }

  } catch (err) {
    msg.textContent = err.message || 'Server error';
    msg.className = 'error';
    btn.classList.remove('loading');
    btn.innerHTML = 'Login';
  }
}


// ═══════════════════════════════════════
// 🔐 AUTH GUARD
// ═══════════════════════════════════════

// The auth token is an httpOnly cookie, so JS can't read it. We optimistically
// render the dashboard and rely on the server returning 401 (handled in
// apiCall) to bounce unauthenticated users back to the login page.

async function logout() {
  try {
    await fetch('/api/superadmin/logout', { method: 'POST', credentials: 'include' });
  } catch (e) {
    // ignore — clear client state regardless
  }
  window.location.href = 'superadmin_login.html';
}


// ═══════════════════════════════════════
// 🌐 API HELPER (COOKIE AUTH)
// ═══════════════════════════════════════

async function apiCall(url, method = 'GET', body = null) {
  try {
    const res = await fetch(url, {
      method,
      credentials: 'include', // httpOnly auth cookie travels automatically
      headers: { 'Content-Type': 'application/json' },
      body: body ? JSON.stringify(body) : null
    });

    // Auto logout if token expired / missing
    if (res.status === 401) {
      logout();
      return;
    }

    const data = await res.json();
    if (!res.ok) throw new Error(data.error || 'Request failed');
    return data;

  } catch (err) {
    console.error('API Error:', err);
    throw err;
  }
}


// ═══════════════════════════════════════
// 📦 STATE
// ═══════════════════════════════════════

let allCompanies = [];
let pendingVerifyUserId = null;
let pendingVerifyCompanyId = null;
let currentPayCompanyId = null;
let currentPayUserId = null;


// ═══════════════════════════════════════
// 🏢 LOAD COMPANIES
// ═══════════════════════════════════════

async function loadCompanies() {
  try {
    const data = await apiCall('/api/superadmin/companies');

    allCompanies = data;
    renderCards(getFilteredCompanies());

  } catch(e) {
    console.log(e)
    document.getElementById('cardsGrid').innerHTML =
      `<div class="state-box"><div class="icon">⚠️</div><p>Failed to load companies.</p></div>`;
  }
}


// ═══════════════════════════════════════
// 💳 PAYMENT
// ═══════════════════════════════════════

async function submitPayment() {
  const amount = document.getElementById('payAmount').value.trim();
  const date = document.getElementById('payDate').value;

  if (!amount || !date) return;

  try {
    const result = await apiCall(`/api/superadmin/companies/${encodeURIComponent(currentPayCompanyId)}/payments`, 'POST', {
      payment_amount: parseFloat(amount),
      payment_date: date
    });

    if (!result.success) throw new Error();

    closeModal('paymentModal');
    showToast(`✅ Payment saved!`, 'success');

  } catch(e) {
    console.log(e)
    showToast(`❌ Payment failed`, 'error');
  }
}


// ═══════════════════════════════════════
// 🔄 TOGGLE USER
// ═══════════════════════════════════════

async function toggleUser(companyId, userId, currentIsPaid) {
  const newPaid = currentIsPaid ? 0 : 1;

  try {
    const result = await apiCall(`/api/superadmin/companies/${encodeURIComponent(companyId)}/paid`, 'POST', {
      is_paid: newPaid
    });

    if (!result.success) throw new Error();

    const company = allCompanies.find(c => String(c.user_id) === String(userId));
    if (company) company.is_paid = newPaid;
    renderCards(getFilteredCompanies());

    showToast('✅ Updated successfully', 'success');

  } catch {
    showToast('❌ Toggle failed', 'error');
  }
}


// ═══════════════════════════════════════
// 👥 EMPLOYEES
// ═══════════════════════════════════════

async function viewEmployees(companyId, companyName = '') {
  document.getElementById('empModalTitle').textContent = 'Employees';
  document.getElementById('empModalSubtitle').textContent =
    companyName ? `Loading employees for ${companyName}` : `Loading employees for ${companyId}`;
  document.getElementById('empStats').style.display = 'none';
  document.getElementById('empModalBody').innerHTML = `
    <div class="emp-loading"><div class="emp-loader"></div><p>Fetching employees...</p></div>
  `;
  openModal('empModal');

  try {
    const data = await apiCall(`/api/superadmin/companies/${encodeURIComponent(companyId)}/users`);

    const employees = Array.isArray(data)
      ? data
      : (data.employees || []);

    document.getElementById('empModalTitle').textContent =
      companyName ? `${companyName} Employees` : 'Employees';
    document.getElementById('empModalSubtitle').textContent =
      `${employees.length} record${employees.length !== 1 ? 's' : ''} found`;

    renderEmployees(employees);

  } catch(e) {
    console.log(e)
    document.getElementById('empModalSubtitle').textContent = 'Unable to load employees';
    document.getElementById('empModalBody').innerHTML = `
      <div style="text-align:center;padding:50px 20px;color:var(--muted)">
        <div style="font-size:2.5rem">⚠️</div>
        <p style="margin-top:12px">Failed to load employees.</p>
      </div>`;
    showToast('❌ Failed to load employees', 'error');
  }
}


// ═══════════════════════════════════════
// ✅ VERIFY COMPANY
// ═══════════════════════════════════════

async function confirmVerify() {
  if (!pendingVerifyUserId) return;

  try {
    const result = await apiCall(`/api/superadmin/companies/${encodeURIComponent(pendingVerifyCompanyId)}/verify`, 'POST');

    if (!result.success) throw new Error();

    const company = allCompanies.find(c => String(c.company_id) === String(pendingVerifyCompanyId));
    if (company) company.is_verified = 0;
    closeModal('confirmDialog');
    renderCards(getFilteredCompanies());
    showToast('✅ Company verified', 'success');

  } catch {
    showToast('❌ Verification failed', 'error');
  }
}


// ═══════════════════════════════════════
// 🔔 TOAST
// ═══════════════════════════════════════

function showToast(msg, type = 'success') {
  const t = document.getElementById('toast');
  t.textContent = msg;
  t.className = `toast ${type} show`;

  setTimeout(() => {
    t.className = `toast ${type}`;
  }, 3000);
}


function renderCards(companies) {
  const grid = document.getElementById('cardsGrid');
  const info = document.getElementById('resultsInfo');

  if (!companies || companies.length === 0) {
    grid.innerHTML = `
      <div class="state-box">
        <div class="icon">🏢</div>
        <p>No companies found.</p>
      </div>`;
    info.innerHTML = '';
    return;
  }

  info.innerHTML = `Showing <strong>${companies.length}</strong> of <strong>${allCompanies.length}</strong> companies`;

  grid.innerHTML = companies.map((c, i) => {

    const initials     = getInitials(c.company_name);
    const isVerified   = c.is_verified == 0;
    const isSuperAdmin = c.is_superadmin === true;
    const isPaid       = c.is_paid == 1;
    const role         = c.role || '—';

    return `
    <div class="company-card ${isPaid ? 'paid' : 'due'}"
         style="animation-delay:${i * 0.04}s"
         id="card-${c.user_id}">

      <div class="card-top">
        <div class="company-avatar">${initials}</div>

        <div style="display:flex;gap:6px;flex-wrap:wrap;justify-content:flex-end;align-items:center">
          <span class="status-badge ${isPaid ? 'badge-paid' : 'badge-due'}">
            ${isPaid ? 'Paid' : 'Unpaid'}
          </span>

          ${isVerified
            ? `<span class="status-badge badge-verified">✓ Verified</span>`
            : `<button class="verify-btn-inline"
                id="verifybtn-${c.user_id}"
                data-action="openVerifyDialog" data-user-id="${esc(c.user_id)}" data-company-id="${esc(c.company_id)}" data-company-name="${esc(c.company_name)}">
                🔐 Verify
              </button>`
          }
        </div>
      </div>

      <div class="company-name" style="margin-top:10px">
        ${esc(c.company_name || '—')}
      </div>

      <div class="company-id">
        ${esc(c.company_id || '')}
      </div>

      <hr class="card-divider"/>

      <div class="info-row">
        <span class="info-icon">👤</span>
        <span class="info-label">Name</span>
        <span class="info-val">${esc(c.name || '—')}</span>
      </div>

      <div class="info-row">
        <span class="info-icon">🎖️</span>
        <span class="info-label">Role</span>
        <span class="info-val">
          <span class="app-tag ${isSuperAdmin ? 'app-vm' : 'app-juice'}">
            ${esc(role)}
          </span>
        </span>
      </div>

      <div class="info-row">
        <span class="info-icon">📱</span>
        <span class="info-label">Mobile</span>
        <span class="info-val">${esc(c.mobile_no || '—')}</span>
      </div>

      ${c.emp_email ? `
      <div class="info-row">
        <span class="info-icon">✉️</span>
        <span class="info-label">Email</span>
        <span class="info-val">${esc(c.emp_email)}</span>
      </div>` : ''}

      ${c.gstin_no ? `
      <div class="info-row">
        <span class="info-icon">🧾</span>
        <span class="info-label">GSTIN</span>
        <span class="info-val" style="font-family:monospace;font-size:0.82rem">
          ${esc(c.gstin_no)}
        </span>
      </div>` : ''}

      <div class="info-row">
        <span class="info-icon">📍</span>
        <span class="info-label">Address</span>
        <span class="info-val">${esc(c.address || '—')}</span>
      </div>

      <div class="info-row">
        <span class="info-icon">📅</span>
        <span class="info-label">Joined</span>
        <span class="info-val">${formatDate(c.joining_date)}</span>
      </div>

      <div class="info-row">
        <span class="info-icon">📅</span>
        <span class="info-label">Last Payment</span>
        <span class="info-val">${formatDate(c.payment_date)}</span>
      </div>

      <div class="info-row" style="margin-top:4px;padding-top:10px;border-top:1px solid var(--border)">
        <span class="info-icon">🆔</span>
        <span class="info-label">User ID</span>
        <span class="info-val" style="color:var(--muted);font-size:0.8rem">
          #${esc(String(c.user_id || '—'))}
        </span>
      </div>

      <div class="card-actions">
        <button class="action-btn btn-view"
          data-action="viewEmployees" data-company-id="${esc(c.company_id)}" data-company-name="${esc(c.company_name)}">
          👥 Employees
        </button>

        <button class="action-btn btn-payment"
          data-action="openPaymentModal" data-user-id="${esc(c.user_id)}" data-company-id="${esc(c.company_id)}" data-company-name="${esc(c.company_name)}">
          💳 Payment
        </button>

        <button class="action-btn btn-payment"
          data-action="editPlan" data-company-id="${esc(c.company_id)}" data-company-name="${esc(c.company_name)}">
          📋 Plan
        </button>

        <button class="action-btn ${isPaid ? 'btn-disable' : 'btn-enable'}"
          id="togglebtn-${c.user_id}"
          data-action="toggleUser" data-user-id="${esc(c.user_id)}" data-company-id="${esc(c.company_id)}" data-paid="${isPaid ? 1 : 0}">
          ${isPaid ? '🔴 Disable' : '🟢 Enable'}
        </button>
      </div>

    </div>`;
  }).join('');
}

function renderEmployees(employees) {
    console.log(employees)
  const activeAdmins  = employees.filter(e => e.active_status != 1 && e.role_id == 1);
  const activeEmps    = employees.filter(e => e.active_status != 1 && (e.role_id == 2 || e.role_id == 3));
  const deletedAdmins = employees.filter(e => e.active_status == 1 && e.role_id == 1);
  const deletedEmps   = employees.filter(e => e.active_status == 1 && (e.role_id == 2 || e.role_id == 3));
  const totalDeleted  = deletedAdmins.length + deletedEmps.length;

  // Stat pills
  document.getElementById('statTotal').textContent  = `${employees.length} Total`;
  document.getElementById('statAdmins').textContent = `${activeAdmins.length} Admin${activeAdmins.length !== 1 ? 's' : ''}`;
  document.getElementById('statEmps').textContent   = `${activeEmps.length} Employee${activeEmps.length !== 1 ? 's' : ''}`;
  document.getElementById('empStats').style.display = employees.length ? 'flex' : 'none';

  // Inject / remove deleted pill dynamically
  const statsEl = document.getElementById('empStats');
  const existingPill = document.getElementById('statDeletedPill');
  if (existingPill) existingPill.remove();
  if (totalDeleted > 0) {
    const pill = document.createElement('div');
    pill.id        = 'statDeletedPill';
    pill.className = 'emp-stat-pill stat-pill-deleted';
    pill.innerHTML = `<span>🗑️</span><span>${totalDeleted} Deleted</span>`;
    statsEl.appendChild(pill);
  }

  if (!employees.length) {
    document.getElementById('empModalBody').innerHTML = `
      <div style="text-align:center;padding:50px 20px;color:var(--muted)">
        <div style="font-size:2.5rem">👤</div>
        <p style="margin-top:12px">No employees found.</p>
      </div>`;
    return;
  }

  const body = document.getElementById('empModalBody');
  body.innerHTML = '';

  // ── Active Admins ──
  body.appendChild(buildSection(
    'dot-admin', 'title-admin', 'Admins', 'count-admin',
    activeAdmins, 'admin', 'No active admins found.'
  ));

  body.appendChild(buildDivider('ACTIVE EMPLOYEES'));

  // ── Active Employees ──
  body.appendChild(buildSection(
    'dot-emp', 'title-emp', 'Employees', 'count-emp',
    activeEmps, 'emp', 'No active employees found.'
  ));

  // ── Deleted Zone (only if any deleted exist) ──
  if (totalDeleted > 0) {
    body.appendChild(buildDivider('DELETED USERS'));

    const zone = document.createElement('div');
    zone.className = 'deleted-zone';

    const label = document.createElement('div');
    label.className = 'deleted-zone-label';
    label.innerHTML = `<div class="dz-icon">🗑️</div><span>Deleted Users — ${totalDeleted} record${totalDeleted !== 1 ? 's' : ''}</span>`;
    zone.appendChild(label);

    // Deleted Admins sub-section
    if (deletedAdmins.length > 0) {
      zone.appendChild(buildSection(
        'dot-deleted', 'title-deleted', 'Deleted Admins', 'count-deleted',
        deletedAdmins, 'deleted', null
      ));
    }

    // Mini-divider between deleted admins and deleted employees
    if (deletedAdmins.length > 0 && deletedEmps.length > 0) {
      const mini = document.createElement('div');
      mini.className = 'emp-section-divider';
      mini.style.margin = '2px 0 16px';
      zone.appendChild(mini);
    }

    // Deleted Employees sub-section
    if (deletedEmps.length > 0) {
      zone.appendChild(buildSection(
        'dot-deleted', 'title-deleted', 'Deleted Employees', 'count-deleted',
        deletedEmps, 'deleted', null
      ));
    }

    body.appendChild(zone);
  }
}


// ── Build a full section block ──
function buildSection(dotClass, titleClass, titleText, countClass, list, type, emptyMsg) {
  const sec = document.createElement('div');
  sec.className = 'emp-section';
  sec.innerHTML = `
    <div class="emp-section-header">
      <div class="emp-section-dot ${dotClass}"></div>
      <span class="emp-section-title ${titleClass}">${titleText}</span>
      <span class="emp-section-count ${countClass}">${list.length}</span>
    </div>
    <div class="emp-list">
      ${list.length === 0
        ? `<div class="emp-empty">${emptyMsg || 'None found.'}</div>`
        : list.map((e, i) => buildEmpRow(e, type, i)).join('')}
    </div>`;
  return sec;
}

// ── Build one employee row ──
function buildEmpRow(emp, type, index) {
  const isDeleted = type === 'deleted';
  const isAdmin   = type === 'admin';
  const initials  = getInitials(emp.name || '?');
  const name      = esc(emp.name      || '—');
  const mobile    = esc(emp.mobile_no || '');
  const email     = esc(emp.emp_email || '');
  const gstin     = esc(emp.gstin_no  || '');
  const regionId  = emp.region_id ? `Region: ${emp.region_id}` : '';
  const userId    = emp.user_id   ? `#${emp.user_id}` : '';
  const roleLabel = emp.role_id == 1 ? 'Admin' : emp.role_id == 2 ? 'Manager' : 'Staff';

  const avatarClass = isDeleted ? 'emp-avatar-deleted'
                    : isAdmin   ? 'emp-avatar-admin'
                    :             'emp-avatar-emp';
  const roleClass   = isDeleted        ? 'role-tag-deleted'
                    : emp.role_id == 1 ? 'role-tag-admin'
                    :                   'role-tag-emp';

  return `
  <div class="emp-row${isDeleted ? ' deleted-row' : ''}" style="animation-delay:${index * 0.05}s">
    <div class="emp-avatar ${avatarClass}">${isDeleted ? '🗑️' : initials}</div>
    <div class="emp-info">
      <div class="emp-name${isDeleted ? ' deleted-name' : ''}">${name}</div>
      <div class="emp-meta">
        ${mobile   ? `<span class="emp-meta-item">📱 ${mobile}</span>`   : ''}
        ${email    ? `<span class="emp-meta-item">✉️ ${email}</span>`    : ''}
        ${gstin    ? `<span class="emp-meta-item">🧾 ${gstin}</span>`    : ''}
        ${regionId ? `<span class="emp-meta-item">🌍 ${regionId}</span>` : ''}
        ${userId   ? `<span class="emp-meta-item">🆔 ${userId}</span>`   : ''}
        ${isDeleted? `<span class="emp-meta-deleted">⛔ Deleted</span>`  : ''}
      </div>
    </div>
    <div style="display:flex;flex-direction:column;align-items:flex-end;gap:6px;flex-shrink:0">
      <span class="emp-role-tag ${roleClass}">${roleLabel}</span>
      ${isDeleted
        ? `<span style="font-size:0.7rem;color:#e0264a;font-weight:600">Deleted</span>`
        : `<div style="display:flex;align-items:center;gap:5px">
             <div class="emp-active-dot dot-active"></div>
             <span style="font-size:0.7rem;color:var(--muted)">Active</span>
           </div>`}
    </div>
  </div>`;
}

// ── Build a divider ──
function buildDivider(label) {
  const d = document.createElement('div');
  d.className = 'emp-section-divider';
  d.innerHTML = label ? `<span>${label}</span>` : '';
  return d;
}

function openPaymentModal(companyId, companyName, userId) {
  currentPayCompanyId = companyId;
  currentPayUserId    = userId;
  document.getElementById('payModalSubtitle').textContent  = `Recording payment for ${companyName}`;
  document.getElementById('payAvatarInitials').textContent = getInitials(companyName);
  document.getElementById('payCompanyName').textContent    = companyName;
  document.getElementById('payCompanyId').textContent      = `Company ID: ${companyId}`;
  document.getElementById('payDate').value = new Date().toISOString().split('T')[0];
  openModal('paymentModal');
}

function openModal(id)  { document.getElementById(id).classList.add('show'); document.body.style.overflow = 'hidden'; }
function closeModal(id) {
  document.getElementById(id).classList.remove('show');
  document.body.style.overflow = '';
  if (id === 'paymentModal') resetPayForm();
  if (id === 'confirmDialog') {
    pendingVerifyUserId = pendingVerifyCompanyId = null;
    const b = document.getElementById('dialogConfirmBtn');
    b.textContent = 'Yes, Verify'; b.classList.remove('loading');
  }
}

function resetPayForm() {
  document.getElementById('payAmount').value = '';
  document.getElementById('payDate').value   = '';
  document.getElementById('payAmount').classList.remove('error');
  document.getElementById('payDate').classList.remove('error');
  document.getElementById('errAmount').classList.remove('show');
  document.getElementById('errDate').classList.remove('show');
  const btn = document.getElementById('paySubmitBtn');
  btn.classList.remove('loading');
  document.getElementById('payBtnText').textContent = 'Save Payment';
  currentPayCompanyId = currentPayUserId = null;
}

document.addEventListener('keydown', e => { if (e.key === 'Escape') ['confirmDialog','paymentModal','empModal'].forEach(closeModal); });
function getInitials(name) {
  if (!name) return '?';

  return name
    .trim()
    .split(' ')
    .slice(0, 2)
    .map(w => w[0].toUpperCase())
    .join('');
}

function formatDate(d) {
  if (!d) return '—';

  const dt = new Date(d);
  return isNaN(dt)
    ? d
    : dt.toLocaleDateString('en-IN', {
        day: '2-digit',
        month: 'short',
        year: 'numeric'
      });
}

function esc(s) {
  return String(s || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

// ═══════════════════════════════════════
// 🚀 INIT
// ═══════════════════════════════════════

function getFilteredCompanies() {
  const searchInput = document.getElementById('searchInput');
  const query = (searchInput?.value || '').trim().toLowerCase();

  if (!query) return allCompanies;

  return allCompanies.filter(company =>
    [
      company.company_name,
      company.company_id,
      company.name,
      company.mobile_no,
      company.emp_email,
      company.gstin_no,
      company.address
    ].some(value => String(value || '').toLowerCase().includes(query))
  );
}

function filterCards() {
  renderCards(getFilteredCompanies());
}

function openVerifyDialog(userId, companyName, companyId) {
  pendingVerifyUserId = userId;
  pendingVerifyCompanyId = companyId;
  document.getElementById('dialogCompanyName').textContent = companyName || companyId;
  openModal('confirmDialog');
}

// The plan and its gates (migration 028), asked one by one (no extra modal).
async function editPlan(companyId, companyName) {
  const plan = prompt(`Plan for ${companyName}`, 'standard');
  if (plan == null) return;
  const max = prompt('Most field staff (blank = no limit)', '');
  if (max == null) return;
  const trial = prompt('Trial ends on (YYYY-MM-DD, blank = no trial)', '');
  if (trial == null) return;
  const van = confirm('Allow van sales? (OK = yes)');
  const r = await apiCall(`/api/superadmin/companies/${encodeURIComponent(companyId)}/plan`, 'POST', {
    plan, max_field_staff: max, trial_ends_at: trial, allow_van_sales: van, allow_ai_scan: false,
  });
  if (r) alert(r.message || 'Plan saved');
}

// Account deletion requests waiting to be carried out (Play Store requirement).
async function showDeletions() {
  const rows = await apiCall('/api/superadmin/deletion-requests');
  if (!rows) return;
  const line = x => `${x.due ? 'DUE ' : ''}${x.company_name} (${x.company_id}) on ${String(x.scheduled_for).slice(0, 10)}${x.reason ? `: ${x.reason}` : ''}`;
  alert(rows.length ? rows.map(line).join('\n') : 'No pending deletion requests');
}

// One delegated listener instead of inline on*= handlers, so the strict
// Content-Security-Policy (script-src 'self') can stay on.
document.addEventListener('click', e => {
  const overlay = e.target.closest('[data-overlay]');
  if (overlay && e.target === overlay) return closeModal(overlay.dataset.overlay);
  const el = e.target.closest('[data-action]');
  if (!el) return;
  const d = el.dataset;
  switch (d.action) {
    case 'login': return login();
    case 'logout': return logout();
    case 'closeModal': return closeModal(d.modal);
    case 'confirmVerify': return confirmVerify();
    case 'submitPayment': return submitPayment();
    case 'openVerifyDialog': return openVerifyDialog(d.userId, d.companyName, d.companyId);
    case 'viewEmployees': return viewEmployees(d.companyId, d.companyName);
    case 'openPaymentModal': return openPaymentModal(d.companyId, d.companyName, d.userId);
    case 'toggleUser': return toggleUser(d.companyId, d.userId, d.paid === '1');
    case 'editPlan': return editPlan(d.companyId, d.companyName);
    case 'showDeletions': return showDeletions();
  }
});
document.getElementById('searchInput')?.addEventListener('input', filterCards);

// Only the dashboard page loads company data; apiCall's 401 handler redirects
// to the login page if the cookie is missing or expired.
if (window.location.pathname.includes('dashboard')) {
  loadCompanies();
}
