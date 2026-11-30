# Dashboard Slice Walkthrough — What I Built, Why, and How It Fits Together
# 仪表盘部分实现讲解 — 我做了什么、为什么这么做、以及它们怎么协作

Hui Luo · CS6620 Group 3 · Milestone 1

This doc is a tour of my slice of the project — the frontend, Cognito auth, API Gateway, and hosting. It uses one running metaphor (**a bank compliance office**) so the pieces make sense as a whole.

本文档带你走一遍我负责的那一片 —— 前端、Cognito 身份认证、API Gateway、以及静态托管。为了把零散的组件串起来，我用一个贯穿始终的比喻：**整家银行合规办公楼**。这是故意的 —— 项目本身就在为银行合规场景服务。

---

## 0. First: What Is the Whole Project? / 首先：整个项目在做什么？

The course gave us two prebuilt security-scanning tools (both are Node.js apps under `pentest/backend/` and `sast/backend/`):

- **SAST scanner** — reads source code *without running it* and flags vulnerabilities (hardcoded secrets, SQL injection patterns, weak crypto, etc.). Called "static" because the code is never executed.
- **API Pentester** — fires HTTP requests at a *running* API and flags vulnerabilities it finds at runtime (missing auth, verbose errors, injection responses). Called "dynamic" because it tests the live system.

课程提供了两个现成的安全扫描工具（都是 Node.js 应用，位于 `pentest/backend/` 和 `sast/backend/`）：

- **SAST 扫描器** —— **不运行代码**就能读源代码，找出漏洞（硬编码密钥、SQL 注入模式、弱加密等）。叫"静态"是因为从不真正执行被扫描的代码。
- **API 渗透测试器** —— 对着一个**正在运行的** API 发 HTTP 请求，在运行时找漏洞（缺失鉴权、报错信息过于详细、响应里带注入痕迹）。叫"动态"是因为它测的是跑起来的系统。

**What our team is building on top:** A **compliance & audit platform** that:

1. Wraps both scanners so they run automatically (scheduled + on-demand) in the cloud.
2. Stores every scan report tamper-evidently in S3 (Object Lock), because regulators need to trust the evidence has not been edited.
3. Gives a compliance officer a **React dashboard** to see all scans in one place, drill into findings, and export an evidence bundle to hand to auditors.
4. Logs every action in CloudTrail so the platform itself is auditable.

**我们团队要在这两个工具之上搭什么：** 一个**合规与审计平台**，具体做四件事：

1. 把两个扫描器包装成云上自动运行的服务（定时 + 按需）。
2. 把每一次扫描报告以**防篡改**的方式存进 S3（Object Lock 不可修改），因为监管机构必须能相信这些证据没有被改过。
3. 给合规官一个 **React 仪表盘**，能统一看到所有扫描结果，钻进单个漏洞看详情，一键打包证据给审计员。
4. 平台本身的所有操作都被 CloudTrail 记录下来，所以平台自己也是可审计的。

**My slice (Role 3) covers #3 in that list, plus the Cognito login and the API Gateway that the dashboard talks to.** Teammates cover the other pieces (see Section 4).

**我这一片（Role 3）做的就是第 3 点 —— 仪表盘，外加它需要的 Cognito 登录和 API Gateway 入口。** 其他部分由队友负责（见第 4 节）。

---

## 1. The Big Picture / 整体架构

### The metaphor: a bank compliance office / 比喻：银行合规办公楼

| Real AWS piece | In the metaphor | 中文比喻 |
|---|---|---|
| **Cognito User Pool** | HR office that issues employee ID badges | 人事部，负责发放员工工牌 |
| **JWT (ID token)** | The badge itself — digitally signed, has expiration | 工牌本身 —— 带有数字签名和有效期 |
| **Cognito Hosted UI** | The HR front desk where employees go to get their badge | 人事部的前台窗口，员工在这里领取工牌 |
| **API Gateway + JWT authorizer** | Security guard at the office door checking badges | 大楼门口的保安，负责检查工牌 |
| **Stub Lambda** | A clerk behind the counter, only works when summoned | 柜台后面的办事员，只在有人来办事时才工作 |
| **S3 + CloudFront** | Lobby + reception terminals at branches worldwide | 大楼大厅 + 全球各分行的接待终端 |
| **React dashboard** | The computer screen on the clerk's desk | 办事员桌面上的电脑屏幕 |
| **Terraform** | The architect's blueprint that builds the whole office automatically | 建筑师的施工蓝图，用来一键建造整栋楼 |

### High-level flow / 高层流程

```
Browser (you)
    │
    │  1. Click "Sign in"
    ▼
Cognito Hosted UI  ──────────► issues JWT (ID token)
    │
    │  2. Redirects back with code → exchanged for JWT
    ▼
React Dashboard (held in browser memory)
    │
    │  3. fetch("/scans", Authorization: Bearer <JWT>)
    ▼
API Gateway  ── JWT valid? ──► NO → 401
                            ── YES → forward to Lambda
    │
    ▼
Stub Lambda ──► returns canned JSON (scans, findings, export URL)
    │
    ▼
Browser renders the scan list
```

**在中文里简述整个流程：** 你打开网页 → 点"登录"去 Cognito 窗口领工牌（JWT） → 拿着工牌回到仪表盘 → 仪表盘每次请求数据时都把工牌塞进 HTTP 头 → 门口保安（API Gateway）检查工牌是否有效 → 如果合法就把请求转给柜台办事员（Lambda）→ 办事员返回数据 → 浏览器渲染出扫描列表。

---

## 2. Component-by-Component / 逐个组件讲解

### File-extension primer (so the code blocks below make sense) / 文件后缀速查

Before the code quotes, a one-line reminder of what each file type is:

- **`.tf`** — Terraform HCL. Describes AWS resources we want to exist. We **do not run** `.tf` files directly; `terraform apply` reads them and calls AWS APIs to create / update / delete resources to match.
- **`.ts` / `.tsx`** — TypeScript (and TypeScript + JSX for React). Compiles to JavaScript. We get type checking that catches typos and wrong shapes before the app ships.
- **`.mjs`** — JavaScript ES-module file. Runs directly in Node.js (what AWS Lambda executes). We use `.mjs` for the Lambda handler so Node runs it in ESM mode — `import`/`export` instead of old-style `require`.

正式看代码之前，先一句话说清三种文件：

- **`.tf`** —— Terraform HCL 配置。**描述**我们想要什么 AWS 资源。文件本身**不运行**，而是 `terraform apply` 读取它们，再调 AWS API 去创建、修改、删除资源来匹配描述。
- **`.ts` / `.tsx`** —— TypeScript（以及用于 React 的 TypeScript + JSX）。会被编译成 JavaScript。好处是类型检查能在上线前抓到错别字和错用的数据结构。
- **`.mjs`** —— JavaScript 的 ES 模块文件。Node.js（即 AWS Lambda 的运行时）能直接执行。用 `.mjs` 是为了让 Node 以 ES 模块方式运行它 —— 用 `import`/`export`，而不是老式的 `require`。

---

### 2.1 Cognito User Pool — 人事部

**What it is:** A managed AWS service that handles user accounts, passwords, sign-in, sign-out, MFA, password reset — all the boring-but-dangerous identity work you do not want to re-implement.

**是什么：** AWS 托管的用户身份系统。负责注册、登录、改密码、多因子认证等所有"无聊但出错就完蛋"的身份相关工作。我们自己不需要写这一套。

**Why we use it (not DIY):** Writing your own auth is a cardinal sin. Cognito gives us a hosted login page (Hosted UI), token issuance, and three "groups" (`reviewer`, `operator`, `admin`) for role-based access — exactly matching the proposal's three personas.

**为什么用它：** 自己写身份认证是软件界的头号罪过，容易写出安全漏洞。Cognito 直接提供托管登录页 + 令牌发放 + 用户分组（`reviewer` / `operator` / `admin`），刚好对应我们提案里的三种角色。

**Key code — `infra/dashboard/cognito.tf`** *(Terraform; the file-top comment summarizes the whole file's purpose):*

```hcl
# Cognito User Pool — the identity system for the compliance dashboard.
# Defines who can log in, how, and what role they have.
# The app client at the bottom is the "registration" the React SPA uses
# to request tokens via the OAuth authorization-code flow.

resource "aws_cognito_user_pool" "main" {
  name = "${local.name_prefix}-users"
  password_policy {
    minimum_length    = 8
    require_lowercase = true
    require_numbers   = true
    require_uppercase = true
  }
  auto_verified_attributes = ["email"]
}

resource "aws_cognito_user_group" "reviewer" { name = "reviewer" ... }
resource "aws_cognito_user_group" "operator" { name = "operator" ... }
resource "aws_cognito_user_group" "admin"    { name = "admin"    ... }

resource "aws_cognito_user_pool_client" "spa" {
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = ["openid", "email", "profile"]
  supported_identity_providers         = ["COGNITO"]
  callback_urls                        = [var.local_dev_url, "https://${...cloudfront...}/"]
}
```

The `aws_cognito_user_pool_client` resource is the "app registration" — it tells Cognito "a React single-page app will be asking for tokens; here's where to redirect after login."

`aws_cognito_user_pool_client` 这个资源相当于"应用登记"—— 告诉 Cognito："有一个 React 单页应用要来请求令牌，登录完成后请跳转回这个网址。"

---

### 2.2 JWT (JSON Web Token) — 工牌本身

**What it is:** A string that looks like `eyJhbGciOi...xxx.yyy.zzz`. Three parts separated by dots: header, payload, signature. The payload says *who you are* and *when the token expires*; the signature is Cognito's cryptographic stamp proving it was really issued by them.

**是什么：** 一串形如 `eyJhbGciOi...xxx.yyy.zzz` 的字符串。用点分成三段：头部、载荷、签名。载荷里写着"你是谁"和"有效期到什么时候"；签名是 Cognito 用私钥加密盖的"章"，证明这个工牌真的是它发的，不是伪造的。

**Why this matters:** Once API Gateway has the public key from Cognito, it can verify any JWT **without calling Cognito again.** That is why the auth path is fast — no round-trip for every request.

**关键优势：** API Gateway 只需要拿到 Cognito 的公钥一次，之后每个请求的工牌都能本地验证，**不用再去问 Cognito**。所以整个链路很快，不会每次都多一次网络请求。

---

### 2.3 Cognito Hosted UI — 人事部前台窗口

**What it is:** A pre-built login page that AWS hosts at a URL like `https://cs6620-compliance-dev-123456789012.auth.us-east-1.amazoncognito.com/login`. You do not have to write any HTML for the login screen.

**是什么：** AWS 托管的现成登录页，网址类似 `https://cs6620-compliance-dev-123456789012.auth.us-east-1.amazoncognito.com/login`。你不用写一行登录页的 HTML。

**Key code — `frontend/src/App.tsx`** *(React + TypeScript; one button triggers the whole OAuth dance):*

```typescript
// App shell — handles the top-level sign in / sign out state and
// routing between the scans list and finding detail pages.

import { signInWithRedirect, signOut } from "aws-amplify/auth";

<button onClick={() => signInWithRedirect()}>Sign in with Cognito</button>
```

That one line of code redirects the browser to the Hosted UI. After the user types their email + password, Cognito redirects back to our React app with a one-time code; Amplify silently exchanges that code for a JWT. The user never sees the complexity.

那一行代码就把浏览器跳转到 Cognito 托管登录页。用户输完邮箱密码，Cognito 带着一个一次性 code 跳回我们的 React 应用；Amplify 库偷偷把这个 code 换成 JWT 存起来。用户完全不需要知道中间发生了什么。

---

### 2.4 API Gateway + JWT Authorizer — 门口保安

**What it is:** API Gateway is AWS's managed HTTP front door. The **JWT authorizer** is the specific guard who stands at the door and checks every incoming request's `Authorization: Bearer <JWT>` header.

**是什么：** API Gateway 是 AWS 托管的 HTTP 入口。**JWT authorizer** 是专门的"保安配置"—— 它守在门口，检查每个进来的请求头里的 `Authorization: Bearer <JWT>` 是否合法。

**Key code — `infra/dashboard/apigateway.tf`** *(Terraform; defines the public HTTP front door plus the guard):*

```hcl
# API Gateway (HTTP API) — the public front door of the dashboard.
# Every browser request hits here first. The Cognito JWT authorizer
# rejects requests that do not carry a valid token issued by our
# User Pool; valid requests are forwarded to the stub Lambda.

resource "aws_apigatewayv2_authorizer" "cognito" {
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]
  jwt_configuration {
    issuer   = "https://cognito-idp.${var.region}.amazonaws.com/${aws_cognito_user_pool.main.id}"
    audience = [aws_cognito_user_pool_client.spa.id]
  }
}

resource "aws_apigatewayv2_route" "protected" {
  for_each           = toset(local.protected_routes)   # /scans, /findings, /export
  route_key          = each.value
  target             = "integrations/${aws_apigatewayv2_integration.stub.id}"
  authorizer_id      = aws_apigatewayv2_authorizer.cognito.id
  authorization_type = "JWT"
}
```

The `issuer` field tells the authorizer "trust only JWTs issued by *my* Cognito pool." The `audience` field pins it to *my* app client — so a JWT from someone else's Cognito pool, or even a different app in the same pool, cannot access my API.

`issuer` 字段告诉保安"只信任**我这个** Cognito 池发的工牌"。`audience` 字段进一步限定"**只信任给我这个 App 用的工牌**"—— 别的 Cognito 池发的工牌、或者同一个池里给别的应用发的工牌，都通不过。

**Demo value:** `curl https://.../scans` without a header → `401 Unauthorized`. Same URL with `-H "Authorization: Bearer <JWT>"` → `200 OK` with real JSON. This single contrast is one of the strongest pieces of evidence I will show in the video.

**演示价值：** 不带工牌 `curl` → 401 被拒；带工牌 → 200 返回 JSON。这个对比就是视频里最有力的一段实证。

---

### 2.5 Stub Lambda — 柜台办事员

**What it is:** A small Node.js function that runs in AWS without me renting a server. It wakes up when a request arrives, returns JSON, and goes back to sleep. No idle cost.

**是什么：** 一小段 Node.js 代码，跑在 AWS 上，我不用租服务器。有请求就醒来、返回 JSON、然后睡觉。闲着的时候不花钱。

**Why "stub"?** Member 2 is building the real orchestrator Lambda (which will call the ECS Fargate scanners, write to RDS, etc.). For Milestone 1, I replace it with a stub that returns hard-coded scan data — **so my grade does not depend on their schedule.**

**为什么叫"stub"（替身）？** 组员 2 在写真正的编排 Lambda（会调用 ECS 扫描任务、写 RDS 等）。为了 Milestone 1 我先用一个假的 Lambda 顶着位置，返回写死的扫描数据 —— **这样我的个人成绩不依赖他们的进度。**

**What scan data does it return — SAST, Pentest, or both?** **Both.** The dashboard's job is to give the compliance officer *one unified view* across both scanning engines, so the stub ships one example SAST scan **and** one example Pentest scan. The scan object has an `engine: "sast" | "pentest"` field so the UI can label and filter them.

**它返回的是 SAST 还是 Pentest 的扫描结果？两个都有。** 仪表盘的核心价值就是让合规官**在同一个地方**看到两种扫描引擎的全部结果，所以我的 stub 故意返回一个 SAST 扫描和一个 Pentest 扫描。每个 scan 对象都有一个 `engine: "sast" | "pentest"` 字段，前端据此做标签和筛选。

**Why return scan results at all?** Because that is literally the product. The compliance officer's day-to-day workflow is: *"Did last night's scheduled scans run? Any new HIGH findings? If yes, drill in; then export the evidence bundle so I can show the auditor."* All three steps are driven by `GET /scans` → `GET /scans/{id}/findings/{id}` → `POST /scans/{id}/export`.

**为什么要返回扫描结果？** 因为这就是产品本身。合规官的日常工作就是三步：*"昨晚定时扫描跑了吗？有没有新的 HIGH 严重级别发现？如果有，点进去看详情，然后导出证据包交给审计员。"* 这三步正好对应三个接口：`GET /scans` → `GET /scans/{id}/findings/{id}` → `POST /scans/{id}/export`。

**Key code — `infra/dashboard/stub-lambda/index.mjs`** *(Node.js ES-module; this is the actual Lambda handler AWS invokes on every request):*

```javascript
// Stub Lambda behind API Gateway. Replace with Member 2's real orchestrator
// once their backend is ready. For Milestone 1, this proves the full
// browser -> Cognito -> API Gateway -> Lambda path with a Cognito JWT.

const SCANS = [
  { id: "scan-20261117-001", engine: "sast",    target: "online-banking-api",
    counts: { high: 2, medium: 3, low: 5 },
    findings: [
      { id: "f1", severity: "HIGH", title: "Hardcoded API key" },
      { id: "f2", severity: "HIGH", title: "SQL injection in /accounts" },
    ] },
  { id: "scan-20261117-002", engine: "pentest", target: "online-banking-api",
    counts: { high: 1, medium: 2, low: 1 },
    findings: [
      { id: "p1", severity: "HIGH", title: "Missing auth on /transactions" },
    ] },
];

export const handler = async (event) => {
  const method = event.requestContext?.http?.method;
  const path   = event.rawPath;

  if (method === "GET" && path === "/scans") return response(200, { scans: SCANS });

  const findingMatch = path.match(/^\/scans\/([^/]+)\/findings\/([^/]+)$/);
  if (method === "GET" && findingMatch) { /* return the specific finding */ }

  const exportMatch = path.match(/^\/scans\/([^/]+)\/export$/);
  if (method === "POST" && exportMatch) {
    return response(200, {
      bundleUrl: `https://example-evidence-bucket.s3.amazonaws.com/${scanId}/evidence.json`,
    });
  }
};
```

The JSON shape matches what my React expects and what I already shared with Member 2. When their real Lambda is ready, it just replaces mine at the same API Gateway route — **zero React changes.**

JSON 的结构和我 React 期望的格式一致，也和我发给组员 2 的契约一致。他的真 Lambda 做好后，直接替换我这个假的、挂在同一个 API Gateway 路由上 —— **前端代码一行都不用改。**

---

### 2.6 S3 + CloudFront — 大厅 + 全球接待网络

**What they are:**
- **S3** is object storage. Think of it as an infinitely large cloud hard drive. We dump the compiled React app (HTML + JS + CSS) into it.
- **CloudFront** is AWS's CDN (Content Delivery Network). It caches those files at ~400 edge locations around the world so users in Tokyo load the app from a Tokyo cache, not from our bucket in Virginia.

**是什么：**
- **S3** 是对象存储，可以理解为无限大的云硬盘。我们把编译好的 React 应用（HTML + JS + CSS）扔进去。
- **CloudFront** 是 AWS 的 CDN。它在全球约 400 个边缘节点上缓存 S3 里的文件，这样东京的用户从东京节点加载，而不是绕半个地球去弗吉尼亚州读我们的 S3。

**Why both, not just S3?** You *can* serve an SPA directly from S3, but it is HTTP-only, slow globally, and has no deep-link support. CloudFront fixes all three: free HTTPS, global edge caching, and I configured it to redirect 403/404 back to `/index.html` so React Router can handle `/scans/xxx/findings/yyy` deep links.

**为什么要两个，不直接用 S3？** 直接用 S3 也能出网页，但只有 HTTP、全球都慢、而且不支持深链接（单页应用的路由会 404）。CloudFront 一次性解决三个问题：免费 HTTPS、全球边缘缓存、而且我配置了把 403/404 重定向到 `/index.html`，这样 React Router 能正常处理 `/scans/xxx/findings/yyy` 这类路由。

**Key code — `infra/dashboard/hosting.tf`** *(Terraform; defines a private S3 bucket that only CloudFront can read):*

```hcl
# S3 + CloudFront — static hosting for the React build output.
# S3 bucket is fully private; CloudFront is the only principal
# allowed to read from it (via Origin Access Control). CloudFront
# gives us HTTPS + global edge caching + the 403/404 -> index.html
# rewrite that React Router needs to handle deep links.

resource "aws_cloudfront_distribution" "frontend" {
  origin {
    domain_name              = aws_s3_bucket.frontend.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.frontend.id
  }
  default_cache_behavior {
    viewer_protocol_policy = "redirect-to-https"
  }
  custom_error_response {
    error_code         = 403
    response_code      = 200
    response_page_path = "/index.html"   # SPA deep-link rescue
  }
}
```

The S3 bucket itself is **completely private** — no public read permissions. CloudFront uses an **Origin Access Control (OAC)** to be the *only* thing allowed to read from the bucket. That is a current AWS security best practice.

S3 桶本身是**完全私有**的，不对公网开放读权限。CloudFront 通过 **Origin Access Control（OAC）** 成为**唯一**能读取这个桶的身份。这是当前 AWS 推荐的最佳安全实践。

---

### 2.7 React + Amplify — 办事员桌面上的电脑

**React** is the UI framework; **Amplify Auth v6** is a thin AWS library that handles the Cognito dance (redirecting to Hosted UI, exchanging the code for a JWT, storing the JWT, refreshing it when it expires).

**React** 是前端 UI 框架；**Amplify Auth v6** 是 AWS 提供的一个轻量级库，帮我们处理 Cognito 的整个流程（跳转到托管登录页、拿 code 换 JWT、把 JWT 存起来、过期前自动刷新）。

**Key code — `frontend/src/lib/api.ts`** *(TypeScript; every API call goes through here so the JWT handling stays in one place):*

```typescript
// Authenticated API client — every function here grabs the current
// Cognito ID token from Amplify and attaches it as a Bearer header
// before calling API Gateway. If the stored token has expired,
// fetchAuthSession() silently refreshes it first.

import { fetchAuthSession } from "aws-amplify/auth";

async function authHeader(): Promise<HeadersInit> {
  const session = await fetchAuthSession();
  const token = session.tokens?.idToken?.toString();
  if (!token) throw new Error("No ID token — are you signed in?");
  return { Authorization: `Bearer ${token}` };
}

export async function getScans() {
  const res = await fetch(`${base}/scans`, { headers: await authHeader() });
  if (!res.ok) throw new Error(`GET /scans failed: ${res.status}`);
  return res.json();
}
```

Every API call grabs the current JWT from Amplify and stamps it into the `Authorization` header. If Amplify's stored token has expired, `fetchAuthSession()` quietly refreshes it first — the component code does not know or care.

每次 API 调用都从 Amplify 里取当前的 JWT，塞进 `Authorization` 头。如果 Amplify 存的 token 过期了，`fetchAuthSession()` 会在后台悄悄刷新 —— 组件代码完全感觉不到这一步。

---

### 2.8 Terraform — 建筑蓝图

**Why Terraform in one sentence:** I write `.tf` files that *describe* the AWS resources I want; `terraform apply` figures out what to create/update/delete to match — giving me a reproducible, version-controlled, one-command rebuild of the entire slice, whereas clicking in the AWS Console would produce nothing that can be recreated, reviewed in a pull request, or torn down cleanly.

**一句话讲为什么用 Terraform：** 我写 `.tf` 文件**描述**想要的 AWS 资源，`terraform apply` 自己算出要创建/修改/删除什么来匹配 —— 这样整套基础设施可复现、可用 Git 追踪、一条命令能重建；反之如果在 AWS 控制台里手动点击，啥都留不下来，也没法 code review，也没法干净地销毁。

**If we did not use Terraform:** Every rebuild (after a Learner Lab reset, or on a teammate's account) would mean 30+ minutes of console clicking, with high chance of forgetting a setting. There would also be no written record of *what* infrastructure exists — the only source of truth would be "whatever is currently in the Console."

**如果不用 Terraform：** 每次重建（Learner Lab 重置之后，或在队友账号上复现）都要在控制台里点三十多次，很容易漏配置。而且没有任何书面记录说明"我们到底部署了什么"—— 唯一的真相就是"控制台里现在长什么样"。

---

## 3. End-to-End Request Trace / 完整请求链路

Let's follow one click — the user clicks **"Export"** on a finding — through every layer.

我们跟踪一次完整点击 —— 用户在某个 finding 上点"Export"按钮 —— 看它经过哪些层。

```
1. User clicks "Export" button in React
   │   src/pages/Scans.tsx →  onClick={() => exportEvidence(s.id)}
   ▼
2. exportEvidence() calls Amplify's fetchAuthSession() to grab JWT
   │   src/lib/api.ts →  Authorization: Bearer eyJhbGci...
   ▼
3. Browser sends HTTPS POST to API Gateway
   │   POST https://abc123.execute-api.us-east-1.amazonaws.com/scans/scan-xxx/export
   │   Authorization: Bearer eyJhbGci...
   ▼
4. API Gateway's JWT authorizer verifies the token using Cognito's public key
   │   - Valid signature? ✓
   │   - Not expired?     ✓
   │   - Correct audience (app client id)? ✓
   │   → Forward to Lambda integration
   ▼
5. Lambda runs, matches path /scans/{id}/export, returns canned JSON
   │   { "scanId": "scan-xxx",
   │     "bundleUrl": "https://example-evidence-bucket.s3.amazonaws.com/..." }
   ▼
6. API Gateway returns the JSON to the browser
   │   (also writes an access log entry to CloudWatch — demo evidence)
   ▼
7. React shows alert("Evidence bundle: https://...")
```

Every one of these layers is visible in the video:
- Step 1: browser UI
- Step 2: DevTools Network tab showing the `Authorization` header
- Step 4: CloudWatch access log entry with `status=200`
- Step 5: CloudWatch Lambda log showing the handler was invoked
- Step 7: the alert popup on screen

视频里**每一层都可以展示出来**：步骤 1 看浏览器界面；步骤 2 打开开发者工具 Network 看请求头；步骤 4 去 CloudWatch 看访问日志；步骤 5 看 Lambda 日志；步骤 7 看屏幕上的弹窗。所以这一次点击就能把整个链路串起来 —— 这是视频最有信息密度的片段。

---

## 4. What I Have NOT Done (On Purpose) / 我故意没做的部分

For Milestone 1 scope, these are **intentionally out of scope** for my individual slice:

| Deferred piece | Why | Who picks it up |
|---|---|---|
| Real SAST / Pentest scanners running on ECS Fargate | Belongs to Member 2's backend work; stub Lambda substitutes | Member 2 |
| RDS PostgreSQL for scan metadata | Belongs to Member 1's infra slice | Member 1 |
| S3 Object Lock for immutable reports | Belongs to Member 1's infra slice | Member 1 |
| Alert configuration UI (SNS) | Stretch goal; skipped to protect the Thursday deadline | Me, later this week |
| EventBridge cron trigger | Belongs to orchestrator flow (Member 1 + Member 2) | Member 1 / 2 |

**Why this matters for the video:** I will say explicitly "the Lambda behind this API is a stub; the real orchestrator is Member 2's work." The rubric rewards honesty about in-progress scope and penalizes claiming teammates' work.

**为什么要在视频里说清楚：** 我会明确说"这个 Lambda 是替身，真正的编排 Lambda 是组员 2 做的"。评分标准明确奖励诚实的进度汇报，而把队友的工作说成自己的会扣分。

---

## 5. File Map / 文件地图

Where every piece lives, in one glance. / 一眼看清所有文件的位置：

```
final-project/
├── frontend/                          # React dashboard
│   ├── src/
│   │   ├── main.tsx                   # app entry point
│   │   ├── App.tsx                    # routing + sign in / sign out buttons
│   │   ├── lib/
│   │   │   ├── amplify.ts             # Amplify Auth config (reads env vars)
│   │   │   └── api.ts                 # authenticated fetch wrappers
│   │   └── pages/
│   │       ├── Scans.tsx              # scan list + export button
│   │       └── FindingDetail.tsx      # single finding view
│   ├── .env.example                   # template; real values from `terraform output`
│   └── package.json
│
├── infra/dashboard/                   # all my Terraform (named by what it builds)
│   ├── main.tf                        # providers, region, name prefix
│   ├── variables.tf                   # inputs (lambda role arn, region, etc.)
│   ├── outputs.tf                     # emits env block for frontend/.env.local
│   ├── cognito.tf                     # User Pool, Hosted UI domain, groups, app client
│   ├── lambda.tf                      # stub Lambda + CloudWatch log group
│   ├── apigateway.tf                  # HTTP API + JWT authorizer + routes
│   ├── hosting.tf                     # S3 bucket + CloudFront + OAC
│   └── stub-lambda/index.mjs          # the actual stub Lambda handler code
│
├── scripts/
│   └── deploy-frontend.sh             # build React + s3 sync + CF invalidate
│
├── pentest/                           # course-provided API pentester (untouched)
├── sast/                              # course-provided SAST scanner (untouched)
│
└── Docs/
    ├── MILESTONE1_RUNBOOK.md          # exact command sequence for deploy day
    └── ROLE3_WALKTHROUGH.md           # ← you are here
```

---

## 6. Two-Minute Recap / 两分钟速记

If I had to explain this to a classmate in one breath:

> "Our team is building a compliance & audit platform on top of two provided security scanners (SAST + API Pentest). My individual slice is the compliance officer's React dashboard, plus the Cognito login and the API Gateway it talks to. I use Amplify Auth to log the user in via Cognito's Hosted UI, attach the returned JWT to every API call, and hit an API Gateway endpoint protected by a Cognito JWT authorizer. Behind the gateway is a stub Lambda that returns canned SAST + Pentest scan results (Member 2's real orchestrator will drop into the same spot later with the same JSON shape). Everything is defined in Terraform and hosted on S3 + CloudFront."

一口气讲完的中文版：

> "我们团队在课程提供的两个安全扫描器（SAST + API 渗透）之上，搭一个合规与审计平台。我个人负责的是合规官用的 React 仪表盘，加上它需要的 Cognito 登录和 API Gateway。我用 Amplify Auth 让用户在 Cognito 托管登录页登录，拿到 JWT 之后塞进每一次 API 调用；API Gateway 这端挂着 Cognito JWT authorizer 做鉴权。网关后面是一个假 Lambda，返回写死的 SAST 和 Pentest 扫描结果；将来组员 2 的真 Lambda 以同样的 JSON 契约替换它即可。所有基础设施都用 Terraform 定义，前端托管在 S3 + CloudFront 上。"

---

## 7. Next Steps After Milestone 1 / Milestone 1 之后要做的

1. Replace stub Lambda with Member 2's real orchestrator (same JSON contract, no React changes).
2. Build the alert-config UI (SNS topic + email subscription form).
3. Add CloudFront URL into Cognito callback URLs (currently includes it, but only after CloudFront has a domain name — may need a second apply).
4. Integration test the full three-slice system in one AWS account for the final presentation.

1. 把假 Lambda 换成组员 2 的真实编排 Lambda（JSON 格式一致，前端一行都不用改）。
2. 做警报配置界面（SNS 主题 + 邮件订阅表单）。
3. 把 CloudFront URL 加入 Cognito 回调白名单（代码里已经写了 `try(...)`，但第一次 apply 时 CloudFront 域名还没生成，可能需要再 apply 一次）。
4. 为最终演示做三个人的切片集成测试。
