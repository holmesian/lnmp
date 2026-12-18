# lnmp

nginx + php8/7/5-fpm + postgresql（mysql 可选）+ redis 的 Docker 开发环境。一个仓库管三件事：

- **跑起来**：`init.sh` 交互式生成 compose 与 PHP 配置，一条命令拉起整栈。
- **用起来**：站点、PHP 参数、dev/prod 形态按模板管理，配置纳入版本库。
- **发镜像**：`build.sh` 构建 php-fpm / postgres 镜像推 CNB 制品库，x86 与 arm 同一套代码。

## 目录

```
init.sh / build.sh / docker-compose.yml.sample   生成器、镜像构建、compose 模板
.env.sample                                      环境变量样例
etc/nginx/                                       nginx 主配置 + conf.d 站点
etc/php/                                         php.ini 与 www.conf 的 base/dev/prod 模板
php5-fpm/  php7-fpm/  php8-fpm/                   各版本 Dockerfile（5/7 含 patches/ 与内核源码重编译）
build-php-src.sh                                 php5/php7 内核编译脚本（官方源码 + CVE-2026 补丁）
postgres16/                                      postgres 16 镜像（内置 pgvector）
docs/                                            多架构、镜像构建、配置与排障
.cnb.yml / .github/workflows/                    CNB 流水线（主）/ Docker Hub 备用通道
```

`init.sh` 生成物（已 gitignore）：`docker-compose.yml`、`etc/php/php.ini`、`etc/php/php-fpm.d/www.conf`。

---

## 一、快速开始

```bash
git clone https://cnb.cool/doc5/lnmp.git && cd lnmp
cp .env.sample .env         # 改路径与密码
./init.sh                   # 选 PHP 版本 / 组件 / 环境
docker compose up -d        # 默认从 docker.cnb.cool/doc5/lnmp 拉多架构镜像
```

打开 `http://localhost`，站点根目录为容器内 `/www`（即 `.env` 的 `WWWROOT`）。

`./init.sh` 依次问三件事：

| 提问 | 可选值 | 默认 |
|---|---|---|
| PHP 版本 | `5` / `7` / `8`，逗号分隔可多选（如 `7,8`） | `8` |
| 组件 | nginx / mysql / postgresql / redis 逐个 y/n | 除 mysql 外全开 |
| 运行环境 | `dev` / `prod` | `dev` |

多版本共存时，第一个选中的版本拿 `php-fpm` 网络别名，站点统一写 `fastcgi_pass php-fpm:9000;`，换版本不用改 nginx。

> 前置：Docker 20.10+ 与 compose v2（`docker compose`，非 `docker-compose`）；跨架构构建另需 buildx。

---

## 二、镜像与架构

本仓库构建的镜像（php5/7/8、postgres16）默认取自 `docker.cnb.cool/doc5/lnmp`，**同一 tag 是双架构 manifest（amd64 + arm64）**，docker 自动按机器挑层。

| 目录 | tag | 内容 |
|---|---|---|
| `php5-fpm/` | `php5` | PHP 5.6-fpm（含 CVE-2026 补丁） |
| `php7-fpm/` | `php7` | PHP 7.4-fpm（含 CVE-2026 补丁） |
| `php8-fpm/` | `php8` | PHP 8.4-fpm（默认主版本） |
| `postgres16/` | `postgres16` | PostgreSQL 16 + pgvector |
| nginx / redis | — | 官方公共镜像，非本仓库构建 |

拉取私有制品库前先登录：`docker login docker.cnb.cool -u cnb`（密码用 gitTOKEN）。

**两种取用方式：**

```bash
# 1. 直接拉（默认，推荐多机 / 免构建）
docker pull docker.cnb.cool/doc5/lnmp:php8
docker buildx imagetools inspect docker.cnb.cool/doc5/lnmp:php8   # 看挂了哪些架构

# 2. 本地构建（init.sh 在非 CNB 环境生成的 compose 带 build: 上下文）
docker compose up -d --build php8-fpm
```

`.env` 的 `PHP*_IMAGE` / `PG16_IMAGE` 可覆盖默认镜像。`.cnb.yml` 在 `main` push 时产双架构 manifest（php5、php7 各一条 job，php8/postgres16 一条，不挂 PR 触发）。细节见 [docs/multi-arch.md](docs/multi-arch.md)。

---

## 三、制作镜像

主脚本 `build.sh`：**没指定平台就按当前机器架构**。

```bash
./build.sh                                          # 当前架构全部镜像
./build.sh php8-fpm                                 # 只构建 php8（tag 由目录名推导）
./build.sh php7-fpm php74                           # 目录 + 自定义 tag
CNB_SKIP_DIRS=php5-fpm,php7-fpm ./build.sh          # 跳过指定目录（.cnb.yml 用它拆 job）
BUILD_PLATFORM=linux/amd64 ./build.sh               # 强制单平台（跨架构自动走 buildx）
BUILD_PLATFORMS=linux/amd64,linux/arm64 ./build.sh  # 多架构 manifest
```

- **认证**：CNB 流水线内置凭据自动登录；本机用 `gitTOKEN=<token> ./build.sh postgres16`。别的仓库推本仓库镜像用 `LNMP_REPO=doc5/lnmp` 指定目标。
- **只构建不推送**：`docker build -t lnmp/php8:local ./php8-fpm`。php5/php7 的上下文是仓库根：`docker build -f php7-fpm/Dockerfile -t php7 .`。
- **扩展**：`gd bcmath zip pdo_mysql pdo_pgsql pgsql opcache mysqli intl redis imagick mongodb`（php7/5 多 `mcrypt`），含 composer；xdebug 变体见 `php*-fpm/Dockerfile-with-xdebug`。

完整参数与排障见 [docs/image-build.md](docs/image-build.md)。

---

## 四、日常操作

```bash
docker compose ps                        # 状态
docker compose logs -f php8-fpm          # 日志（nginx / postgresql / redis_db 同理）
docker compose down                      # 停栈（加 -v 连卷一起删）
docker compose up -d --build php8-fpm    # 改过 Dockerfile 后重建

docker exec -it php8-fpm bash            # 进 php 容器
docker exec -it postgresql psql -U postgres
docker exec php8-fpm kill -USR2 1        # 重载 php-fpm（opcache 生效）

./init.sh && docker compose up -d        # 改完配置重跑
```

dev / prod 切换：重跑 `./init.sh` 选对应环境。prod 下数据库与 redis 不对外暴露端口、`display_errors=off`、opcache 不校验时间戳（发完代码要重载 php-fpm）。

---

## 五、配置

`.env`（从 `.env.sample` 复制）：

| 变量 | 说明 |
|---|---|
| `WWWROOT` | 网站根目录，挂到容器内 `/www` |
| `LOGROOT` | 日志目录，挂到 `/var/log/nginx` 与 `/var/log/php`，**必须存在**否则 php-fpm 起不来 |
| `NGINXPORT` | nginx 端口，默认 80 |
| `PGDATA` / `PGPORT` / `PGPASWD` | PostgreSQL 数据目录 / 端口 / 密码 |
| `PHP5_IMAGE` / `PHP7_IMAGE` / `PHP8_IMAGE` | 覆盖 php-fpm 镜像 |
| `PG16_IMAGE` | 覆盖 postgresql 镜像 |
| `MYSQLDATA` / `MYSQLPORT` / `MYSQLPASWD` | 仅启用可选 mysql 时需要 |

**PHP 配置改模板，别改生成结果** —— `init.sh` 按环境拼接，同名指令后者覆盖前者：

```
etc/php/php.ini.base      + .dev|.prod  ->  etc/php/php.ini
etc/php/php-fpm.d/www.conf.base + .dev|.prod  ->  etc/php/php-fpm.d/www.conf
```

站点配置放 `etc/nginx/conf.d/*.conf`，纳入版本管理、不被覆盖。默认站点在 `etc/nginx/nginx.conf`（`server_name _`），别再加一个，否则 nginx 告警 `conflicting server name`。逐条说明见 [docs/configuration.md](docs/configuration.md)。

### 默认栈

| 组件 | 镜像 | dev 端口 |
|---|---|---|
| nginx | `nginx:stable-alpine` | 80 |
| php-fpm | `docker.cnb.cool/doc5/lnmp:php8`（基于 `php:8.4-fpm`） | 9000（仅容器网） |
| postgresql | `docker.cnb.cool/doc5/lnmp:postgres16`（基于 `postgres:16`，内置 pgvector） | 5432 |
| redis | `redis:7-alpine` | 6379 |
| mysql | `mysql:8.0` | 3306（可选，默认不启用） |

---

## 六、升级方案

**1. 升级镜像（最常用）** —— 本地不缓存改动，重新拉最新双架构 tag 再起：

```bash
docker compose pull                 # 拉 .env / compose 指定镜像的最新版
docker compose up -d                # 用新镜像重建容器
docker compose pull php8-fpm && docker compose up -d php8-fpm   # 只升级单个服务
```

镜像由 `main` push 自动构建发布（见「八、发布通道」），tag 固定（`:php8` 等）滚动更新；需要固定版本时把 `.env` 里 `PHP*_IMAGE` / `PG16_IMAGE` 指向带版本号的镜像。

**2. 升级 PHP 版本 / 切换组件或环境** —— 重跑生成器，它会重建 compose 与 PHP 配置（生成物已 gitignore，不会丢你的站点配置和业务代码）：

```bash
./init.sh                   # 重新选版本 / 组件 / dev|prod
docker compose up -d --build
```

**3. 升级定制镜像 / 安全补丁** —— 改完 Dockerfile 或 patches 后本地重建，或推 main 触发流水线重建：

```bash
docker compose up -d --build php8-fpm          # 单机重建
BUILD_PLATFORMS=linux/amd64,linux/arm64 ./build.sh   # 本地产双架构并推送制品库
# 或：提交并 push 到 main，流水线自动重建全部镜像（见 .cnb.yml）
```

> 升级前建议 `docker compose down` 前确认数据卷：postgresql / mysql 数据在宿主 `PGDATA` / `MYSQLDATA`，重建容器不丢库；勿用 `down -v`。

---

## 七、安全：PHP2Shell（CVE-2026-109618 / 109619）

2026-10-21 PHP 官方披露两个 CVSS 9.2 RCE 漏洞（内存耗尽时半初始化请求数据被当有效数据清理、上一请求内部状态被同 worker 复用），影响 php-fpm。官方只为仍维护版本发修复版，5.6 / 7.4 已 EOL，本仓库改为从 php.net 官方源码重编并打补丁（见 `php*-fpm/patches/`、[来源](https://github.com/Qsnh/php2shell-fixed)），`php8-fpm` 默认 8.4 跟官方修复版。

补丁带来的行为变化（业务侧需知）：

- 内存超限 / 分配溢出时 worker 直接 `_exit(1)`，`register_shutdown_function` / 输出缓冲回调不再执行，错误只进 php-fpm 日志（`catch_workers_output = yes` 才可见），FPM 自动拉新 worker。别把 shutdown 回调当唯一兜底。
- `session.upload_progress` 关闭；新增 `max_multipart_body_parts`（默认 `max_input_vars + max_file_uploads`）；multipart 分段头只保留 `Content-Disposition` / `Content-Type`。

---

## 八、发布通道

- **主通道（CNB）**：push `main` 自动构建推送全部镜像到 `docker.cnb.cool/doc5/lnmp`（双架构），php5/php7（重编内核，慢）与 php8/postgres16 拆多条 job 并行，见 `.cnb.yml`。
- **备用（GitHub Actions）**：`.github/workflows/docker-image.yml` 把 `php*-fpm` 额外推 Docker Hub（`holmesian/php*-fpm`，仅 amd64，需 secret `DOCKER_HUB_PWD`），仅作兜底。

## 容易踩的点

- **构建卡 apt 几十分钟**：Dockerfile 默认用 `mirrors.aliyun.com`，`--build-arg APT_MIRROR=deb.debian.org` 可改回；Debian trixie 起是 DEB822 格式（`sources.list.d/debian.sources`），别再 sed 老路径。
- **php-fpm 的 `listen` 以 `zz-docker.conf` 为准**：它排序晚于 `www.conf` 会覆盖你写的值；nginx 与 php-fpm 不同容器，必须监听 `0.0.0.0`，否则 502。
- **postgres 配置别挂载 `/etc/postgresql/postgresql.conf`**：官方镜像源码构建（`/usr/local/pgsql`）不读 Debian 路径，本仓库构建期 COPY 进镜像，挂载只会盖掉它。compose 的 `command:` 会整体取代镜像 CMD，参数覆盖写那里。
- **pecl 一次只认一个包**：`pecl install a b c` 只有第一个生效。
- prod 下 `opcache.validate_timestamps = 0`，发完代码要重载 php-fpm；`client_max_body_size` 164M 与 php `post_max_size` / `upload_max_filesize` 1024M 配套。

## License

见 [LICENSE](LICENSE)。
