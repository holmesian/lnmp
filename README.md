# lnmp

nginx + php8/7/5-fpm + postgresql（mysql 可选）+ redis 的 Docker 开发环境。

**单分支结构**：`php8-fpm` 目录同时服务 amd64 / arm64，目标架构由构建机器决定。

## 快速开始

```bash
git clone https://cnb.cool/doc5/lnmp.git   # 或 https://github.com/holmesian/lnmp.git
cd lnmp

cp .env.sample .env         # 改路径与密码
./init.sh                   # 选 PHP 版本 / 组件 / 环境（dev | prod）
docker compose up -d        # 首次会按当前架构构建 php-fpm 镜像
```

打开 `http://localhost`。容器内网站根目录是 `/www`（即 `.env` 的 `WWWROOT`）。

## 日常操作

```bash
docker compose ps                        # 状态
docker compose logs -f php8-fpm          # 日志（nginx / postgresql / redis_db 同理）
docker compose down                      # 停栈（加 -v 连卷一起删）
docker compose up -d --build php8-fpm    # 改过 Dockerfile 后重建镜像

docker exec -it php8-fpm bash            # 进 php 容器
docker exec -it postgresql psql -U postgres
docker exec php8-fpm kill -USR2 1        # 重载 php-fpm（opcache 生效）

./init.sh && docker compose up -d        # 改完配置重跑
```

dev / prod 形态切换：重跑 `./init.sh` 选对应环境（prod 下数据库不对外暴露端口）。

## 配置

`.env`（从 `.env.sample` 复制）：

| 变量 | 说明 |
|---|---|
| `WWWROOT` | 网站根目录，挂载到容器内 `/www` |
| `LOGROOT` | 日志目录，挂到 `/var/log/nginx` 与 `/var/log/php`。**必须存在**，否则 php-fpm 起不来 |
| `NGINXPORT` | nginx 端口，默认 80 |
| `PGDATA` / `PGPORT` / `PGPASWD` | PostgreSQL 数据目录 / 端口 / 密码 |
| `PHP8_IMAGE` | 覆盖 php-fpm 镜像，本地自建 arm64 时建议单独打标签 |
| `MYSQL*` | 仅启用可选 mysql 组件时才需要 |

**PHP 配置改模板，别改生成结果** —— `init.sh` 按环境拼接，后者覆盖前者同名指令：

```
etc/php/php.ini.base + .dev|.prod               ->  etc/php/php.ini
etc/php/php-fpm.d/www.conf.base + .dev|.prod    ->  etc/php/php-fpm.d/www.conf
```

站点配置直接放 `etc/nginx/conf.d/*.conf`，纳入版本管理、不会被覆盖。站点里统一写
`fastcgi_pass php-fpm:9000;` —— php-fpm 服务挂了 `php-fpm` 网络别名，换 PHP 版本不用改 nginx 配置。

## 默认栈

| 组件 | 镜像 | dev 端口 |
|---|---|---|
| nginx | `nginx:stable-alpine` | 80 |
| php-fpm | `php8-fpm/Dockerfile`（基于 `php:8.4-fpm`） | 9000（仅容器网络） |
| postgresql | `postgres16/Dockerfile`（基于 `postgres:16`，内置 pgvector + postgresql.conf；推送 tag `postgres16`） | 5432 |
| redis | `redis:7-alpine` | 6379 |
| mysql | `mysql:8.0` | 3306（**可选，默认不启用**） |

扩展：`gd bcmath zip pdo_mysql pdo_pgsql pgsql opcache mysqli intl redis imagick mongodb`，
另含基础镜像内置的 `curl / mbstring / xml / dom / json / openssl` 等；DataStation server
composer.json 要求的 `ext-curl` / `ext-pdo_pgsql` 均已覆盖（构建期自检兜底）。
含 composer（packagist 走 mirrors.aliyun.com）。换 PHP 小版本：`docker build --build-arg PHP_VERSION=8.2 ./php8-fpm`。

## 构建并推送镜像

```bash
./build.sh                     # 当前架构的全部镜像（php*-fpm + postgres16），推到 CNB 制品库
CNB_SKIP_DIRS=php5-fpm,php7-fpm ./build.sh   # 排除某些目录（.cnb.yml 用它把活拆到两条 job）
./build.sh php8-fpm php8       # 指定目录 / tag
./build.sh postgres16          # 只构建推送 postgres16（tag = 目录名）
BUILD_PLATFORM=linux/amd64 ./build.sh                 # 强制平台（跨架构自动走 buildx）
BUILD_PLATFORMS=linux/amd64,linux/arm64 ./build.sh    # 多架构 manifest
```

本地「制作并推送」用 `gitTOKEN` 作为密钥（脚本自动 `docker login docker.cnb.cool`）：

```bash
gitTOKEN=<token> ./build.sh postgres16     # 推送到 docker.cnb.cool/doc5/lnmp:postgres16
```

在其它仓库的 CNB 开发环境里本地推送本仓库镜像时，用 `LNMP_REGISTRY` / `LNMP_REPO`
显式指定目标（如 `LNMP_REPO=doc5/lnmp`），避免落到当前开发环境所属仓库名下。

push 到 `main` 会由 `.cnb.yml` 自动构建推送全部镜像：php5/php7（要重编译内核，慢）
与 php8/postgres16 分成两条 job 并行，各跑一次 `build.sh` 并用 `CNB_SKIP_DIRS` 互斥目录。
`.github/workflows/docker-image.yml` 是推 Docker Hub 的备用通道（仅 php*-fpm）。

php5 / php7 的构建上下文是**仓库根**（Dockerfile 要 `COPY build-php-src.sh`），手工构建时别漏：

```bash
docker build -f php7-fpm/Dockerfile -t php7 .     # 不是 ./php7-fpm
```

## 安全：PHP2Shell（CVE-2026-109618 / CVE-2026-109619）

2026-10-21 PHP 官方披露两个 CVSS 9.2 的远程代码执行漏洞，成因都在 PHP 引擎的请求状态
处理上（内存耗尽时半初始化的请求数据被当作有效数据清理；上一个请求的内部状态被同一
worker 的下一个请求复用）。php-fpm 受影响，且**官方只为仍维护的版本发修复版**：
5.6 / 7.4 早就 EOL，只能自己打补丁重编内核。

本仓库的 `php5-fpm`（5.6.40）/ `php7-fpm`（7.4.33）镜像改成**从 php.net 官方源码重编译**：

| 目录 | 内核版本 | 补丁来源 |
|---|---|---|
| `php5-fpm` | 5.6.40（官方末版） | 官方 7.4 补丁移植到 PHP7 之前的老引擎（非官方移植） |
| `php7-fpm` | 7.4.33（官方末版） | PHP 官方补丁 `php-src@712e60f9ed` 原文 |

补丁原文放在各自目录的 `patches/`，来源 <https://github.com/Qsnh/php2shell-fixed>；
`build-php-src.sh` 会从 php.net 下载官方源码、校验 SHA256（与 php.net 公布值一致）、
打补丁后按官方 docker-library 的 configure 参数重编，最后用同一份源码树编扩展。
构建期两道校验：补丁未落地即失败、编出来的二进制版本/关键扩展不对即失败。

`php8-fpm` 默认是 8.4，跟着官方修就行：用到 8.5.12+ / 8.4.27+ / 8.3.36+ / 8.2.35+
才带修复（`docker build --build-arg PHP_VERSION=8.4 ./php8-fpm` 拉最新 8.4 即可）。

**补丁带来的行为变化**（官方补丁同款，业务侧需知）：

- 内存超限或分配溢出时，worker 直接 `_exit(1)`，不再走 Fatal error 流程：
  `register_shutdown_function`、输出缓冲回调**不再执行**，错误只进 php-fpm 日志 ——
  需要 `catch_workers_output = yes` 才看得到。FPM 会自动拉起新 worker，后续请求正常。
  换句话说：以前靠 shutdown 回调做的兜底收尾（写崩溃日志、回滚事务、清理临时文件）
  在这类错误上不会再跑，别把它当唯一保险。
- `session.upload_progress` 功能被关闭。
- 新增 `max_multipart_body_parts`，默认 `max_input_vars + max_file_uploads`，超出部分丢弃并告警。
- multipart 分段头只保留 `Content-Disposition` / `Content-Type`，重复的忽略。

## 注意

- **构建卡在 apt 几十分钟**：官方 `deb.debian.org` 在部分网络下不可达。Dockerfile 默认用
  `mirrors.aliyun.com`，`--build-arg APT_MIRROR=deb.debian.org` 可改回。trixie 起 Debian 改用
  DEB822 格式 `sources.list.d/debian.sources`，别再 sed 老路径。
- **postgres 配置**：默认镜像 `postgres16/` 把 `postgresql.conf` 烘进镜像内（官方镜像不读
  `/etc/postgresql/postgresql.conf` 这个 Debian 打包路径，故不靠挂载）；compose 的
  `command: -c key=value` 会整体取代镜像 CMD，参数覆盖一律走那里。别把配置文件挂到
  `/etc/postgresql/postgresql.conf`，挂载只会盖掉镜像内文件。
- **php-fpm 的 `listen` 以 `zz-docker.conf` 为准**：官方镜像里它排序晚于 `www.conf`，会覆盖你写的值。
  nginx 与 php-fpm 是不同容器，必须监听 `0.0.0.0`，否则 502。
- prod 下 `opcache.validate_timestamps = 0`，发完代码要重载 php-fpm。
- `nginx.conf` 的 `client_max_body_size` 164M 与 php 的 `post_max_size` / `upload_max_filesize` 1024M 配套。
- 从旧 MySQL 环境迁上来：默认不启 mysql，需要时在 `./init.sh` 里选 `y`（PHP 侧 `pdo_mysql` 仍保留）。

## 目录

```
init.sh / build.sh / docker-compose.yml.sample    生成器、镜像构建、compose 模板
etc/nginx/                                        nginx 主配置 + conf.d 站点
etc/php/                                          php.ini 与 www.conf 的 base/dev/prod 模板
php5-fpm/  php7-fpm/  php8-fpm/                   各版本 Dockerfile（php5/php7 含 patches/，内核源码重编译）
build-php-src.sh                                  php5/php7 的内核编译脚本（官方源码 + CVE-2026 补丁）
postgres16/                                       postgres 镜像（Dockerfile + postgresql.conf，EAS-8371 迁移）
```

`init.sh` 生成物（已 gitignore）：`docker-compose.yml`、`etc/php/php.ini`、`etc/php/php-fpm.d/www.conf`。
