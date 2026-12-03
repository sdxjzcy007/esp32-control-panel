# ESP32-CAM MQTT 远程控制版

**控制走 MQTT，视频走局域网/Tailscale** —— ESP32 主动外连 EMQX，无需公网 IP、端口映射或常开设备。

配套文件：
- `ESP32CAM_LED_Stream_MQTT.ino` —— 固件（Fast v1 视频优化 + MQTT 控制）
- `mqtt_control.html` —— 公网控制网页（单文件，可托管到任意静态空间）

原 `ESP32CAM_LED_Stream/`(v9)、`ESP32CAM_LED_Stream_Fast/`、`ESP32CAM_LED_Stream_Tailscale/` 均**原样保留**。

---

## 0. 架构与分工

```
手机(4G/5G) ──WSS──> EMQX Broker <──TCP 1883── ESP32-CAM(家里 WiFi)
   发布 led/set        转发指令          订阅 led/set → 点亮 LED
   订阅 led/state  <─── 转发状态 ──── 发布 led/state / online(LWT)

视频：手机 ──(局域网 WiFi / Tailscale)──> ESP32-CAM 的 WebSocket 推流
```

- **MQTT 只传控制指令和状态**：JSON 消息几十字节，流量可忽略。
- **视频仍走原方案**：家里 WiFi 用 Fast 版局域网网页；远程看画面用 Tailscale v2。
- ESP32 只做**外连**（主动连接 broker），不需要被公网访问 → 不需要公网 IP / 端口映射 / 常开设备。
- 家里路由器只需能上网即可；即使没有固定 IP 也没关系。

---

## 1. 准备 EMQX 账户

### 1.1 公共 broker（快速验证，不建议长期使用）

EMQX 提供免费公共 broker：

| 用途 | 地址 |
|---|---|
| ESP32 用（TCP） | `broker.emqx.io:1883`，用户名 `emqx` / 密码 `public` |
| 手机网页用（WSS） | `wss://broker.emqx.io:8084/mqtt` |

⚠️ **公共 broker 上所有 topic 对所有人可见**——任何人只要是订阅了同样的 topic 就能控制你的 LED，甚至发假状态。请仅用于功能验证，正式使用务必换成自己的 EMQX 账户和随机 topic 前缀。

### 1.2 自己的 EMQX（推荐）

- **EMQX Cloud Serverless**：免费额度每月 100 万会话分钟，注册即有独立域名，自带账号密码与 ACL。
- **自建 EMQX / Mosquitto**：局域网或云主机均可，注意开放 1883（TCP）和 8084（WSS，EMQX 默认路径 `/mqtt`）。

记下 4 项信息： Broker 域名、TCP 端口、用户名、密码。

---

## 2. 固件配置与烧录

打开 `ESP32CAM_LED_Stream_MQTT.ino`，修改**用户可修改区**：

```cpp
const char* WIFI_SSID     = "你的2.4G WiFi";
const char* WIFI_PASSWORD = "你的WiFi密码";

const char* MQTT_HOST     = "broker.emqx.io";   // 换成你的 broker 域名（不带 mqtt://）
const int   MQTT_PORT     = 1883;               // TCP 1883；TLS 8883 见第 6 节
const char* MQTT_USER     = "emqx";             // 你的用户名；匿名认证填 ""
const char* MQTT_PASS     = "public";           // 你的密码
const char* MQTT_DEVICE_ID = "cam01";           // 多台设备必须不同
const char* MQTT_TOPIC_PREFIX = "esp32cam/cam01"; // 建议含随机串，如 esp32cam/x7k2_cam01
```

**烧录设置**（与 v9/Fast 相同）：
- 开发板：`AI Thinker ESP32-CAM`
- Partition：`Huge APP (3MB No OTA)`（Core 4.x 显示 `Huge APP (3MB No OTA/1MB SPIFFS)`）
- Upload Speed：115200
- PSRAM：Core 2.x/3.x 手动选 Enabled/OPI；Core 4.x 自动检测，无需设置
- 按住 IO0 进入下载模式

烧录后串口应出现：

```
=== ESP32-CAM MQTT Control v1 (2026-12-02) ===
[BOOT] MQTT control ON / Fast video QVGA/q16 / 70ms / LWT online
[WiFi] Connected. LAN: http://192.168.x.x
[OK] Camera init succeeded: QVGA/2buf/PSRAM (q=16)
[MQTT] broker=xxx:1883 user=xxx device=cam01
[MQTT] sub=esp32cam/cam01/led/set pub=esp32cam/cam01/led/state online=esp32cam/cam01/online
[MQTT] connected as esp32cam-cam01-xxxx, subscribed esp32cam/cam01/led/set
```

**编译结果实测**：Flash 1,163,710 B (36%)，全局变量 64,192 B (19%)。

---

## 3. Topic 设计

前缀 = `MQTT_TOPIC_PREFIX`（记为 `<P>`），建议每台设备唯一且带随机串。

| Topic | 方向 | QoS / retain | 载荷示例 |
|---|---|---|---|
| `<P>/led/set` | 手机 → ESP32 | QoS 1 | `{"ch":1,"on":true,"ms":1000}` |
| `<P>/led/state` | ESP32 → 手机 | QoS 1 / **retain** | `{"ch":1,"on":true,"remaining_ms":1000}` |
| `<P>/online` | ESP32 → 手机 | QoS 1 / **retain** + LWT | `online` / `offline` |

- **LWT（遗嘱消息）**：ESP32 在连接时向 broker 注册遗嘱 `offline`。若设备断电/断网，broker 自动发布 `offline` 到 `<P>/online`，手机**立刻显示设备离线**，不用等心跳超时。
- **retain 状态**：手机晚上线也能立刻看到最后一次 LED 状态和设备在线状态。
- 指令中 `on:true` 点亮 1 秒（`ms` 目前仅作扩展位，时长由固件 `LED_ON_MS` 决定）；`on:false` 立即熄灭。
- LED 到期自动熄灭时，固件也会发布 `on:false`，手机按钮状态自动复位。

---

## 4. 公网控制网页

### 4.1 托管

`mqtt_control.html` 是**纯静态单文件**，可放到任意支持 HTTPS 的静态托管：

- GitHub Pages / Gitee Pages
- Vercel / Netlify / Cloudflare Pages
- 自己的云主机 Nginx
- WorkBuddy「发布为应用」直接发布

#### 一键部署到 GitHub Pages（已附脚本）

目录内提供两个脚本，只需 Git（**不需要** GitHub CLI）：

- `deploy_gh_pages.ps1` —— Windows PowerShell
- `deploy_gh_pages.sh` —— Git Bash / macOS / Linux

步骤：

1. 到 https://github.com/new 创建一个**空仓库**（不要勾 README / .gitignore / License，否则推送会被拒绝）。
2. 在本目录执行（`<用户名>` / `<仓库名>` 换成你自己的）：
   ```powershell
   # Windows PowerShell
   .\deploy_gh_pages.ps1 -RepoUrl https://github.com/<用户名>/<仓库名>.git
   ```
   ```bash
   # Git Bash / macOS / Linux
   bash deploy_gh_pages.sh https://github.com/<用户名>/<仓库名>.git
   ```
3. 脚本会新建 `gh-pages-site/` 子目录（内含 `index.html` 和 `.nojekyll`）、提交并推送。重复运行只会更新页面，不会重复建仓。
4. 到仓库 `Settings → Pages → Source` 选 **Deploy from a branch**，Branch 选 `main`、Folder 选 `/ (root)`，Save。
5. 等 1~2 分钟，打开 `https://<用户名>.github.io/<仓库名>/`。

> 推送时若要求凭据：用 GitHub **Personal Access Token**（勾 `repo` 权限）当密码，或把 remote 改成 SSH 地址。
> 网页本身不含账号密码（只在浏览器 localStorage），所以仓库用 Public 没有问题。

> 必须 **HTTPS**：浏览器只允许 HTTPS 页面发起 `wss://` 连接；HTTP 页面会被拦截。

### 4.2 使用

1. 手机 4G/5G 打开网页。
2. 点「MQTT 连接设置」→ 展开，填写：
   - **Broker WSS 地址**：改成你自己的 EMQX，例如 `wss://zaa1ee01.ala.cn-hangzhou.emqxsl.cn:8084/mqtt`。默认 `wss://broker.emqx.io:8084/mqtt` 是公共测试 broker，和你的 ESP32 不在同一个服务器，会显示「设备离线」。WSS 地址在 EMQX 控制台「部署概览」页，端口 8084，路径 `/mqtt`。
   - 用户名 / 密码：与固件 `MQTT_USER` / `MQTT_PASS` 相同（EMQX「访问控制 → 客户端认证」里那组）
   - Topic 前缀：**必须与固件 `MQTT_TOPIC_PREFIX` 完全一致**（当前是 `esp32cam/cam01`）
3. 点「保存并重连」。配置只存在本机浏览器 `localStorage`。
4. 顶部显示「设备在线」后，三个按钮即可控制 LED。

> 已修复：早期版本的「展开」「事件日志」「保存并重连」按钮点了没反应（函数定义在 IIFE 内、HTML onclick 访问不到）。当前版本已挂到 `window`。若线上页面仍点不开，说明部署的是旧文件，重新运行部署脚本即可。

网页显示两级状态：
- **MQTT 已连接**：手机与 broker 的链路正常
- **设备在线**：ESP32 与 broker 的链路正常（LWT）

### 4.3 安全提醒

- 网页的账号密码保存在**使用者本机浏览器**，不会上传到网页托管服务器。
- 但任何拿到网址的人都能在自己浏览器里填账号密码连接。若需限制访问：
  - 给 EMQX 账户配置 **ACL**，只允许该账户发布 `<P>/led/set`、订阅 `<P>/led/state` 和 `<P>/online`；
  - 在托管侧加访问密码（如 Cloudflare Access / Nginx Basic Auth）。
- Topic 前缀里加一段随机串（如 `esp32cam/k9m3_cam01`），可大幅降低被扫描到的概率。

### 4.4 烧录前验证账号（避免反复烧录）

目录里的 `verify_mqtt.py` 会自动读取固件中的 `MQTT_HOST` / `MQTT_USER` / `MQTT_PASS`，从电脑直连 broker 验证凭据：

```bash
python -m pip install paho-mqtt
python verify_mqtt.py
```

输出 `CONNACK rc=0` 才能烧录；`rc=4/5` 说明 EMQX 拒绝登录，先去控制台核对：

1. 进入部署 → 左侧菜单 **访问控制 → 客户端认证**（不是概览页的「部署 API Key」，那是 HTTP 管理 API 的 App ID/Secret，不能用于 MQTT 登录）。点「添加」新建一组用户名/密码，或选中已有用户重置密码。
2. 密码不显示明文时，直接**重置密码**再复制过来。
3. 确认该用户未被禁用，且有连接权限（不是只允许发布/订阅的受限账号）。
4. 改完固件顶部的 `MQTT_USER` / `MQTT_PASS`，再次运行验证脚本直到 `rc=0`。

手机网页里的账号是浏览器本地填写的，也要用同一组凭据。

---

## 5. 常见问题

| 现象 | 原因 | 处理 |
|---|---|---|
| 网页显示「设备离线」但 MQTT 已连接 | ESP32 没连上 broker，或 topic 前缀不一致 | 看串口 `[MQTT]` 行；核对固件与网页的 topic 前缀 |
| 串口 `connect failed rc=5` | **EMQX 拒绝登录**：用户名/密码错误，或用户被禁用/无连接权限。此时 DNS/TLS/证书已全部通过，日志里的 `tls=48(...)` 是上次失败的残留错误码，可忽略 | 按 4.4 节用 `verify_mqtt.py` 从电脑验证凭据；去 EMQX 控制台确认真正的登录用户名（中文姓名可能只是备注）并重置密码；topic 前缀与 ACL 不影响 CONNECT，不是这里的原因 |
| 串口 `connect failed rc=-4` | **端口与加密方式不匹配**：用明文客户端连了 TLS 端口（8883），broker 等 TLS 握手却收到明文 MQTT 包 | EMQX Serverless 只能用 8883+TLS；确认固件已包含 `WiFiClientSecure` 和 `ca_cert.h`（当前版本已修好）；不要改成 TCP 1883 |
| 串口 `connect failed rc=-2`（TLS 版最常见） | **系统时间未同步 / DNS 不通 / CA 证书格式错**。看新日志的 `tls=` 和 `dns=` 三者区分：`tls=0() dns=FAIL`=DNS；`tls=-8576`=证书格式；`tls=-29312`=证书校验失败（时间/域名/CA 不匹配） | 当前固件已包含 NTP 校时、编译日期兜底、固定公共 DNS 和完整 PEM 格式 `ca_cert.h`；按第 6.1～6.3 节核对 |
| 串口 `rc=-2 tls=-8576(...CRT/CRL/CSR format is invalid)` | `ca_cert.h` 只有裸 Base64，缺 PEM 首尾标记，被当 DER 解析 | 用第 6 节的脚本重新生成，保留 `-----BEGIN/END CERTIFICATE-----` 且每行以 `\n` 结尾（当前已修好） |
| 串口 `connect failed rc=-3` | 连接被断开 | 多为网络抖动或 broker 主动断开，自动重试即可 |
| 按钮点了没反应 | ①设备离线 ②topic 不一致 ③ACL 拦截 | 看设备在线状态与串口 `[MQTT] LEDx ON` 日志 |
| 手机网页连不上 WSS | 页面不是 HTTPS，或 broker 未开 WSS | 换 HTTPS 托管；EMQX WSS 端口 8084，路径 `/mqtt` |
| LED 状态不同步 | retain 消息残留旧的在线状态 | 清掉 retain：用 MQTTX 向 `<P>/led/state` 发布空 retain 消息 |
| 摄像头初始化失败 | 与 MQTT 无关 | 见原版 README 第 5 节；本固件已含 `memset` 修复 |
| `assert failed: xQueueGenericSendFromISR queue.c:1180 (pxQueue)` + `CORRUPTED` | 摄像头 VSYNC 中断里队列句柄为 NULL。历史真因是 `camera_config_t` 未清零（已修）；当前固件该修复在。若仍出现，优先怀疑**烧了旧固件**（v1 横幅） | 烧录 v2 固件后核对串口开头：`=== ... MQTT Control v2 ===` + `[BOOT] build=<日期> <时间>` + `[BOOT] step1/6 ... step6/6`。把从最开头到断言的完整日志发回；`CORRUPTED` 表示栈被踩，需看崩溃发生在哪一步 |
| 多台 ESP32 互相干扰 | topic 前缀相同 | 每台设不同 `MQTT_DEVICE_ID` 和 `MQTT_TOPIC_PREFIX` |

---

## 6. TLS 加密（当前固件已启用）

**EMQX Cloud Serverless 强制 TLS**，只开放 8883，没有明文 1883。本固件已切换为 `WiFiClientSecure` + CA 校验，无需再改。

- `ca_cert.h`：DigiCert Global Root G2 根 CA（PEM，约 1.3KB）。已用 OpenSSL 实测可正确校验 `*.ala.cn-hangzhou.emqxsl.cn` 证书链。
- 固件中 `espClient.setCACert(CA_CERT)` + `mqtt.setSocketTimeout(30)` + `setHandshakeTimeout(20)`。

### 6.1 必须校时（否则 rc=-2）

TLS 证书有有效期，而 ESP32 上电时钟是 1970 年。固件在 `setupWiFi()` 后立即做 NTP 校时，并在 `loop()` 中每 15 秒重试：

```text
[WiFi] Connected. LAN: http://192.168.0.106
[NTP] syncing via ntp.aliyun.com ... OK (2026-12-02 12:18:31 UTC)
[MQTT] broker=...:8883(TLS) ...
[MQTT] connected as esp32cam-cam01-xxxx, subscribed ...
```

如果串口显示 `[NTP] ... TIMEOUT`，说明路由器拦了 UDP 123 或 DNS 不通。固件会用**编译日期**给系统种一个近似时间（串口打印 `[NTP] seeded from build date ...`），证书有效期校验只需年份正确，因此 TLS 仍可连通；SNTP 后台仍会在网络恢复后自动校准。可改固件顶部的 `NTP_SERVER1` / `NTP_SERVER2`（如 `time.windows.com`、`cn.ntp.org.cn`）。失败时新固件会打印：

```text
[MQTT] connect failed rc=-2 tls=-29312(Certificate verify failed) dns=ok timeOK=1, retry in 10s
```

- `dns=ok` + `tls` 有错误文本 → 时间/CA/域名匹配问题。
- `dns=FAIL` → WiFi/DNS/防火墙问题。

### 6.2 DNS 解析失败（dns=FAIL）

若串口出现 `rc=-2 tls=0() dns=FAIL`，说明 ESP32 连 broker 域名都解析不了，**MQTT 用户名/密码/topic 还没被用到**，改这些参数无效。库源码 `NetworkClientSecure::connect()` 第一步就是 `Network.hostByName()`，DNS 失败会直接返回 0，TLS 握手根本没开始。

固件已固定公共 DNS（阿里 `223.5.5.5` + 腾讯 `119.29.29.29`），连上 WiFi 后覆盖路由器 DHCP 下发的 DNS，断线重连后自动重设。启动日志会打印：

```text
[WiFi] Connected. LAN: http://192.168.0.106 | DNS=223.5.5.5/119.29.29.29
```

失败日志也会打印当前 DNS：`dnsSrv=223.5.5.5/119.29.29.29`。若换了网络仍 `dns=FAIL`，检查路由器是否拦截外部 UDP 53，或把 `DNS_SERVER1/2` 改成当前网络可用的 DNS。

### 6.3 CA 证书格式无效（tls=-8576）

`rc=-2 tls=-8576(X509 - The CRT/CRL/CSR format is invalid)` 表示 DNS/TLS 通道已通，但 `ca_cert.h` 里的证书字符串不是合法 PEM。`setCACert()` 底层调用 `mbedtls_x509_crt_parse()`，没有 BEGIN/END 标记时会按 DER 解析裸 Base64，必然失败。当前 `ca_cert.h` 已重新生成为完整 PEM 格式（22 行，含首尾标记），并用 OpenSSL 反向提取验证通过（subject=DigiCert Global Root G2，有效期 2013–2038）。

编译结果：Flash 1,275,236 B (40%)，内存 64,928 B (19%)。

**如果你的实例证书不是 DigiCert 签发**（比如换了区域或自建 EMQX），需要替换 `ca_cert.h`：

```bash
# 1. 查看你的 broker 用的是哪个 CA
echo | openssl s_client -connect 你的域名:8883 -servername 你的域名 -showcerts 2>/dev/null | grep issuer

# 2. 下载对应根 CA（PEM），重新生成 ca_cert.h：
python -c "
import json
lines=open('root_ca.pem').read().strip().splitlines()
out='static const char CA_CERT[] PROGMEM =\n'
out+='\n'.join('  '+json.dumps(l+'\n') for l in lines)
out+=';\n'
open('ca_cert.h','w').write(out)
"
```

⚠️ 必须保留 `-----BEGIN CERTIFICATE-----` 和 `-----END CERTIFICATE-----` 两行，且每行 C 字符串以 `\n` 结尾。只写裸 Base64 会被 mbedTLS 当成 DER 解析，报 `tls=-8576 (X509 - The CRT/CRL/CSR format is invalid)`。相邻字符串字面量直接换行拼接即可，**不要写 `+` 号**。生成后可反向验证：

```bash
python -c "
import json,re
h=open('ca_cert.h').read()
pem=''.join(json.loads('\"'+p+'\"') for p in re.findall(r'\"((?:[^\"\\\\]|\\\\.)*)\"',h))
open('check.pem','w').write(pem)
"
openssl x509 -in check.pem -noout -subject
```

**手机网页** WSS 地址用 EMQX 控制台给的值（形如 `wss://xxxx.ala.cn-hangzhou.emqxsl.cn:8084/mqtt`），浏览器会自动校验证书，无需手动配置 CA。

> 若暂时无法获取正确 CA，可临时用 `espClient.setInsecure()` 跳过证书校验快速验证连通性——但这会失去中间人防护，仅限调试，生产务必改回 CA 校验。

---

## 7. 与其他版本的关系

| 版本 | 控制通道 | 视频通道 | 适用场景 |
|---|---|---|---|
| Fast v1 | 局域网 HTTP | 局域网 WebSocket | 家里 WiFi，最流畅 |
| Tailscale v2 | 局域网 HTTP + Basic Auth | Tailscale 远程 | 远程看画面 + 控制 |
| **MQTT v1** | **MQTT 远程（任意网络）** | 局域网 / Tailscale | **远程控制 LED，不依赖常开设备** |

三者可同时烧录到不同 ESP32-CAM；同一台设备只能选一个固件。MQTT 版不影响视频——需要远程看画面时，仍用 Tailscale v2。

---

## 8. 硬件约束（不变）

- LED1=GPIO13、LED2=GPIO14、LED3=GPIO15，高电平点亮，各串 220Ω 到 GND。
- 未使用 GPIO16/17（PSRAM 占用）；未改摄像头引脚；不插 SD 卡。
- 供电必须 5V / ≥500mA 独立电源；USB-TTL 的 3.3V 会导致摄像头初始化失败或反复重启。
- GPIO15 是 strapping 引脚，上电瞬间 LED 可能闪一下（固件已先写 LOW 再设 OUTPUT 消除绝大多数误触发）。
- 严禁 `delay()`：LED 用 `millis()` 非阻塞，视频在独立 FreeRTOS 任务。
