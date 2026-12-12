# cute power 主题中心

在浏览器中逛主题市场、试打、下载和管理 `.cutepower`。当前版本仅在本机运行。Mac 客户端继续离线使用，无需注册、安装 Docker 或启动本目录。两边通过用户选择的主题文件交换作品。

## 第一次运行

在仓库的 `web/` 目录操作。需要 Node.js 24、Docker 和带 `--wait` 的 Docker Compose v2 或更新版本。首次安装会下载依赖和镜像。Docker Desktop 用户可先用 `docker context show` 确认当前连接本机 `desktop-linux`。确保当前终端没有覆盖项目配置的同名环境变量。

```bash
node scripts/local-env.mjs
docker compose config -q
docker compose up -d --build --wait web
docker compose run --rm --no-deps migrate npm run db:seed
curl --noproxy '*' -fsS http://127.0.0.1:3216/api/health
```

- 打开 [首页](http://127.0.0.1:3216/) 或 [主题市场](http://127.0.0.1:3216/explore)。若市场为空，先查看上面的种子命令结果。它会校验并补齐官方目录，已有文件摘要冲突时停止。
- 用 `demo@cute-power.test` 请求验证码，点击登录页的「打开本机收件箱」，在 Mailpit 中查收邮件，再回到登录页完成验证。此入口仅用于本机测试，验证码不会发到真实邮箱。管理员用 `admin@cute-power.test` 完成相同流程后进入 [管理后台](http://127.0.0.1:3216/admin)。本机其他用户也可能读到测试邮箱，只使用虚构身份和测试数据。
- `docker compose ps -a` 中 `migrate` 正常完成后退出码为 0，其余四项应为 healthy。日常停止用 `docker compose stop`，再次启动用 `docker compose up -d --wait web`。数据库和对象使用项目专属卷，保留 `.env` 和卷的对应关系。

## 使用主题

1. 在市场搜索或按标签筛选，打开作品后试打、切换背景，核对授权和最低版本。下载后在 Mac 的「动效工作台」中手动导入。含 PNG 序列的 v4 文件需要支持该格式的构建，公开版 0.4.0 只支持到 v3。
2. 登录后进入 [创作中心](http://127.0.0.1:3216/studio)。从工作台导出文件，在「上传主题」中选择、预检并试打。确认有权分享素材，再选择可见范围并提交。上传包含原始图片、文件名和设置，请先检查隐私。
3. 私有作品默认仅本人可见。管理员只能审核提交公开发布的作品当前版本。涉及非公开作品的举报，管理员可按工单处置，但不能凭管理员身份调阅私有原件。显式创建的分享链接会授权持有者访问指定版本，撤销后服务停止交付该链接的内容。已下载文件或已保存的副本无法远程收回。公开发布及后续更新需要审核。
4. 试打正文留在浏览器。服务端存储账号、会话及验证码校验信息、主题原件与版本、收藏、分享、下载和管理记录。Mac 端不会自动上传本机主题库、按键或设置。

## 前端与接口开发

> **默认端口被占用时**，Compose 可覆盖宿主端口，但部分维护脚本有端口限制。[lib/themes/local.ts](lib/themes/local.ts) 要求在宿主机运行种子、清理和对象备份恢复脚本时，数据库与 S3 端口分别配套使用默认的 `55436 / 59106` 或验收环境的 `55437 / 59107`，并匹配对应的桶。若改用其他端口，请在对应项目的 `migrate` 工具容器中执行这些操作，沿用内部地址 `db:5432` 和 `s3:9000`。

本机直接运行 Next 时，只让 Compose 提供依赖。先停止同一端口上的本项目 Web 容器。构建、开发服务器共享 `.next/`，请串行运行。

```bash
node scripts/local-env.mjs
docker compose up -d --wait db s3 mailpit
npm ci
npm run db:generate
node scripts/dependencies.mjs
npm run db:migrate
npm run db:seed
npm run dev
```

使用 `http://127.0.0.1:3216`，与 `APP_ORIGIN` 保持完全一致。依赖检查会在本机私有桶创建临时对象、校验内容与匿名拒绝、清理本次对象，再验证 Mailpit SMTP 和 HTTP。生产模式本地构建可运行 `npm run build`，容器用 standalone 的 `server.js` 启动。

| 想了解的内容 | 说明 |
| --- | --- |
| 浏览、安装、导入和版本选择 | [使用指南](docs/guide.md) |
| 创作、更新和分享 | [创作中心](docs/creator.md) |
| 后台操作与审核 | [管理手册](docs/admin.md) |
| 邮箱登录与会话 | [认证说明](docs/auth.md) |
| 文件格式与网页预览 | [格式说明](docs/format.md) |
| 存储、保留与清理 | [存储说明](docs/storage.md) |
| 容器、迁移与恢复 | [部署手册](docs/deploy.md) |
| 双用户、管理、移动端、Swift 回读 | [隔离验收](docs/testing.md) |
