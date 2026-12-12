# 邮箱登录与会话

账号仅用于本机 Web 主题中心。Mac 客户端继续离线使用。按 [第一次运行](../README.md) 准备专属 PostgreSQL 和 Mailpit，登录页和邮件收件箱都只在本机访问。Mailpit 内的测试邮件可被能访问该服务的其他人读取，请仅用虚构身份。

## 验证流程

1. 在登录页填写邮箱。服务端去掉首尾空白并转小写，最多 254 字符。申请验证码不会创建账号，首次注册和再次登录使用相同响应。
2. 在本机 Mailpit 查看最新邮件，回到同一个主题中心输入六位数字。验证码自申请起 10 分钟内有效，最多输错 5 次，重新申请后旧码失效。
3. 验证成功后才会创建或登录账号。新账号昵称为「新朋友」，头像默认为爪印。可在个人资料中设置昵称（1 至 32 字）、简介（最多 200 字）和预设头像。不要把联系方式填入公开字段。
4. 会话固定有效 30 天。退出时服务端撤销当前会话，浏览器清除 Cookie。换账号会替换该浏览器原会话。管理员每次登录都会撤销该账号其他会话，避免旧会话继承新权限。

同一邮箱两次申请至少间隔 60 秒，从首次申请起每小时最多 5 次。SMTP 失败也占用额度。返回 429 时稍后再试。邮件提交失败返回 503，先核对 Mailpit 状态、主机和端口。切勿打印验证码、Cookie、连接串或密钥排查问题。

## 本机配置

| 配置 | 用途 |
| --- | --- |
| `APP_ORIGIN` | 浏览器访问的完整源，默认 `http://127.0.0.1:3216`。域名、协议和端口均需匹配。代理后填写外部源，服务端不采信客户端声明的转发地址。 |
| `COOKIE_SECURE` | 默认启用 Secure。仅地址为回环时允许显式设置 `false` 使用本机 HTTP。Cookie 为 HttpOnly、SameSite=Lax，限定当前主机。 |
| `AUTH_SECRET` | 由本机初始化脚本生成，至少 32 字节。更换会让当前会话与未使用的验证码失效。 |
| `ADMIN_EMAILS` | 逗号分隔的完整邮箱列表。新增管理员需要重新验证邮箱。移除后，重启加载新配置，后续请求即失去管理员权限。 |
| `SMTP_HOST`、`SMTP_PORT`、`SMTP_FROM` | 本机 SMTP 服务、端口和发件人。宿主机与 Compose 内部使用各自的地址和端口，见 [部署说明](deploy.md)。 |
| `SMTP_USER`、`SMTP_PASS`、`SMTP_SECURE` | 本机 Mailpit 使用空账号密码并关闭直接 TLS。有认证时两项必须成对设置，关闭直接 TLS 时要求 STARTTLS。 |
| `DATABASE_URL` | 仅使用本项目的专属 PostgreSQL。应用启动不自动清库或重置账号。 |

## 数据与接口

写请求必须带匹配的 `Origin`。账号请求仅收 JSON，正文上限 8 KiB，退出无需正文。返回 JSON 对象，错误用非 2xx 和中文 `error` 字段表示。登录状态与资料响应禁止缓存。

| 方法与路径 | 约定 |
| --- | --- |
| POST `/api/auth/code` | 提交 email，SMTP 接受邮件并激活验证码后返回 ok |
| POST `/api/auth/verify` | 提交 email、code，返回本人 user 并设置会话 Cookie |
| GET `/api/auth/me` | 返回本人 user，访客为 null |
| PATCH `/api/auth/me` | 提交 name、bio、avatar 中至少一项，返回更新后的本人 user。头像可选 paw、star、moon、flower、cat、sun |
| POST `/api/auth/logout` | 撤销当前会话，返回 ok |
| GET `/api/users/[id]` | 公开 user 仅有 id、name、avatar、bio。仅本人接口额外返回 email、role、restricted |
| GET `/api/health` | 执行数据库只读查询，可连接时返回 ok。该检查不验证邮件、存储或迁移版本 |

验证码表以邮箱摘要定位，激活后只保留验证码的带密钥摘要。每邮箱独立行锁和唯一约束负责并发控制。验证、消费和创建会话在同一事务内完成。会话表只保留随机令牌的带密钥摘要、用户关联和时间。申请时清理超过两小时的验证窗口，登录时清理过期会话，过期记录在清理前也无法使用。另有单进程每分钟 60 次申请、300 次验证的总量限制，重启会重置该计数。跨进程的每邮箱限额保存在数据库中。

登录下载会关联用户和作品，保留下载当时的标题、版本号、时间以及可空的分享记录 ID。分享 ID 是普通列，撤销链接不清除历史。失效记录只展示本人快照，永久删除作品时级联清除关联的下载行。

## 本地校验

在 `web/` 使用 Node 24 并安装锁定依赖。初次安装后运行 `npm run db:generate`。下面的定向测试使用模拟的 SMTP 和数据库，不需要启动服务。

```bash
npx --no-install vitest run tests/auth.test.ts tests/auth-otp.test.ts
npm run typecheck -- --incremental false
```

本机开发使用 `npm run dev`。本机生产模式先运行 `npm run build`，再执行 `npm start`，启动前会将静态资源复制到 standalone 目录。容器在镜像构建时复制资源，直接以 `node server.js` 启动。完整联调步骤见 [隔离验收](testing.md)。
