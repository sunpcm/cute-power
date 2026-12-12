# 本机验收

从 `web/` 执行。运行浏览器测试会写入用户、作品、下载、举报、审核记录并使用测试管理员的登录额度。使用第二套项目，保留默认实例给使用者。两套项目可以并存，测试用独立浏览器上下文。手工登录建议使用不同浏览器配置文件，同一主机的 Cookie 不按端口隔离。

## 静态检查与单测

```bash
npm ci
npm run db:generate
npm run typecheck
npm test
npm run test:e2e -- --list
```

`--list` 只验证测试发现。构建另行运行 `npm run build` 或使用下方 Docker 构建。主机运行 Next 开发服务期间不要并发写同一目录的构建缓存。

## 独立验收项目

确认 Docker context 指向本机。使用未导出默认配置的终端，避免宿主变量覆盖 `--env-file`。第一次运行前查看项目和端口，若已有同名环境，确认它是可写入测试数据的专用实例再使用。

```bash
docker context show
docker compose ls -a
node scripts/local-env.mjs --e2e
acceptance() { docker compose -p cute-power-web06-e2e --env-file .env.e2e "$@"; }
acceptance config -q
acceptance up -d --build --wait web
acceptance run --rm --no-deps migrate npm run db:seed
acceptance ps -a
node scripts/dependencies.mjs --e2e
curl --noproxy '*' -fsS http://127.0.0.1:3217/api/health
```

- 验收项目使用 `127.0.0.1` 上的 Web 3217、PostgreSQL 55437、S3 59107、SMTP 51027、Mailpit 页面 58027。数据库、桶、网络、卷和随机凭据均独立。切换项目时始终同时指定项目名和环境文件。
- 使用项目局部浏览器缓存，避免更改其他项目的浏览器版本。已安装对应版本时可跳过下载安装，运行时沿用相同的 `PLAYWRIGHT_BROWSERS_PATH`。
- 下面会运行 Chromium 无头浏览器，不会自动启动、构建或关闭 Web。默认只连接验收端口，可用 `E2E_WEB_PORT` 和 `E2E_MAILPIT_PORT` 指定另一对独立回环端口，拒绝指向默认实例。

```bash
export PLAYWRIGHT_BROWSERS_PATH="$PWD/.playwright"
npx --no-install playwright install --only-shell chromium
npm run test:e2e
```

测试结束后可执行 `acceptance stop` 保留数据。无需清空邮箱、重置数据库或删除卷。若当前终端已关闭，请先重新定义上面的函数。

## 验收内容

| 场景 | 检查点 |
| --- | --- |
| 匿名移动端 | 375 × 812 触控视口，首页试打、进入市场、种子卡片、无整页横向滚动 |
| 邮箱登录 | 两个随机普通用户和一个测试管理员各自通过真实 SMTP 和 Mailpit API 收取本轮新邮件，验证 Cookie 身份与角色 |
| 上传与授权 | 浏览器上传 v4，作品默认私有，指定版分享、撤销、非所有者访问范围 |
| 版本与审核 | 上传 v3 文件形成第二版，拒绝过期审核，恢复首版生成第三版，后台校验摘要后在页面确认审批 |
| 使用与回读 | 手机搜索、试打、背景、收藏，预览不记下载，浏览器下载原件与上传文件逐字节一致，历史指向第三版 |
| 管理 | 私有副本、举报处理、作品下架、历史与收藏可见范围、退出登录 |

验证码只在进程内解析。请勿开启协议调试、录屏或请求追踪，不要对外分享邮箱内容、原始测试目录、Cookie 或分享链接。测试管理员再次收信受发送冷却和每小时限额约束，收到 429 时请按[认证说明](auth.md)等待。测试只通过正常接口写入，不会修改现有用户或从数据库读取验证码。

## Mac 离线导入

仓库根需保留 `Sources/Core/MotionThemeStore.swift`。在 macOS 上准备 Xcode Command Line Tools。Playwright 会把实际下载保存到本轮输出目录，调用同一探针。也可独立检查所有官方文件或手动下载的文件。

```bash
bash scripts/desktop-probe.sh official/*.cutepower
```

探针在独立的临时目录编译并调用桌面源码，显式传入全新存储目录，依次导入、重新打开、导出并导入另一目录，核对设置一致。结束只清理本次临时目录。它不启动 Mac 应用，不接触真实主题库。非 macOS 环境仅完成字节比对，需在 Mac 补验。实际手势、输入法、渲染效果与旧版兼容仍需手动检查。
