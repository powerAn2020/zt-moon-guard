# zt-moon-guard

基于 **原生 `nftables`** 与 **企业微信智能机器人长连接** 的 ZeroTier Moon 防蹭带宽监控、陌生节点自动封禁与远程运维工具。

## 背景与痛点

ZeroTier 的自建 Moon 节点默认**没有客户端鉴权机制**：任何知道你的 Moon ID 与公网 IP/端口的第三方节点，都可以将其加入为中继节点并消耗你的服务器公网带宽（注：ZeroTier 业务流量本身端到端加密，蹭中继不会泄露或暴露你的私有内网）。

`zt-moon-guard` 通过周期性巡检 `zerotier-cli peers` 与内核态 `nftables` 计数，为你提供轻量、零入侵的防护与告警闭环。

## 核心特性

- **原生 `nftables` 隔离规则**：创建独立表 `inet zt_moon_guard`（优先级 `filter - 10`，默认策略 `accept`），仅作用于配置的 Moon UDP 端口，不污染 UFW/iptables，也不影响 SSH 等业务端口。
- **内核级自动到期解封**：使用 `nftables` 带 `timeout` 属性的 `banned_v4` / `banned_v6` 集合，默认封禁 24 小时后由内核自动解封；重启后巡检任务自动恢复未过期封禁。
- **零开销流量监控**：通过原生命名计数器 `moon_in` / `moon_out` 统计入站/出站字节数，支持按**瞬时速率（MB/s）**与**近 1 小时累计流量（MB）**双阈值告警。
- **陌生节点识别与防误封保护**：
  - 自动放行所有 `PLANET`、`MOON` 与白名单 `LEAF` 节点；
  - 若陌生节点与白名单设备共用同一公网出口 IP，仅告警、跳过封禁，避免误封家庭/办公宽带；
  - 支持 `flock` 互斥锁，避免手动命令与 `systemd timer` 并发冲突。
- **双通道企业微信通知**：
  - **通道 1（可选）**：传统群机器人 Webhook（`wecom_bot`）；
  - **通道 2（推荐）**：企业微信《智能机器人长连接》WebSocket 协议（`wecom_aibot`，`wss://openws.work.weixin.qq.com`，支持 30 秒心跳保活、断线退避重连与主动推送）。
- **交互式告警卡片**：检测到陌生节点时推送 `button_interaction` 模板卡片，支持一键点击 **[加白并解封]** / **[仅解封IP]** / **[保持封禁]**（若卡片接口异常则自动降级为 Markdown 消息）。
- **严格管理员鉴权**：机器人远程运维指令与卡片按钮回调均**仅限单聊**且仅允许 `admin_users` 白名单中的企业微信 `userid` 操作；所有指令严格要求以 `/` 开头，减少误触发。
- **安全 HTTPS REST API（可选）**：内置 TLS 1.2+ 与 `SIGHUP` 证书热重载，支持 `acme.sh` 自动签发 Let's Encrypt 纯 IP/域名证书，采用 **128 位超长密钥 + HMAC-SHA256 + 时间戳 + Nonce 防重放**、零指纹全鉴权及 **`fail2ban`（`nftables` 后端）** 防爆破联动。

## 环境要求

- Linux（推荐 Debian / Ubuntu 等启用 `systemd` 的发行版）
- `nftables`（`nft` 命令可用）
- `ZeroTier One`（`zerotier-cli` 可用）
- `Python 3.10+`
- `python3-websockets`（使用 `scripts/install.sh` 在 Debian/Ubuntu 上会自动安装）

## 目录结构

```text
zt-moon-guard/
├── bin/
│   ├── zt-moon-guard          # 监控、nftables 控制与 CLI 主程序
│   ├── zt-moon-aibot          # 企业微信智能机器人 WebSocket 长连接守护进程
│   └── zt-moon-api            # 内置 HTTPS REST API 服务（HMAC 防重放 + 证书热重载）
├── config/
│   └── config.example.json    # 脱敏配置模板
├── docs/
│   ├── API.md                 # 完整 API 文档、签名规范与多语言示例
│   └── openapi.yaml           # OpenAPI 3.0.3 规范
├── fail2ban/
│   ├── filter.d/zt-moon-api.conf
│   └── jail.d/zt-moon-api.local
├── scripts/
│   ├── install.sh             # 一键安装脚本
│   ├── uninstall.sh           # 一键卸载脚本（支持 --purge）
│   ├── setup-tls.sh           # ACME 自动签发 / 自签证书脚本
│   └── api-client.py          # 零依赖 HMAC 签名测试客户端
├── systemd/
│   ├── zt-moon-guard.service  # 单次巡检服务单元
│   ├── zt-moon-guard.timer    # 每 60 秒触发一次巡检
│   ├── zt-moon-aibot.service  # 智能机器人长连接常驻服务
│   └── zt-moon-api.service    # HTTPS REST API 常驻服务（支持 reload）
├── .gitignore
├── LICENSE
└── README.md
```

## 快速安装

### 方式一：GitHub 一键安装（推荐）

```bash
curl -fsSL https://raw.githubusercontent.com/powerAn2020/zt-moon-guard/main/scripts/install.sh | sudo bash
```

若服务器无法直连 GitHub，可通过 `GH_PROXY` 指定镜像加速前缀（可选，也可通过 `ZT_BRANCH` 指定分支，默认 `main`）：

```bash
curl -fsSL <你的镜像前缀>/https://raw.githubusercontent.com/powerAn2020/zt-moon-guard/main/scripts/install.sh | sudo GH_PROXY="<你的镜像前缀>/" bash
```

### 方式二：Git 克隆安装

```bash
git clone https://github.com/powerAn2020/zt-moon-guard.git
cd zt-moon-guard
sudo bash scripts/install.sh
```

安装脚本会自动完成：
1. 校验 `nft`、`zerotier-cli`、`python3`、`systemctl` 依赖，并按需安装 `python3-websockets`；
2. 安装主程序至 `/usr/local/bin/zt-moon-guard` 和 `/usr/local/bin/zt-moon-aibot`；
3. 安装并启用 `zt-moon-guard.timer` 与 `zt-moon-aibot.service`；
4. 若 `/etc/zt-moon-monitor/config.json` 不存在，从模板复制并设置权限 `600`（已存在则保留不覆盖）。

### 手动部署（可选）

```bash
sudo apt-get install -y python3-websockets
sudo install -m 0755 bin/zt-moon-guard bin/zt-moon-aibot /usr/local/bin/
sudo install -m 0644 systemd/*.service systemd/*.timer /etc/systemd/system/
sudo install -d -m 0700 /etc/zt-moon-monitor /var/lib/zt-moon-monitor
sudo install -m 0600 config/config.example.json /etc/zt-moon-monitor/config.json
sudo systemctl daemon-reload
sudo systemctl enable --now zt-moon-guard.timer zt-moon-aibot.service
```

## 配置文件说明

配置文件路径：`/etc/zt-moon-monitor/config.json`（请保持权限 `600`）。

```json
{
  "moon_port": 9993,
  "wecom_bot": {
    "key": "REPLACE_WITH_YOUR_WEBHOOK_KEY",
    "url_template": "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key={key}"
  },
  "wecom_aibot": {
    "enabled": true,
    "ws_url": "wss://openws.work.weixin.qq.com",
    "bot_id": "REPLACE_WITH_YOUR_BOT_ID",
    "secret": "REPLACE_WITH_YOUR_BOT_SECRET",
    "chatid": "",
    "chat_type": 1,
    "admin_users": [],
    "auto_bind_first_chat": true,
    "heartbeat_sec": 30
  },
  "allowed_nodes": {
    "0123456789": "ZeroTier 网络控制器（网络ID前10位）",
    "abcdef0123": "示例设备-笔记本"
  },
  "ban": {
    "enabled": true,
    "duration_hours": 24,
    "active_peer_window_sec": 300,
    "alert_cooldown_sec": 1800
  },
  "traffic": {
    "rate_mb_per_sec_threshold": 5.0,
    "hourly_mb_threshold": 1024,
    "alert_cooldown_sec": 1800
  }
}
```

| 配置项 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `moon_port` | `9993` | ZeroTier Moon 实际监听的 UDP 端口（须与 `local.conf` 的 `primaryPort` 一致） |
| `wecom_bot.key` | 占位符 | 群机器人 Webhook 的 `key` 参数（或直接填入完整 Webhook URL）；留空/占位符则不启用 |
| `wecom_aibot.enabled` | `true` | 是否启用智能机器人长连接通道 |
| `wecom_aibot.ws_url` | `wss://openws.work.weixin.qq.com` | 企业微信智能机器人 WebSocket 官方接入地址 |
| `wecom_aibot.bot_id` | 占位符 | 智能机器人后台获取的 BotID |
| `wecom_aibot.secret` | 占位符 | 长连接模式专用 Secret |
| `wecom_aibot.chatid` | `""` | 主动推送目标会话 ID（单聊填用户 `userid`）；首次单聊发送 `/bind` 可自动写入 |
| `wecom_aibot.chat_type` | `1` | `1` = 单聊，`2` = 群聊（为满足管理员单聊鉴权策略，建议保持 `1`） |
| `wecom_aibot.admin_users` | `[]` | 允许执行指令和点击卡片按钮的企业微信 `userid` 列表（首次 `/bind` 自动追加） |
| `wecom_aibot.heartbeat_sec` | `30` | 长连接 JSON `ping` 心跳间隔（秒） |
| `allowed_nodes` | 示例对象 | 自有设备白名单映射：`10位NodeID: 备注`。建议将私有网络控制器的 10 位 ID（即 16 位 Network ID 前 10 位）加入白名单 |
| `ban.enabled` | `true` | 是否自动封禁陌生节点来源公网 IP |
| `ban.duration_hours` | `24` | 临时封禁时长（小时），到期由 `nftables` 自动解封 |
| `ban.active_peer_window_sec` | `300` | 判定节点“活跃”的最近收包时间窗口（秒） |
| `ban.alert_cooldown_sec` | `1800` | 同一陌生节点重复告警冷却时间（秒） |
| `traffic.rate_mb_per_sec_threshold` | `5.0` | 单周期平均总速率告警阈值（MB/s，入站+出站） |
| `traffic.hourly_mb_threshold` | `1024` | 近 1 小时累计总流量告警阈值（MB） |
| `traffic.alert_cooldown_sec` | `1800` | 流量异常告警冷却时间（秒） |

> 安全提醒：切勿将真实 `/etc/zt-moon-monitor/config.json`、`bot_id`、`secret` 或 Webhook `key` 提交到版本控制仓库。

## 企业微信接入指引

### 方式一：智能机器人长连接（推荐）

参考企业微信官方文档：[智能机器人长连接](https://developer.work.weixin.qq.com/document/path/101463)。

1. 在企业微信管理后台创建智能机器人，开启 **API 模式 → 长连接**，记录生成的 **BotID** 与 **Secret**。
2. 编辑 `/etc/zt-moon-monitor/config.json`，填写 `wecom_aibot.bot_id` 与 `wecom_aibot.secret`。
3. 重启守护进程并确认长连接上线：
   ```bash
   sudo systemctl restart zt-moon-aibot.service
   sudo zt-moon-guard status
   ```
   看到 `通知通道 2 [wecom_aibot 长连接]: 已配置 | 长连接在线` 即成功建连。
4. **绑定接收会话与管理员**：在企业微信**单聊**窗口向机器人发送 `/bind`，机器人会回复确认并将你的 `userid` 写入 `chatid` 与 `admin_users`（协议要求用户先向机器人发过消息，后续才能主动推送）。
5. 发送 `/help` 查看完整指令菜单，发送 `/test card` 测试按钮交互卡片（演示卡片不会改动真实白名单或防火墙）。

> 注意：企业微信同一机器人同一时间仅允许保持 **1 条** 有效长连接，新连接会将旧连接踢下线。

### 方式二：群机器人 Webhook（可选）

1. 在企业微信内部群添加“消息推送”（原群机器人），复制 Webhook URL 中的 `key=` 值。
2. 填入 `/etc/zt-moon-monitor/config.json` 的 `wecom_bot.key`。
3. 执行测试推送：
   ```bash
   sudo zt-moon-guard test-notify
   ```

若同时配置两种通道，告警会并行推送至两个通道。

## 企业微信机器人指令大全

仅限**单聊**且发送者在 `admin_users` 列表内，所有指令严格要求以 `/` 开头：

| 分类 | 指令 | 说明 |
| :--- | :--- | :--- |
| 帮助 | `/help` | 输出完整指令帮助菜单 |
| 查询 | `/status` | 查看运行状态、流量阈值、在线节点、白名单与封禁情况 |
| 查询 | `/list` | 查看完整白名单节点 |
| 查询 | `/banned` | 查看当前已封禁 IP 及剩余解封时间 |
| 查询 | `/log [N]` | 查看最近 N 条日志（默认 15，最大 50） |
| 管理 | `/allow <node_id> [备注]` | 加入白名单并自动解封其关联 IP |
| 管理 | `/revoke <node_id>` | 从白名单移除节点 |
| 管理 | `/unban <ip\|all>` | 手动解封指定 IP 或清空全部封禁 |
| 控制 | `/ban [on\|off]` | 查看或开关陌生节点自动封禁 |
| 控制 | `/threshold [速率MB/s] [小时MB]` | 查看或调整流量告警阈值（例：`/threshold 8 2048`） |
| 绑定 | `/bind` | 将当前单聊绑定为告警接收会话 |
| 测试 | `/test` / `/test card` | 发送测试通知；加 `card` 发送按钮交互测试卡片 |
| **API** | `/api` / `/api help` | 打开 HTTP API 专属管理菜单 |
| **API** | `/api status` / `/api url` | 查看 API 状态、公网地址、TLS 证书与 Fail2ban 统计；`/api url` 输出纯净地址 |
| **API** | `/api on` / `/api off` / `/api reload` | 持久化启用/停用 API（联动 `systemd` 自启）或热重载 TLS 证书 |
| **API** | `/api rotate` | 轮换 128 位 HMAC 密钥并自动热重载（纯净代码块一键复制，请及时删除聊天记录） |
| **API** | `/api panel` | 弹出 API 交互控制卡片（下拉选择启用/停用/重载证书/刷新状态） |

### 陌生节点告警交互卡片

检测到陌生节点接入时，机器人会推送包含下拉选择器与单个全宽确认按钮的 `button_interaction` 卡片，避免窄屏按钮文案被截断；选择后点击 **[确认处置]**，5 秒内实时更新卡片处置结果：

- **加白并解封**：将该 Node ID 写入 `allowed_nodes` 并立即从 `nftables` 解封对应 IP；
- **仅解封IP**：仅当该节点只关联单个公网 IP 时显示，临时放行但不加白；
- **保持封禁**：确认维持现有封禁状态。

## 服务器 CLI 运维命令

```bash
zt-moon-guard status                         # 查看运行状态、在线节点、白名单、封禁与流量
zt-moon-guard list                           # 查看完整白名单
zt-moon-guard banned                         # 查看当前封禁 IP 及剩余时间
zt-moon-guard log [N]                        # 查看最近 N 条日志
zt-moon-guard allow <10位NodeID> [备注]       # 添加白名单并自动解封关联 IP
zt-moon-guard revoke <10位NodeID>            # 移除白名单
zt-moon-guard unban <IP|all>                 # 手动解封指定 IP 或全部
zt-moon-guard ban [on|off]                   # 查看或开关自动封禁
zt-moon-guard threshold [速率] [小时MB]       # 查看或修改流量阈值
zt-moon-guard api {status|url|on|off|reload|rotate}  # HTTP API 启停、地址、证书与密钥管理
zt-moon-guard test-notify                    # 测试全部已配置通知通道
zt-moon-guard test-card                      # 发送智能机器人演示交互卡片
```

常用排错命令：

```bash
nft list table inet zt_moon_guard            # 查看 nftables 规则、封禁集合与流量计数
systemctl status zt-moon-guard.timer zt-moon-aibot.service
tail -f /var/log/zt-moon-monitor.log
```

## HTTPS REST API 与 Fail2ban 联动

本项目提供独立的安全 HTTPS REST API（`bin/zt-moon-api`），方便外部监控或自动化平台集成：

- **128 位随机 Secret + HMAC-SHA256 + ±60s 时间戳 + Nonce 防重放**；
- **零指纹全鉴权**：所有路径（含 `/api/v1/health` 与未知探测路径）一律先验签，失败统一返回极简 `401` 并写入 `/var/log/zt-moon-api-auth.log`；
- **Fail2ban**：默认 `10m` 内失败 `5` 次即通过 `nftables` 封禁 API TCP 端口 `24h`（惯犯递增至 `30d`）；
- **ACME 自动证书**：`zt-moon-tls acme-http <公网IP或域名>` 支持 Let's Encrypt 纯 IP `shortlived` 与域名自动签发/续期，通过 `SIGHUP` 无中断热重载证书。

完整说明、签名算法、OpenAPI 3.0 规范与多语言调用示例请查阅：[docs/API.md](./docs/API.md) 与 [docs/openapi.yaml](./docs/openapi.yaml)。

## 卸载

```bash
# 仅卸载程序、服务与 nftables 规则（保留配置与日志）
sudo bash scripts/uninstall.sh

# 彻底卸载并删除 /etc/zt-moon-monitor、/var/lib/zt-moon-monitor 与日志
sudo bash scripts/uninstall.sh --purge
```

## 附录：ZeroTier 自建 Moon 常见问题避坑

1. **云安全组仅放行了自定义端口，但 Moon 无法与官方 PLANET 正常通信**  
   ZeroTier 默认会额外绑定随机的次端口（`secondaryPort`）用于对外通信。在 Moon 服务器的 `/var/lib/zerotier-one/local.conf` 中显式关闭次端口即可收敛到单一端口：
   ```json
   {
     "settings": {
       "primaryPort": 9993,
       "allowSecondaryPort": false,
       "portMappingEnabled": false
     }
   }
   ```
   （如使用自定义端口，请将 `9993` 改为对应端口，并同步修改 `config.json` 的 `moon_port`。）

2. **客户端加入 Moon 后，本机显示 `ONLINE` 但官网控制面板显示离线、约 30 分钟后设备失联**  
   如果客户端优先将发往官方网络控制器的证书续期请求转发给低延迟 Moon，而 Moon 自身未与控制器建立直连，二次中继包（`hops=1`）可能无法送达官方控制器，导致客户端成员证书（COM，默认 30 分钟有效期）过期。  
   **解决办法**：在 Moon 服务器上执行 `zerotier-cli join <你的16位网络ID>`，并在官方控制台**保持该 Moon 节点未授权（不勾选 Auth）**——这样它既不获取任何内网 IP 和路由（零内网暴露风险），又能以 `hops=0` 与官方控制器维持直连，帮客户端顺畅转发续期包。

## License

[MIT](./LICENSE)
