# 本机部署、迁移与恢复

本目录的 Compose 面向单机本地使用，默认项目名为 `cute-power-web06`。所有宿主端口只绑定 IPv4 回环地址。不要把 Mailpit、数据库或对象存储对外转发。本次不包含公网发布、远程 SMTP、服务器接入或 Mac 客户端改动。

## 服务与环境

在 `web/` 运行 `node scripts/local-env.mjs`。它按 `.env.example` 创建权限为 0600 的 `.env`，已有文件会保留。不要把占位模板直接用于运行。新装的数据库密码同时写入宿主用的 `DATABASE_URL`。已初始化的卷不会因为重建配置而自动修改密码，遗失配置时先找回配套备份。项目未用固定容器名或跨项目共享的卷。

| 服务 | 本机默认 | 独立验收 | 容器网络 |
| --- | ---: | ---: | --- |
| 主题中心 | 3216 | 3217 | web:3216 |
| PostgreSQL 16 | 55436 | 55437 | db:5432 |
| RustFS S3 | 59106 | 59107 | s3:9000 |
| Mailpit SMTP | 51026 | 51027 | mailpit:1025 |
| Mailpit UI / API | 58026 | 58027 | mailpit:8025 |

- `WEB_PORT`、`DB_PORT`、`S3_PORT`、`SMTP_PORT`、`MAILPIT_PORT` 控制宿主映射。调整 Web 端口时同步更改 `APP_ORIGIN`，它必须与浏览器的协议、主机、端口一致，不能混用 localhost 与 127.0.0.1。宿主运行的 Next 还需要同步设置 `PORT`、`DATABASE_URL` 和 `S3_ENDPOINT`。宿主的种子与清理命令仅识别表中的两组配套环境。
- Compose 将内部服务地址显式注入容器。桶为私有，SDK 使用路径式寻址，首次写入会建桶。RustFS 此处使用固定的 alpha 镜像，限本机开发和验收。对象卷 `objects` 与数据库卷 `postgres` 都随项目名隔离。Mailpit 不挂持久卷，测试邮件可能随容器重建消失。
- 本地登录页提供「打开本机收件箱」，仅用于本机测试。验证码由 Mailpit 截收，不会发到真实邮箱。Web 服务与 Mailpit 的宿主端口映射共用 `MAILPIT_PORT`，默认使用 `58026`，独立验收环境 `.env.e2e` 使用 `58027`。
- `ADMIN_EMAILS` 控制管理员白名单，须邮件验证。HTTP 回环环境使用 `COOKIE_SECURE=false`。同一主机上的不同端口共享 Cookie 作用域，因此两套实例应使用独立浏览器上下文和不同的 `AUTH_SECRET`。
- Compose 插值时进程环境可覆盖 `--env-file`。不要在终端全局导出项目配置，不要粘贴未经筛选的 `compose config`、容器环境、邮件或访问日志。只检查语法用 `config -q`。

## 启动与更新

先用 `docker context show` 确认本机 Docker。以下命令从 `web/` 执行。用显式项目名和环境文件避免误操作并行实例。

```bash
node scripts/local-env.mjs
center() { docker compose -p cute-power-web06 --env-file .env "$@"; }
center config -q
center up -d --wait db s3 mailpit
center build migrate web
center up -d --wait web
center run --rm --no-deps migrate npm run db:seed
center ps -a
curl --noproxy '*' -fsS http://127.0.0.1:3216/api/health
```

镜像基于 Node 24 Debian，安装 OpenSSL 以支持 Prisma。构建上下文排除宿主密钥、依赖、测试产物与桌面源码。工具镜像包含 Prisma CLI、种子及维护脚本。Web 镜像包含 Next standalone、静态资源和 Linux Prisma 引擎，以非 root 用户运行。构建无需运行中的数据库。

`migrate` 使用 `prisma migrate deploy`，成功退出后 Web 才会启动。只有初始化或更新官方目录时才需显式运行种子。升级先保留旧镜像标识、源代码版本、锁文件和迁移目录并完成下面的成对备份。停止旧 Web 后构建新镜像，再执行 `center up -d --wait web`。只在数据库结构向后兼容时直接切回旧镜像。发现不兼容或迁移中断时保留现场，按原版本在新项目恢复，不能通过重置数据库或改写已应用的迁移来重试。

## 一致性备份

数据库只记录版本、大小和 SHA-256 等索引，原始文件在对象卷。两个卷位于同一台主机，主机故障可能一起丢失。以下逻辑备份导出 PostgreSQL 自定义归档，并按全部版本引用逐个读取和校验对象。含私有作品、历史版本和仍在回收站的作品，跳过无引用对象。请使用受保护且空间充足的目录。先确认上面定义的 `center` 指向目标实例，并暂停宿主 Next、其他写入者及清理任务，直至备份完成。

```bash
center ps -a
center images
center stop web
snapshot="$HOME/cute-power-backups/$(date +%Y%m%d-%H%M%S)"
(
  set -eu
  umask 077
  mkdir -p "$HOME/cute-power-backups"
  mkdir "$snapshot"
  center exec -T db pg_dump -U cutepower -d cutepower -Fc > "$snapshot/database.dump"
  center exec -T db pg_restore --list < "$snapshot/database.dump" > /dev/null
  center run --rm --no-deps -T --user "$(id -u):$(id -g)" \
    -v "$snapshot:/snapshot" migrate node --import tsx scripts/objects.ts export /snapshot/objects
  cd "$snapshot"
  shasum -a 256 database.dump > SHA256SUMS
  find objects -type f -exec shasum -a 256 {} + >> SHA256SUMS
  shasum -a 256 -c SHA256SUMS > /dev/null
  touch COMPLETE
)
```

确认本轮命令成功且有 `COMPLETE` 后，可用 `center up -d --wait web` 恢复原服务。失败时保留已有快照，用新的空目录重试。将备份加密后存到另一故障域，配置文件及密钥另行加密保管。归档包含账号、会话校验信息和分享授权，不能作为普通测试素材分发。保留策略应覆盖最近一次已验证可恢复的版本。

## 换机与恢复演练

恢复始终使用**新的空项目**。在受控本机准备与归档一致的代码和镜像。下面复用验收端口，先确保第二套已停止、端口空闲，且恢复项目没有旧卷。不要与验收同时运行。使用新凭据时原会话需要重新登录，恢复的分享记录仍需按原访问范围保护。新终端请先将 `snapshot` 指向实际快照目录。

```bash
docker context show
docker compose ls -a
docker volume ls --filter label=com.docker.compose.project=cute-power-web06-restore
node scripts/local-env.mjs --e2e
recovery() { docker compose -p cute-power-web06-restore --env-file .env.e2e "$@"; }
recovery config -q
```

确认没有同名项目及卷后再执行。以下命令会向恢复项目的空数据库和独立桶写入数据。恢复前不运行迁移和种子。

```bash
(
  set -eu
  test -f "$snapshot/COMPLETE"
  (cd "$snapshot" && shasum -a 256 -c SHA256SUMS > /dev/null)
  recovery build migrate web
  recovery up -d --wait db s3 mailpit
  recovery exec -T db pg_restore -U cutepower -d cutepower --single-transaction \
    --no-owner --no-privileges < "$snapshot/database.dump"
  recovery run --rm --no-deps -T -v "$snapshot:/snapshot:ro" migrate \
    node --import tsx scripts/objects.ts restore /snapshot/objects
  recovery run --rm --no-deps -T migrate node --import tsx scripts/objects.ts verify
  recovery up -d --wait web
  curl --noproxy '*' -fsS http://127.0.0.1:3217/api/health
)
```

对象恢复依据已还原的数据库索引检查输入，缺文件、大小或摘要不匹配时停止。相同对象可复用。核对版本数、唯一摘要数、用户和审核记录，抽检公开作品和受限作品的下载范围、校验值与 Mac 导入。验证前不要切流量、运行垃圾回收或删除旧卷。记录备份时间点、恢复时长、检查数量及异常。演练完用 `recovery stop` 保留数据。恢复流程需要实际演练才可认定有效。

## 常见故障

- **迁移退出非零**　先看 `center ps -a` 和本机迁移错误，核对配置和卷是否配套。保留失败迁移及先前备份，禁止盲目重置或标记成功。
- **页面可读但提交返回 403**　核对地址栏、宿主映射及 `APP_ORIGIN`，检查是否混用两套实例的浏览器会话。
- **健康检查成功但上传、下载或发信失败**　`/api/health` 只确认数据库。安装宿主依赖后用 `node scripts/dependencies.mjs` 单查私有对象读写、匿名访问拒绝及 Mailpit 握手。检查对象卷空间、桶配置与本地测试邮箱。
- **本地验收**　按[测试手册](testing.md)使用独立项目。当前 Compose 没有高可用、远程备份计划、生产邮件和 HTTPS 入口，无法直接用作公网服务。
