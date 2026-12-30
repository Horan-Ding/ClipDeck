/**
 * Pastelet / 小贴 Direct License Admin Worker
 * Protected by Cloudflare Access + defense-in-depth RS256 JWT verification.
 *
 * Required secrets / env vars:
 * - XIAOTIE_ADMIN_ENDPOINT : https://xiaotie-license-...fcapp.run
 * - XIAOTIE_ADMIN_TOKEN    : 96-hex admin token for /admin/issue & /admin/revoke
 * - ACCESS_TEAM_DOMAIN     : luxbitlabs.cloudflareaccess.com
 * - ACCESS_AUD             : Cloudflare Access Application Audience (AUD) tag
 */

const ORDER_RE = /^[a-zA-Z0-9._-]{1,80}$/;
const LICENSE_ID_RE = /^license-[0-9a-f]{64}$/;
const MAX_BATCH_COUNT = 50;
const BATCH_CONCURRENCY = 5;

function base64UrlToUint8Array(input) {
  const padded = input.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((input.length + 3) % 4);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

function decodeJwtPart(part) {
  const bytes = base64UrlToUint8Array(part);
  return JSON.parse(new TextDecoder().decode(bytes));
}

function readCookie(cookieHeader, name) {
  if (!cookieHeader) return null;
  for (const part of cookieHeader.split(";")) {
    const idx = part.indexOf("=");
    if (idx === -1) continue;
    const key = part.slice(0, idx).trim();
    if (key === name) {
      return decodeURIComponent(part.slice(idx + 1).trim());
    }
  }
  return null;
}

async function fetchJwks(teamDomain, forceRefresh = false) {
  const certsUrl = `https://${teamDomain}/cdn-cgi/access/certs`;
  const cache = caches.default;
  const cacheKey = new Request(certsUrl, { method: "GET" });

  if (!forceRefresh) {
    const cached = await cache.match(cacheKey);
    if (cached) {
      return cached.json();
    }
  }

  const resp = await fetch(certsUrl, {
    headers: { Accept: "application/json" },
    cf: { cacheTtl: 600, cacheEverything: true }
  });
  if (!resp.ok) {
    throw new Error(`Failed to fetch Access certs (${resp.status})`);
  }
  const body = await resp.text();
  const toCache = new Response(body, {
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "public, max-age=600"
    }
  });
  await cache.put(cacheKey, toCache);
  return JSON.parse(body);
}

async function verifyAccessJwt(request, env) {
  const teamDomain = (env.ACCESS_TEAM_DOMAIN || "").trim();
  const expectedAud = (env.ACCESS_AUD || "").trim();
  if (!teamDomain || !expectedAud) {
    return { ok: false, status: 503, error: "access_not_configured" };
  }

  const token =
    request.headers.get("Cf-Access-Jwt-Assertion") ||
    readCookie(request.headers.get("Cookie"), "CF_Authorization");

  if (!token) {
    return { ok: false, status: 403, error: "missing_access_jwt" };
  }

  const parts = token.split(".");
  if (parts.length !== 3) {
    return { ok: false, status: 403, error: "malformed_jwt" };
  }

  let header;
  let payload;
  try {
    header = decodeJwtPart(parts[0]);
    payload = decodeJwtPart(parts[1]);
  } catch {
    return { ok: false, status: 403, error: "invalid_jwt_json" };
  }

  if (header.alg !== "RS256" || !header.kid) {
    return { ok: false, status: 403, error: "unsupported_jwt_alg" };
  }

  const expectedIss = `https://${teamDomain}`;
  if (payload.iss !== expectedIss) {
    return { ok: false, status: 403, error: "invalid_issuer" };
  }

  const audList = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
  if (!audList.includes(expectedAud)) {
    return { ok: false, status: 403, error: "invalid_audience" };
  }

  const now = Math.floor(Date.now() / 1000);
  if (typeof payload.exp !== "number" || payload.exp <= now) {
    return { ok: false, status: 403, error: "token_expired" };
  }
  if (typeof payload.nbf === "number" && payload.nbf > now + 60) {
    return { ok: false, status: 403, error: "token_not_yet_valid" };
  }

  let jwks = await fetchJwks(teamDomain, false);
  let jwk = (jwks.keys || []).find((k) => k.kid === header.kid);
  if (!jwk) {
    jwks = await fetchJwks(teamDomain, true);
    jwk = (jwks.keys || []).find((k) => k.kid === header.kid);
  }
  if (!jwk) {
    return { ok: false, status: 403, error: "unknown_signing_key" };
  }

  const cryptoKey = await crypto.subtle.importKey(
    "jwk",
    jwk,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["verify"]
  );

  const signingInput = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
  const signature = base64UrlToUint8Array(parts[2]);
  const valid = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", cryptoKey, signature, signingInput);
  if (!valid) {
    return { ok: false, status: 403, error: "invalid_signature" };
  }

  return {
    ok: true,
    email: typeof payload.email === "string" ? payload.email : "authenticated-user"
  };
}

function jsonResponse(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
      "X-Frame-Options": "DENY"
    }
  });
}

function checkSameOrigin(request) {
  const origin = request.headers.get("Origin");
  if (!origin) return true;
  const reqOrigin = new URL(request.url).origin;
  return origin === reqOrigin;
}

async function callUpstream(env, path, payload) {
  const endpoint = (env.XIAOTIE_ADMIN_ENDPOINT || "").replace(/\/+$/, "");
  const token = (env.XIAOTIE_ADMIN_TOKEN || "").trim();
  if (!endpoint || !token) {
    return { ok: false, status: 503, body: { error: "upstream_not_configured" } };
  }

  const resp = await fetch(`${endpoint}${path}`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "X-Xiaotie-Admin-Token": token
    },
    body: JSON.stringify(payload)
  });

  let body;
  try {
    body = await resp.json();
  } catch {
    body = { error: `upstream_http_${resp.status}` };
  }
  return { ok: resp.ok, status: resp.status, body };
}

function renderHtml(email, teamDomain) {
  const safeEmail = email.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const logoutUrl = `https://${teamDomain}/cdn-cgi/access/logout`;

  return `<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <title>小贴 / Pastelet 授权管理后台</title>
  <meta name="robots" content="noindex,nofollow">
  <style>
    :root {
      --bg: #f6f4ec;
      --surface: #ffffff;
      --surface-soft: #faf8f2;
      --ink: #1e241f;
      --muted: #667067;
      --line: #e4e0d3;
      --accent: #2c6e49;
      --accent-hover: #215538;
      --danger: #b43c32;
      --danger-hover: #8f2d25;
      --radius: 14px;
      --mono: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Helvetica Neue", sans-serif;
      background: var(--bg);
      color: var(--ink);
      line-height: 1.55;
      -webkit-font-smoothing: antialiased;
    }
    .wrap {
      max-width: 960px;
      margin: 0 auto;
      padding: 24px 18px 64px;
    }
    header {
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      justify-content: space-between;
      gap: 12px;
      padding-bottom: 18px;
      border-bottom: 1px solid var(--line);
      margin-bottom: 24px;
    }
    .brand h1 {
      margin: 0;
      font-size: 20px;
      letter-spacing: -0.01em;
    }
    .brand p {
      margin: 2px 0 0;
      font-size: 13px;
      color: var(--muted);
    }
    .user-bar {
      display: flex;
      align-items: center;
      gap: 10px;
      font-size: 13px;
      color: var(--muted);
    }
    .badge {
      background: #e7f3ec;
      color: var(--accent);
      padding: 4px 10px;
      border-radius: 999px;
      font-weight: 600;
      font-size: 12px;
    }
    .logout {
      color: var(--muted);
      text-decoration: none;
      border: 1px solid var(--line);
      padding: 5px 10px;
      border-radius: 8px;
      background: var(--surface);
      font-size: 12px;
    }
    .logout:hover { border-color: var(--muted); color: var(--ink); }
    .tabs {
      display: flex;
      gap: 8px;
      margin-bottom: 18px;
      flex-wrap: wrap;
    }
    .tab-btn {
      border: 1px solid var(--line);
      background: var(--surface);
      color: var(--ink);
      padding: 9px 16px;
      border-radius: 10px;
      font-size: 14px;
      font-weight: 500;
      cursor: pointer;
    }
    .tab-btn.active {
      background: var(--accent);
      color: #fff;
      border-color: var(--accent);
    }
    .card {
      background: var(--surface);
      border: 1px solid var(--line);
      border-radius: var(--radius);
      padding: 20px;
      margin-bottom: 20px;
    }
    .card h2 {
      margin: 0 0 6px;
      font-size: 16px;
    }
    .card .hint {
      margin: 0 0 16px;
      font-size: 13px;
      color: var(--muted);
    }
    .panel { display: none; }
    .panel.active { display: block; }
    .form-grid {
      display: grid;
      grid-template-columns: repeat(auto-fit, minmax(210px, 1fr));
      gap: 14px;
      margin-bottom: 16px;
    }
    label {
      display: block;
      font-size: 13px;
      font-weight: 500;
      margin-bottom: 6px;
    }
    input[type="text"], input[type="number"] {
      width: 100%;
      padding: 10px 12px;
      border: 1px solid var(--line);
      border-radius: 10px;
      font-size: 14px;
      font-family: var(--mono);
      background: var(--surface-soft);
      color: var(--ink);
    }
    input:focus {
      outline: none;
      border-color: var(--accent);
      background: #fff;
    }
    .quick-nums {
      display: flex;
      gap: 6px;
      margin-top: 6px;
    }
    .chip {
      border: 1px solid var(--line);
      background: var(--surface-soft);
      border-radius: 6px;
      padding: 2px 8px;
      font-size: 12px;
      cursor: pointer;
      color: var(--muted);
    }
    .chip:hover { border-color: var(--accent); color: var(--accent); }
    .actions {
      display: flex;
      flex-wrap: wrap;
      gap: 10px;
      align-items: center;
    }
    button.primary {
      background: var(--accent);
      color: #fff;
      border: none;
      padding: 10px 18px;
      border-radius: 10px;
      font-size: 14px;
      font-weight: 600;
      cursor: pointer;
    }
    button.primary:hover { background: var(--accent-hover); }
    button.primary:disabled { opacity: 0.6; cursor: not-allowed; }
    button.danger {
      background: var(--danger);
      color: #fff;
      border: none;
      padding: 10px 18px;
      border-radius: 10px;
      font-size: 14px;
      font-weight: 600;
      cursor: pointer;
    }
    button.danger:hover { background: var(--danger-hover); }
    button.secondary {
      background: var(--surface);
      color: var(--ink);
      border: 1px solid var(--line);
      padding: 8px 14px;
      border-radius: 9px;
      font-size: 13px;
      cursor: pointer;
    }
    button.secondary:hover { border-color: var(--accent); color: var(--accent); }
    .result-box {
      margin-top: 18px;
      padding: 16px;
      background: var(--surface-soft);
      border: 1px solid var(--line);
      border-radius: 12px;
    }
    .code-big {
      font-family: var(--mono);
      font-size: 18px;
      font-weight: 700;
      letter-spacing: 0.03em;
      color: var(--accent);
      word-break: break-all;
      margin: 6px 0 10px;
    }
    .meta-line {
      font-family: var(--mono);
      font-size: 12px;
      color: var(--muted);
      word-break: break-all;
      margin: 4px 0;
    }
    .status {
      font-size: 13px;
      color: var(--muted);
    }
    .status.error { color: var(--danger); }
    .status.ok { color: var(--accent); }
    table {
      width: 100%;
      border-collapse: collapse;
      font-size: 13px;
      margin-top: 12px;
    }
    th, td {
      text-align: left;
      padding: 9px 8px;
      border-bottom: 1px solid var(--line);
      vertical-align: top;
    }
    th {
      font-size: 12px;
      color: var(--muted);
      font-weight: 600;
    }
    td.mono {
      font-family: var(--mono);
      font-size: 12px;
      word-break: break-all;
    }
    .table-wrap { overflow-x: auto; }
    .toast {
      position: fixed;
      bottom: 20px;
      right: 20px;
      background: var(--ink);
      color: #fff;
      padding: 10px 16px;
      border-radius: 10px;
      font-size: 13px;
      opacity: 0;
      transform: translateY(8px);
      transition: opacity 0.2s, transform 0.2s;
      pointer-events: none;
    }
    .toast.show { opacity: 1; transform: translateY(0); }
    .section-head {
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      justify-content: space-between;
      gap: 10px;
      margin-bottom: 8px;
    }
  </style>
</head>
<body>
  <div class="wrap">
    <header>
      <div class="brand">
        <h1>小贴 / Pastelet 授权发码后台</h1>
        <p>Cloudflare Access 零信任保护 · 直连香港 FC 生产授权库</p>
      </div>
      <div class="user-bar">
        <span class="badge">${safeEmail}</span>
        <a class="logout" href="${logoutUrl}">退出登录</a>
      </div>
    </header>

    <div class="tabs" role="tablist">
      <button class="tab-btn active" data-tab="single">单个发码</button>
      <button class="tab-btn" data-tab="batch">批量发码</button>
      <button class="tab-btn" data-tab="revoke">撤销授权</button>
    </div>

    <section id="panel-single" class="card panel active">
      <h2>生成单个兑换码</h2>
      <p class="hint">订单号仅允许字母、数字、点、下划线、连字符（1–80 字符），用于日后对账或定位撤销。</p>
      <div class="form-grid">
        <div>
          <label for="single-order">订单号 / 备注</label>
          <input id="single-order" type="text" maxlength="80" placeholder="manual-20261230-001">
        </div>
      </div>
      <div class="actions">
        <button id="btn-single" class="primary">生成兑换码</button>
        <button id="btn-single-reset" class="secondary" type="button">换一个默认订单号</button>
        <span id="single-status" class="status"></span>
      </div>
      <div id="single-result" class="result-box" style="display:none"></div>
    </section>

    <section id="panel-batch" class="card panel">
      <h2>批量生成兑换码（1–50 个）</h2>
      <p class="hint">每个兑换码自动按 <code>前缀-序号</code> 命名订单号。服务端只存哈希不回显明文码，生成后请及时复制或导出 CSV。</p>
      <div class="form-grid">
        <div>
          <label for="batch-prefix">批次前缀</label>
          <input id="batch-prefix" type="text" maxlength="64" placeholder="batch-20261230">
        </div>
        <div>
          <label for="batch-count">生成数量（1–50）</label>
          <input id="batch-count" type="number" min="1" max="50" value="10">
          <div class="quick-nums">
            <button type="button" class="chip" data-count="5">5 个</button>
            <button type="button" class="chip" data-count="10">10 个</button>
            <button type="button" class="chip" data-count="20">20 个</button>
            <button type="button" class="chip" data-count="50">50 个</button>
          </div>
        </div>
        <div>
          <label for="batch-start">起始序号</label>
          <input id="batch-start" type="number" min="1" max="99999" value="1">
        </div>
      </div>
      <div class="actions">
        <button id="btn-batch" class="primary">开始批量生成</button>
        <span id="batch-status" class="status"></span>
      </div>
      <div id="batch-result" class="result-box" style="display:none"></div>
    </section>

    <section id="panel-revoke" class="card panel">
      <h2>撤销已有授权</h2>
      <p class="hint">请输入发码时返回的 <code>licenseId</code>（格式为 <code>license-</code> + 64 位十六进制）。撤销后客户端下次复验将失效。</p>
      <div class="form-grid">
        <div>
          <label for="revoke-id">licenseId</label>
          <input id="revoke-id" type="text" placeholder="license-0123456789abcdef...">
        </div>
      </div>
      <div class="actions">
        <button id="btn-revoke" class="danger">撤销该授权</button>
        <span id="revoke-status" class="status"></span>
      </div>
    </section>

    <section class="card">
      <div class="section-head">
        <div>
          <h2 style="margin:0">本浏览器发码记录</h2>
          <p class="hint" style="margin:4px 0 0">仅保存在当前浏览器 localStorage，方便随时复制或定位 licenseId 撤销。</p>
        </div>
        <div class="actions">
          <button id="btn-export-history" class="secondary" type="button">导出全部 CSV</button>
          <button id="btn-clear-history" class="secondary" type="button">清空记录</button>
        </div>
      </div>
      <div class="table-wrap">
        <table>
          <thead>
            <tr>
              <th>时间</th>
              <th>订单号</th>
              <th>兑换码</th>
              <th>licenseId</th>
              <th>操作</th>
            </tr>
          </thead>
          <tbody id="history-body"></tbody>
        </table>
      </div>
    </section>
  </div>

  <div id="toast" class="toast"></div>

  <script>
    const STORAGE_KEY = "pastelet_admin_issued_v1";
    const $ = (id) => document.getElementById(id);

    function pad2(n) { return String(n).padStart(2, "0"); }
    function nowStamp() {
      const d = new Date();
      return d.getFullYear() + pad2(d.getMonth() + 1) + pad2(d.getDate()) + "-" + pad2(d.getHours()) + pad2(d.getMinutes()) + pad2(d.getSeconds());
    }
    function defaultSingleOrder() {
      return "manual-" + nowStamp();
    }
    function defaultBatchPrefix() {
      const d = new Date();
      return "batch-" + d.getFullYear() + pad2(d.getMonth() + 1) + pad2(d.getDate()) + "-" + pad2(d.getHours()) + pad2(d.getMinutes());
    }

    function showToast(msg) {
      const el = $("toast");
      el.textContent = msg;
      el.classList.add("show");
      clearTimeout(el._t);
      el._t = setTimeout(() => el.classList.remove("show"), 2000);
    }

    async function copyText(text, label = "已复制") {
      try {
        await navigator.clipboard.writeText(text);
        showToast(label);
      } catch {
        const ta = document.createElement("textarea");
        ta.value = text;
        document.body.appendChild(ta);
        ta.select();
        document.execCommand("copy");
        document.body.removeChild(ta);
        showToast(label);
      }
    }

    function esc(str) {
      return String(str).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
    }

    function loadHistory() {
      try {
        return JSON.parse(localStorage.getItem(STORAGE_KEY) || "[]");
      } catch {
        return [];
      }
    }

    function saveHistory(items) {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(items.slice(0, 500)));
      renderHistory();
    }

    function appendHistory(newItems) {
      const ts = new Date().toLocaleString("zh-CN", { hour12: false });
      const existing = loadHistory();
      const wrapped = newItems.map((it) => ({ ...it, time: ts, revoked: false }));
      saveHistory([...wrapped, ...existing]);
    }

    function markRevoked(licenseId) {
      const list = loadHistory().map((it) => it.licenseId === licenseId ? { ...it, revoked: true } : it);
      saveHistory(list);
    }

    function downloadCsv(rows, filename) {
      const header = ["time", "order", "code", "licenseId", "status"];
      const lines = [header.join(",")];
      for (const r of rows) {
        const vals = [r.time || "", r.order || "", r.code || "", r.licenseId || "", r.revoked ? "revoked" : "issued"];
        lines.push(vals.map((v) => '"' + String(v).replace(/"/g, '""') + '"').join(","));
      }
      const blob = new Blob(["\\uFEFF" + lines.join("\\n")], { type: "text/csv;charset=utf-8" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = filename;
      a.click();
      URL.revokeObjectURL(url);
    }

    function renderHistory() {
      const body = $("history-body");
      const list = loadHistory();
      if (!list.length) {
        body.innerHTML = '<tr><td colspan="5" style="color:var(--muted);text-align:center;padding:20px">暂无发码记录</td></tr>';
        return;
      }
      body.innerHTML = list.map((it, idx) => \`
        <tr>
          <td>\${esc(it.time || "")}\${it.revoked ? ' <span style="color:var(--danger);font-weight:600">[已撤销]</span>' : ""}</td>
          <td class="mono">\${esc(it.order)}</td>
          <td class="mono">\${esc(it.code)}</td>
          <td class="mono" style="max-width:180px">\${esc(it.licenseId)}</td>
          <td>
            <button class="secondary" style="padding:4px 8px;font-size:12px" data-copy-idx="\${idx}">复制码</button>
            <button class="secondary" style="padding:4px 8px;font-size:12px" data-revoke-idx="\${idx}">去撤销</button>
          </td>
        </tr>
      \`).join("");

      body.querySelectorAll("[data-copy-idx]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const item = list[Number(btn.dataset.copyIdx)];
          if (item) copyText(item.code, "已复制兑换码");
        });
      });
      body.querySelectorAll("[data-revoke-idx]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const item = list[Number(btn.dataset.revokeIdx)];
          if (!item) return;
          $("revoke-id").value = item.licenseId;
          switchTab("revoke");
          showToast("已填入 licenseId");
        });
      });
    }

    function switchTab(name) {
      document.querySelectorAll(".tab-btn").forEach((b) => b.classList.toggle("active", b.dataset.tab === name));
      document.querySelectorAll(".panel").forEach((p) => p.classList.toggle("active", p.id === "panel-" + name));
    }

    document.querySelectorAll(".tab-btn").forEach((btn) => {
      btn.addEventListener("click", () => switchTab(btn.dataset.tab));
    });

    document.querySelectorAll(".chip[data-count]").forEach((chip) => {
      chip.addEventListener("click", () => {
        $("batch-count").value = chip.dataset.count;
      });
    });

    $("single-order").value = defaultSingleOrder();
    $("batch-prefix").value = defaultBatchPrefix();
    $("btn-single-reset").addEventListener("click", () => {
      $("single-order").value = defaultSingleOrder();
    });

    $("btn-single").addEventListener("click", async () => {
      const order = $("single-order").value.trim();
      const status = $("single-status");
      const box = $("single-result");
      if (!order) {
        status.textContent = "请填写订单号 / 备注";
        status.className = "status error";
        return;
      }
      $("btn-single").disabled = true;
      status.textContent = "正在发码...";
      status.className = "status";
      try {
        const res = await fetch("/api/issue", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ order })
        });
        const data = await res.json();
        if (!res.ok) {
          throw new Error(data.error || ("HTTP " + res.status));
        }
        appendHistory([data]);
        status.textContent = "生成成功";
        status.className = "status ok";
        box.style.display = "block";
        box.innerHTML = \`
          <div style="font-size:12px;color:var(--muted)">兑换码（已生成，可直接发给用户）</div>
          <div class="code-big">\${esc(data.code)}</div>
          <div class="meta-line">订单号：\${esc(data.order)}</div>
          <div class="meta-line">licenseId：\${esc(data.licenseId)}</div>
          <div class="actions" style="margin-top:12px">
            <button id="copy-single-code" class="primary" type="button">复制兑换码</button>
            <button id="copy-single-all" class="secondary" type="button">复制完整信息</button>
          </div>
        \`;
        $("copy-single-code").addEventListener("click", () => copyText(data.code, "已复制兑换码"));
        $("copy-single-all").addEventListener("click", () => {
          copyText(\`订单号: \${data.order}\\n兑换码: \${data.code}\\nlicenseId: \${data.licenseId}\`, "已复制完整信息");
        });
        $("single-order").value = defaultSingleOrder();
      } catch (err) {
        status.textContent = "发码失败：" + err.message;
        status.className = "status error";
      } finally {
        $("btn-single").disabled = false;
      }
    });

    $("btn-batch").addEventListener("click", async () => {
      const prefix = $("batch-prefix").value.trim();
      const count = Number($("batch-count").value);
      const startIndex = Number($("batch-start").value) || 1;
      const status = $("batch-status");
      const box = $("batch-result");
      if (!prefix || !Number.isInteger(count) || count < 1 || count > 50) {
        status.textContent = "请检查前缀与数量（1–50）";
        status.className = "status error";
        return;
      }
      $("btn-batch").disabled = true;
      status.textContent = \`正在批量生成 \${count} 个兑换码...\`;
      status.className = "status";
      try {
        const res = await fetch("/api/issue-batch", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ prefix, count, startIndex })
        });
        const data = await res.json();
        if (!res.ok) {
          throw new Error(data.error || ("HTTP " + res.status));
        }
        const items = data.items || [];
        const failed = data.failed || [];
        if (items.length) appendHistory(items);
        status.textContent = \`完成：成功 \${items.length} 个\${failed.length ? "，失败 " + failed.length + " 个" : ""}\`;
        status.className = failed.length ? "status error" : "status ok";
        box.style.display = "block";
        box.innerHTML = \`
          <div class="actions" style="margin-bottom:10px">
            <button id="copy-batch-codes" class="primary" type="button">复制全部兑换码（\${items.length} 个）</button>
            <button id="export-batch-csv" class="secondary" type="button">导出本批 CSV</button>
          </div>
          <div class="table-wrap">
            <table>
              <thead><tr><th>#</th><th>订单号</th><th>兑换码</th><th>licenseId</th></tr></thead>
              <tbody>
                \${items.map((it, i) => \`<tr><td>\${i + 1}</td><td class="mono">\${esc(it.order)}</td><td class="mono">\${esc(it.code)}</td><td class="mono">\${esc(it.licenseId)}</td></tr>\`).join("")}
              </tbody>
            </table>
          </div>
        \`;
        $("copy-batch-codes").addEventListener("click", () => {
          copyText(items.map((it) => it.code).join("\\n"), \`已复制 \${items.length} 个兑换码\`);
        });
        $("export-batch-csv").addEventListener("click", () => {
          const ts = new Date().toLocaleString("zh-CN", { hour12: false });
          downloadCsv(items.map((it) => ({ ...it, time: ts, revoked: false })), \`\${prefix}.csv\`);
        });
        $("batch-prefix").value = defaultBatchPrefix();
      } catch (err) {
        status.textContent = "批量发码失败：" + err.message;
        status.className = "status error";
      } finally {
        $("btn-batch").disabled = false;
      }
    });

    $("btn-revoke").addEventListener("click", async () => {
      const licenseId = $("revoke-id").value.trim();
      const status = $("revoke-status");
      if (!/^license-[0-9a-f]{64}$/.test(licenseId)) {
        status.textContent = "licenseId 格式不正确（应为 license- 加 64 位小写十六进制）";
        status.className = "status error";
        return;
      }
      if (!confirm("确认要永久撤销该授权吗？\\n" + licenseId)) return;
      $("btn-revoke").disabled = true;
      status.textContent = "正在撤销...";
      status.className = "status";
      try {
        const res = await fetch("/api/revoke", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ licenseId })
        });
        const data = await res.json();
        if (!res.ok) {
          throw new Error(data.error || ("HTTP " + res.status));
        }
        markRevoked(licenseId);
        status.textContent = "已成功撤销：" + licenseId;
        status.className = "status ok";
        showToast("授权已撤销");
      } catch (err) {
        status.textContent = "撤销失败：" + err.message;
        status.className = "status error";
      } finally {
        $("btn-revoke").disabled = false;
      }
    });

    $("btn-export-history").addEventListener("click", () => {
      const list = loadHistory();
      if (!list.length) return showToast("暂无记录可导出");
      downloadCsv(list, "pastelet-licenses-" + nowStamp() + ".csv");
    });

    $("btn-clear-history").addEventListener("click", () => {
      if (!confirm("仅清空当前浏览器本地记录，不会影响云端已发出的授权。确认清空？")) return;
      localStorage.removeItem(STORAGE_KEY);
      renderHistory();
      showToast("已清空本地记录");
    });

    renderHistory();
  </script>
</body>
</html>`;
}

export default {
  async fetch(request, env) {
    const auth = await verifyAccessJwt(request, env);
    if (!auth.ok) {
      return jsonResponse({ error: auth.error }, auth.status);
    }

    const url = new URL(request.url);

    if (request.method === "GET" && url.pathname === "/") {
      const html = renderHtml(auth.email, (env.ACCESS_TEAM_DOMAIN || "").trim());
      return new Response(html, {
        status: 200,
        headers: {
          "Content-Type": "text/html; charset=utf-8",
          "Cache-Control": "no-store",
          "X-Content-Type-Options": "nosniff",
          "X-Frame-Options": "DENY",
          "Referrer-Policy": "no-referrer",
          "Content-Security-Policy":
            "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'"
        }
      });
    }

    if (request.method === "GET" && url.pathname === "/api/me") {
      return jsonResponse({ email: auth.email });
    }

    if (request.method === "POST") {
      if (!checkSameOrigin(request)) {
        return jsonResponse({ error: "cross_origin_forbidden" }, 403);
      }

      let body;
      try {
        body = await request.json();
      } catch {
        return jsonResponse({ error: "invalid_json" }, 400);
      }
      if (!body || typeof body !== "object") {
        return jsonResponse({ error: "invalid_request" }, 400);
      }

      if (url.pathname === "/api/issue") {
        const order = typeof body.order === "string" ? body.order.trim() : "";
        if (!ORDER_RE.test(order)) {
          return jsonResponse({ error: "invalid_order" }, 400);
        }
        const upstream = await callUpstream(env, "/admin/issue", { order });
        return jsonResponse(upstream.body, upstream.status);
      }

      if (url.pathname === "/api/issue-batch") {
        const prefix = typeof body.prefix === "string" ? body.prefix.trim() : "";
        const count = Number(body.count);
        const startIndex = Number.isInteger(Number(body.startIndex)) && Number(body.startIndex) >= 1 ? Number(body.startIndex) : 1;

        if (!Number.isInteger(count) || count < 1 || count > MAX_BATCH_COUNT) {
          return jsonResponse({ error: "invalid_count" }, 400);
        }
        const padWidth = Math.max(3, String(startIndex + count - 1).length);
        const sampleOrder = `${prefix}-${String(startIndex + count - 1).padStart(padWidth, "0")}`;
        if (!prefix || !ORDER_RE.test(sampleOrder)) {
          return jsonResponse({ error: "invalid_prefix" }, 400);
        }

        const orders = [];
        for (let i = 0; i < count; i++) {
          orders.push(`${prefix}-${String(startIndex + i).padStart(padWidth, "0")}`);
        }

        const items = [];
        const failed = [];
        for (let i = 0; i < orders.length; i += BATCH_CONCURRENCY) {
          const chunk = orders.slice(i, i + BATCH_CONCURRENCY);
          const settled = await Promise.all(
            chunk.map(async (order) => {
              const res = await callUpstream(env, "/admin/issue", { order });
              return { order, res };
            })
          );
          for (const { order, res } of settled) {
            if (res.ok && res.body && res.body.code) {
              items.push(res.body);
            } else {
              failed.push({ order, status: res.status, error: res.body?.error || "issue_failed" });
            }
          }
        }
        return jsonResponse({ items, failed }, items.length > 0 ? 200 : 502);
      }

      if (url.pathname === "/api/revoke") {
        const licenseId = typeof body.licenseId === "string" ? body.licenseId.trim() : "";
        if (!LICENSE_ID_RE.test(licenseId)) {
          return jsonResponse({ error: "invalid_license" }, 400);
        }
        const upstream = await callUpstream(env, "/admin/revoke", { licenseId });
        return jsonResponse(upstream.body, upstream.status);
      }
    }

    return jsonResponse({ error: "not_found" }, 404);
  }
};
