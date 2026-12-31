# zt-moon-guard HTTPS REST API 文档

本文档描述 `zt-moon-api` 提供的安全 HTTPS REST API 规范、HMAC-SHA256 防重放签名算法、全量端点定义、ACME 自动证书与 `fail2ban` 防爆破联动说明，以及多语言调用示例。

---

## 1. 安全架构概览

- **传输安全**：服务内置 TLS 1.2+（支持 `acme.sh` 自动签发 Let's Encrypt 纯公网 IP `shortlived` 证书 / 域名证书，以及自签 ECDSA P-256 兜底），支持 `SIGHUP`（`systemctl reload zt-moon-api`）无中断热重载证书。
- **超长密钥**：单级 128 位十六进制随机密钥（512-bit 高熵，`secrets.token_hex(64)`），保存于 `/etc/zt-moon-monitor/config.json`（权限 `600`），通过 `zt-moon-guard api rotate` 一键轮换。
- **HMAC-SHA256 + 时间戳 + Nonce 防重放**：每次请求必须携带 `X-ZT-Timestamp`、`X-ZT-Nonce`、`X-ZT-Signature`，服务端使用 `hmac.compare_digest` 恒定时间校验。
- **零指纹全鉴权**：**所有路径和所有方法**（包括 `/api/v1/health` 与任意未知路径如 `/.env`、`/admin`）一律先验签。失败统一返回极简 `401 Unauthorized` + `{"error":"unauthorized"}`，不暴露任何框架指纹或失败原因；同时隐藏 `Server` 响应头。
- **Fail2ban 深度联动**：所有鉴权失败与超频请求写入专用审计日志 `/var/log/zt-moon-api-auth.log`，由 `fail2ban`（`nftables-multiport`）自动封禁源 IP 对 API TCP 端口的访问（默认 10 分钟内失败 5 次封禁 24 小时，惯犯递增至 30 天，不影响 SSH 与 Moon UDP 端口）。
- **应用层限流与包体限制**：单 IP 默认每分钟最多 60 次请求（超限 `429`），请求体上限 64 KB（超限 `413`），Socket 超时 15 秒。

---

## 2. 快速启用 HTTPS API

### 2.1 生成 128 位 HMAC 密钥并启用服务

编辑 `/etc/zt-moon-monitor/config.json`，将 `http_api.enabled` 设为 `true`（按需修改 `port`，默认 `8443`）：

```json
"http_api": {
  "enabled": true,
  "host": "0.0.0.0",
  "port": 8443,
  "secret": "REPLACE_WITH_128_HEX_SECRET",
  "tls_cert": "/etc/zt-moon-monitor/tls/server.crt",
  "tls_key": "/etc/zt-moon-monitor/tls/server.key",
  "timestamp_window_sec": 60,
  "rate_limit_per_min": 60,
  "auth_log_path": "/var/log/zt-moon-api-auth.log",
  "trusted_proxies": []
}
```

生成超长随机密钥（执行后自行安全保存，勿提交到 Git）：

```bash
sudo zt-moon-guard api rotate    # 轮换 128 位 HMAC 密钥并自动热重载
sudo zt-moon-guard api on        # 持久化启用 API 服务（开启开机自启）
sudo zt-moon-guard api off       # 持久化停用 API 服务（关闭开机自启，不动 UFW）
sudo zt-moon-guard api status    # 查看运行状态、公网地址、TLS 证书与 Fail2ban 统计
sudo zt-moon-guard api url       # 仅输出纯净 API 根地址
sudo zt-moon-guard api reload    # 热重载 TLS 证书与配置
```

> 亦可由单聊管理员向企业微信智能机器人发送 `/api` 打开专属管理菜单（支持 `/api status`、`/api url`、`/api on`、`/api off`、`/api reload`、`/api rotate` 以及 `/api panel` 交互式按钮卡片）。

### 2.2 签发 TLS 证书（三选一）

1. **ACME + HTTP-01（支持纯公网 IP 与域名，推荐）**  
   需提前在云安全组与本机防火墙放行 `80/tcp`：
   ```bash
   # 纯公网 IP（Let's Encrypt shortlived profile，自动每 3 天续期）
   sudo zt-moon-tls acme-http 203.0.113.10

   # 域名（Let's Encrypt 标准 90 天证书）
   sudo zt-moon-tls acme-http moon-api.example.com
   ```
   安装完成后会自动注册 `cron` 续期任务，并在续期后执行 `systemctl reload-or-restart zt-moon-api.service` 热重载证书。

2. **ACME + DNS-01（仅域名，免开 `80/tcp`）**  
   ```bash
   sudo Ali_Key="YOUR_KEY" Ali_Secret="YOUR_SECRET" \
     zt-moon-tls acme-dns moon-api.example.com dns_ali
   ```

3. **自签 ECDSA P-256 证书（兜底，含 SAN）**  
   ```bash
   sudo zt-moon-tls self-signed 203.0.113.10
   ```
   调用方需使用 `--cacert /etc/zt-moon-monitor/tls/server.crt` 指定信任该证书。

### 2.3 启动服务与防火墙放行

```bash
sudo ufw allow 8443/tcp
sudo systemctl enable --now zt-moon-api.service
sudo systemctl reload-or-restart zt-moon-api.service
sudo zt-moon-guard status
```

---

## 3. HMAC-SHA256 签名规范

### 3.1 必填请求头

| 请求头 | 说明 |
| :--- | :--- |
| `X-ZT-Timestamp` | 当前 Unix 秒级时间戳（整数字符串，服务端默认允许 ±60 秒偏差） |
| `X-ZT-Nonce` | 一次性随机字符串，长度 16~128，仅允许 `[A-Za-z0-9_.-]`，服务端 120 秒内拒绝重复 |
| `X-ZT-Signature` | 小写十六进制 HMAC-SHA256 签名 |

### 3.2 待签名规范串（Canonical String）

将以下 5 段用单个换行符 `\n`（LF，末尾无换行）拼接：

```text
{METHOD}
{PATH_AND_QUERY}
{TIMESTAMP}
{NONCE}
{SHA256_HEX(RAW_BODY)}
```

- `METHOD`：大写 HTTP 方法，如 `GET`、`POST`、`PUT`、`DELETE`
- `PATH_AND_QUERY`：原始请求路径及查询串，如 `/api/v1/logs?lines=20`（无查询串时如 `/api/v1/status`）
- `TIMESTAMP`：与 `X-ZT-Timestamp` 请求头完全一致
- `NONCE`：与 `X-ZT-Nonce` 请求头完全一致
- `SHA256_HEX(RAW_BODY)`：请求体原始字节的 SHA-256 小写十六进制摘要（空请求体为 `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855`）

### 3.3 计算公式

```text
X-ZT-Signature = lower(hex(HMAC_SHA256(key=UTF8(secret), msg=UTF8(canonical_string))))
```

---

## 4. API 端点一览

所有端点均以 `/api/v1` 开头，响应统一为 `application/json; charset=utf-8`。

### 4.1 查询接口

#### `GET /api/v1/health`
健康检查（同样强制 HMAC 验签）。
```json
{
  "ok": true,
  "service": "zt-moon-api",
  "timestamp": 1798680000
}
```

#### `GET /api/v1/status`
获取完整结构化状态（不含任何密钥明文）。
```json
{
  "timestamp": 1798680000,
  "time_str": "2026-12-31 16:30:00",
  "hostname": "moon-server",
  "nft_table": "inet zt_moon_guard",
  "moon_port": 9993,
  "ban": {
    "enabled": true,
    "duration_hours": 24.0,
    "active_peer_window_sec": 300
  },
  "traffic_policy": {
    "rate_mb_per_sec_threshold": 5.0,
    "hourly_mb_threshold": 1024
  },
  "traffic_stats": {
    "total_in_bytes": 1048576,
    "total_out_bytes": 2097152,
    "total_in_mb": 1.0,
    "total_out_mb": 2.0,
    "last_rate_mb_per_sec": 0.002,
    "hourly_mb": 3.0
  },
  "channels": {
    "wecom_bot": { "configured": false },
    "wecom_aibot": { "configured": true, "connected": true, "chatid": "USERID", "chat_type": 1, "admin_users": ["USERID"] }
  },
  "http_api": { "enabled": true, "host": "0.0.0.0", "port": 8443, "secret_configured": true },
  "online_peers": [],
  "whitelist": [],
  "banned_ips": []
}
```

#### `GET /api/v1/whitelist`
返回白名单节点列表及在线状态。
```json
{
  "ok": true,
  "whitelist": [
    { "node_id": "0123456789", "note": "网络控制器", "online": true }
  ]
}
```

#### `GET /api/v1/banned`
返回当前封禁 IP 及剩余秒数。
```json
{
  "ok": true,
  "banned_ips": [
    { "ip": "203.0.113.99", "node_id": "deadbeef00", "banned_at": 1798679000, "expires_at": 1798765400, "remaining_sec": 85400 }
  ]
}
```

#### `GET /api/v1/logs?lines=15`
返回最近 N 行监控日志（`lines` 范围 `1~100`，默认 `15`）。
```json
{ "ok": true, "lines": ["[2026-12-31 16:30:00] ..."] }
```

#### `GET /api/v1/config/policy`
返回当前脱敏策略（仅含 `moon_port`、`ban`、`traffic`）。
```json
{
  "ok": true,
  "moon_port": 9993,
  "ban": { "enabled": true, "duration_hours": 24 },
  "traffic": { "rate_mb_per_sec_threshold": 5.0, "hourly_mb_threshold": 1024 }
}
```

### 4.2 管理与控制接口

#### `POST /api/v1/whitelist`
将节点加入白名单并自动解封其关联 IP。
- 请求体：`{"node_id": "abcdef0123", "note": "家里路由器"}`
- 响应：`{"ok": true, "message": "...", "node_id": "abcdef0123"}`

#### `DELETE /api/v1/whitelist/{node_id}`
从白名单移除 10 位十六进制 Node ID。

#### `DELETE /api/v1/banned/{ip}`
手动解封单个 IPv4/IPv6 地址（IPv6 需 URL 编码）。

#### `POST /api/v1/banned/clear`
清空全部当前封禁 IP。

#### `PUT /api/v1/policy/ban`
更新自动封禁开关或默认封禁时长（至少传一个字段）。
- 请求体：`{"enabled": true, "duration_hours": 48}`

#### `PUT /api/v1/policy/threshold`
更新流量异常告警阈值（至少传一个字段）。
- 请求体：`{"rate_mb_per_sec": 8.0, "hourly_mb": 2048}`

#### `POST /api/v1/actions/check`
立即触发一次 `zt-moon-guard check` 巡检。

#### `POST /api/v1/actions/test-notify`
触发测试推送。
- 请求体：`{"mode": "notify"}` 或 `{"mode": "card"}`（发送企业微信智能机器人演示交互卡片）

---

## 5. 错误码说明

| HTTP 状态码 | 响应体 | 说明 |
| :---: | :--- | :--- |
| `400` | `{"ok": false, "error": "..."}` | 参数校验失败或 JSON 非法 |
| `401` | `{"error": "unauthorized"}` | 鉴权失败（缺头、签名错、时间过期、Nonce 重放、密钥未配置；统一极简返回并记入 fail2ban 日志） |
| `404` | `{"ok": false, "error": "not_found"}` | 已通过验签但路径不存在 |
| `413` | `{"error": "payload_too_large"}` | 请求体超过 64 KB |
| `429` | `{"error": "too_many_requests"}` | 单 IP 超过每分钟限流并记入 fail2ban 日志 |
| `500` | `{"ok": false, "error": "..."}` | 服务端内部执行失败 |

---

## 6. 调用示例

### 6.1 使用仓库自带零依赖 CLI 客户端

```bash
export ZT_API_URL="https://203.0.113.10:8443"
export ZT_API_SECRET="你的128位HMAC密钥"

python3 scripts/api-client.py --path /api/v1/status
python3 scripts/api-client.py --method POST --path /api/v1/whitelist --data '{"node_id":"abcdef0123","note":"laptop"}'
python3 scripts/api-client.py --method DELETE --path /api/v1/banned/203.0.113.99
python3 scripts/api-client.py --method PUT --path /api/v1/policy/threshold --data '{"rate_mb_per_sec":8,"hourly_mb":2048}'
```

### 6.2 Python（标准库）

```python
import hashlib, hmac, json, secrets, time, urllib.request

BASE_URL = "https://203.0.113.10:8443"
SECRET = "YOUR_128_HEX_SECRET"

def call_api(method: str, path: str, payload: dict | None = None):
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8") if payload is not None else b""
    ts = str(int(time.time()))
    nonce = secrets.token_hex(16)
    body_hash = hashlib.sha256(body).hexdigest()
    canonical = f"{method.upper()}\n{path}\n{ts}\n{nonce}\n{body_hash}"
    sig = hmac.new(SECRET.encode(), canonical.encode(), hashlib.sha256).hexdigest()

    headers = {
        "X-ZT-Timestamp": ts,
        "X-ZT-Nonce": nonce,
        "X-ZT-Signature": sig,
    }
    if body:
        headers["Content-Type"] = "application/json; charset=utf-8"

    req = urllib.request.Request(f"{BASE_URL}{path}", data=body or None, headers=headers, method=method.upper())
    with urllib.request.urlopen(req, timeout=15) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))

print(call_api("GET", "/api/v1/health"))
```

### 6.3 Bash（`curl` + `openssl`）

```bash
BASE_URL="https://203.0.113.10:8443"
SECRET="YOUR_128_HEX_SECRET"
METHOD="GET"
PATH_Q="/api/v1/status"
BODY=""
TS="$(date +%s)"
NONCE="$(openssl rand -hex 16)"
BODY_HASH="$(printf '%s' "$BODY" | openssl dgst -sha256 -r | awk '{print $1}')"
CANONICAL="$(printf '%s\n%s\n%s\n%s\n%s' "$METHOD" "$PATH_Q" "$TS" "$NONCE" "$BODY_HASH")"
SIG="$(printf '%s' "$CANONICAL" | openssl dgst -sha256 -hmac "$SECRET" -r | awk '{print $1}')"

curl -sS -X "$METHOD" "${BASE_URL}${PATH_Q}" \
  -H "X-ZT-Timestamp: ${TS}" \
  -H "X-ZT-Nonce: ${NONCE}" \
  -H "X-ZT-Signature: ${SIG}"
```

### 6.4 Node.js（内置 `crypto` + `fetch`）

```javascript
import crypto from "node:crypto";

const BASE_URL = "https://203.0.113.10:8443";
const SECRET = "YOUR_128_HEX_SECRET";

async function callApi(method, pathAndQuery, payload) {
  const body = payload !== undefined ? Buffer.from(JSON.stringify(payload), "utf8") : Buffer.alloc(0);
  const ts = Math.floor(Date.now() / 1000).toString();
  const nonce = crypto.randomBytes(16).toString("hex");
  const bodyHash = crypto.createHash("sha256").update(body).digest("hex");
  const canonical = `${method.toUpperCase()}\n${pathAndQuery}\n${ts}\n${nonce}\n${bodyHash}`;
  const sig = crypto.createHmac("sha256", SECRET).update(canonical, "utf8").digest("hex");

  const headers = {
    "X-ZT-Timestamp": ts,
    "X-ZT-Nonce": nonce,
    "X-ZT-Signature": sig,
  };
  if (body.length > 0) headers["Content-Type"] = "application/json; charset=utf-8";

  const res = await fetch(`${BASE_URL}${pathAndQuery}`, {
    method,
    headers,
    body: body.length > 0 ? body : undefined,
  });
  return { status: res.status, data: await res.json() };
}

console.log(await callApi("GET", "/api/v1/health"));
```

---

## 7. Fail2ban 联动与运维排错

- **配置文件**：
  - 过滤规则：`/etc/fail2ban/filter.d/zt-moon-api.conf`
  - 监狱规则：`/etc/fail2ban/jail.d/zt-moon-api.local`（使用自定义 API 端口时请同步修改 `port = <API端口>`）
- **默认策略**：`10m` 内累计 `5` 次 `AUTH_FAIL` 即通过 `nftables-multiport` 封禁该 IP 对 API 端口的 TCP 访问 `24h`，开启 `bantime.increment = true`（递增因子 2，上限 30 天）。
- **常用命令**：
  ```bash
  sudo fail2ban-client status zt-moon-api
  sudo fail2ban-client set zt-moon-api unbanip 203.0.113.99
  sudo fail2ban-regex /var/log/zt-moon-api-auth.log /etc/fail2ban/filter.d/zt-moon-api.conf
  sudo tail -f /var/log/zt-moon-api-auth.log
  sudo systemctl reload zt-moon-api.service   # SIGHUP 热重载 TLS 证书与配置
  ```
- **反向代理部署提醒**：如果未来改用 Nginx/Caddy 反代，请将 `http_api.host` 改为 `"127.0.0.1"` 并将代理 IP 加入 `trusted_proxies`，否则限流与 fail2ban 会误把代理 IP 当作客户端 IP。
