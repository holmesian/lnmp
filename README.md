# lnmp

nginx + php8/7/5-fpm + postgresql（mysql 可选）+ redis 的 Docker 开发环境。

一个仓库管三件事：

- **跑起来**：`init.sh` 交互式生成 `docker-compose.yml` 与 php 配置，一条命令拉起整栈。
- **用起来**：站点、PHP 参数、dev/prod 形态按模板管理，配置纳入版本库。
- **发镜像**：`build.sh` 本地或流水线构建 php-fpm / postgres 镜像，推送 CNB 制品库，x86 与 arm 同一套代码。

> **当前分支是 `arm`**：代码与 main 完全同构，产出平台固定 `linux/arm64`（main 产双架构）。
> 分工、覆盖关系与自检项见 [docs/arm-branch.md](docs/arm-branch.md)。

## 目录

```
init.sh / build.sh / docker-compose.yml.sample   生成器、镜像构建、compose 模板
.env.sample                                      环境变量样例
etc/nginx/                                       nginx 主配置 + conf.d 站点
etc/php/                                         php.ini 与 www.conf 的 base/dev/prod 模板
php5-fpm/  php7-fpm/  php8-fpm/                  各版本 Dockerfile（php5/php7 含 patches/，内核源码重编译）
build-php-src.sh                                 php5/php7 的内核编译脚本（官方源码 + CVE-2026 补丁）
postgres16/                                      postgres 镜像（Dockerfile + postgresql.conf，内置 pgvector）
docs/                                            多架构、arm 分支、镜像构建、配置与排障
.cnb.yml / .github/workflows/                    CNB 流水线（主）/ GitHub Docker Hub 备用通道
```

`init.sh` 生成物（已 gitignore）：`docker-compose.yml`、`etc/php/php.ini`、`etc/php/php-fpm.d/www.conf`。

---

## 一、快速开始

```bash
git clone https://cnb.cool/doc5/lnmp.git   # 或 https://github.com/holmesian/lnmp.git
cd lnmp

cp .env.sample .env         # 改路径与密码
./init.sh                   # 选 PHP 版本 / 组件 / 环境（dev | prod）
docker compose up -d        # 默认从 docker.cnb.cool/doc5/lnmp 拉多架构镜像
```

打开 `http://localhost`。容器内网站根目录是 `/www`（即 `.env` 的 `WWWROOT`）。

`./init.sh` 会依次问三件事：

| 提问 | 可选值 | 默认 |
|---|---|---|
| PHP 版本 | `5` / `7` / `8`，可多选逗号分隔（如 `7,8`） | `8` |
| 组件 | nginx / mysql / postgresql / redis 逐个 y/n | mysql 之外全开 |
| 运行环境 | `dev` / `prod` | `dev` |

多版本共存时，第一个选中的版本拿 `php-fpm` 网络别名，站点配置里统一写
`fastcgi_pass php-fpm:9000;`，换版本不用改 nginx。

> 前置条件：Docker 20.10+ 且装了 compose v2（`docker compose`，不是 `docker-compose`）。
> 跨架构构建还需要 buildx（`docker buildx version` 能跑即可，Docker Desktop 自带）。

---

## 二、镜像与架构

**结论先说：所有本仓库构建的镜像（php5/7/8、postgres16）默认取自 `docker.cnb.cool/doc5/lnmp`。
main 分支产出的同一 tag 是双架构 manifest（amd64 + arm64），在哪台机器上跑 docker 自动挑对应层；
arm 分支产出的同名 tag 是单架构 `linux/arm64`（两条分支推同名 tag，后跑的整份覆盖，见下方流水线一节）。**

| 目录 | tag | 内容 |
|---|---|---|
| `php5-fpm/` | `php5` | PHP 5.6-fpm（含 CVE-2026 补丁） |
| `php7-fpm/` | `php7` | PHP 7.4-fpm（含 CVE-2026 补丁） |
| `php8-fpm/` | `php8` | PHP 8.4-fpm（默认主版本） |
| `postgres16/` | `postgres16` | PostgreSQL 16 + pgvector |
| nginx / redis | — | 官方公共镜像（`nginx:stable-alpine` / `redis:7-alpine`），非本仓库构建 |

拉取私有制品库前先登录：`docker login docker.cnb.cool -u cnb`（密码用 gitTOKEN）。

### 两种取用方式

**1. 直接拉（默认，推荐多机 / 免构建）**

```bash
docker pull docker.cnb.cool/doc5/lnmp:php8
docker pull docker.cnb.cool/doc5/lnmp:postgres16
# 明确架构：docker pull --platform linux/arm64 docker.cnb.cool/doc5/lnmp:php8
docker buildx imagetools inspect docker.cnb.cool/doc5/lnmp:php8   # 看挂了哪些架构
```

compose 里用 `.env` 的 `PHP*_IMAGE` / `PG16_IMAGE` 即可覆盖默认镜像。

**2. 本地构建（个人机器 / 离线）**

`init.sh` 在本地（非 CNB 环境）生成的 compose 带 `build:` 上下文，
`docker compose up -d --build` 按本机架构现建现用，构建产物本地打标为
`docker.cnb.cool/doc5/lnmp:php8`（不推送）。

```bash
docker compose up -d --build php8-fpm
docker compose up -d --build postgresql
```

想一次给两个架构：`BUILD_PLATFORMS=linux/amd64,linux/arm64 ./build.sh`。

### 流水线怎么发

`.cnb.yml` 按分支分两条通道：

- **main**：push 时产**双架构 manifest**，php5 / php7 各一条 job，php8 / postgres16 一条
  job（用 `CNB_SKIP_DIRS` 互斥目录），同一个 tag 底下同时挂 amd64 与 arm64。
- **arm**（本分支）：push 时产**单架构 `linux/arm64`**，同样三条 job 并行，平台显式钉
  `BUILD_PLATFORMS=linux/arm64` —— 用原生 arm64 节点重活重做 arm64 那份（双架构里的 arm64
  走 QEMU 模拟，慢且脆）。

两条分支推**同名 tag**，单架构 index 会整份替换双架构 index，所以别来回触发，谁最后跑谁定形
（早期「分支即架构」方案就是栽在这上面，见 `docs/multi-arch.md` 与 `docs/arm-branch.md`）。
都不挂 PR 触发——全量构建太重。

---

## 三、制作镜像

主脚本 `build.sh`，行为：**没指定平台就按当前机器架构来**。

```bash
./build.sh                                  # 当前架构的全部镜像（php*-fpm + postgres16）
./build.sh php8-fpm                         # 只构建 php8（tag 由目录名推导 → php8）
./build.sh php7-fpm php74                   # 目录 + 自定义 tag
./build.sh postgres16                       # 只构建 postgres16（tag 即目录名）
CNB_SKIP_DIRS=php5-fpm,php7-fpm ./build.sh  # 跳过指定目录（.cnb.yml 用它把活拆到多条 job）

BUILD_PLATFORM=linux/amd64 ./build.sh              # 强制平台（宿主不同则自动走 buildx）
BUILD_PLATFORMS=linux/amd64,linux/arm64 ./build.sh # 多架构 manifest
```

**认证**：CNB 流水线内置凭据自动登录；本机/其它环境用
`gitTOKEN=<token> ./build.sh postgres16` 自动 `docker login docker.cnb.cool`。
在别的仓库 CNB 开发环境推本仓库镜像用 `LNMP_REPO=doc5/lnmp` 显式指定目标，避免落错仓库。

**只构建不推送**：用 compose 的 build 段，或 `docker build -t lnmp/php8:local ./php8-fpm`。
php5/php7 的 Dockerfile 要 `COPY build-php-src.sh`，手工构建上下文是仓库根：
`docker build -f php7-fpm/Dockerfile -t php7 .`。

**扩展集合**：`gd bcmath zip pdo_mysql pdo_pgsql pgsql opcache mysqli intl redis imagick
mongodb`（php8；php7/php5 多 `mcrypt`），基础镜像含 `curl/mbstring/xml/dom/json/openssl`，
php8 额外装 `poppler-utils`（PDF 抽取）。含 composer（packagist 走 `mirrors.aliyun.com`）。

**xdebug 变体**：`php5-fpm/Dockerfile-with-xdebug`、`php7-fpm/Dockerfile-with-xdebug`，
`docker build -f php7-fpm/Dockerfile-with-xdebug -t lnmp/php7:xdebug ./php7-fpm`。

完整流程、参数表与排障见 [docs/image-build.md](docs/image-build.md)。

---

## 四、日常操作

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

dev / prod 切换：重跑 `./init.sh` 选对应环境。prod 下数据库与 redis 不对外暴露端口、
`display_errors=off`、opcache 不校验时间戳（发完代码要重载 php-fpm）。

---

## 五、配置

`.env`（从 `.env.sample` 复制）：

| 变量 | 说明 |
|---|---|
| `WWWROOT` | 网站根目录，挂载到容器内 `/www` |
| `LOGROOT` | 日志目录，挂到 `/var/log/nginx` 与 `/var/log/php`。**必须存在**，否则 php-fpm 起不来 |
| `NGINXPORT` | nginx 端口，默认 80 |
| `PGDATA` / `PGPORT` / `PGPASWD` | PostgreSQL 数据目录 / 端口 / 密码 |
| `PHP5_IMAGE` / `PHP7_IMAGE` / `PHP8_IMAGE` | 覆盖 php-fpm 镜像（默认 `docker.cnb.cool/doc5/lnmp:php*`） |
| `PG16_IMAGE` | 覆盖 postgresql 镜像（默认 `docker.cnb.cool/doc5/lnmp:postgres16`） |
| `MYSQLDATA` / `MYSQLPORT` / `MYSQLPASWD` | 仅启用可选 mysql 组件时才需要 |

**PHP 配置改模板，别改生成结果** —— `init.sh` 按环境拼接，后者覆盖前者同名指令：

```
etc/php/php.ini.base + .dev|.prod               ->  etc/php/php.ini
etc/php/php-fpm.d/www.conf.base + .dev|.prod    ->  etc/php/php-fpm.d/www.conf
```

站点配置直接放 `etc/nginx/conf.d/*.conf`，纳入版本管理、不会被覆盖。默认站点在
`etc/nginx/nginx.conf` 里（`server_name _`），不要再自己加一个 `server_name _`，
否则 nginx 告警 `conflicting server name`。

配置项逐条解释与常见故障见 [docs/configuration.md](docs/configuration.md)。

---

## 六、默认栈

| 组件 | 镜像 | dev 端口 |
|---|---|---|
| nginx | `nginx:stable-alpine` | 80 |
| php-fpm | `docker.cnb.cool/doc5/lnmp:php8`（基于 `php:8.4-fpm`） | 9000（仅容器网络） |
| postgresql | `docker.cnb.cool/doc5/lnmp:postgres16`（基于 `postgres:16`，内置 pgvector） | 5432 |
| redis | `redis:7-alpine` | 6379 |
| mysql | `mysql:8.0` | 3306（**可选，默认不启用**） |

---

## 七、安全：PHP2Shell（CVE-2026-109618 / CVE-2026-109619）

2026-10-21 PHP 官方披露两个 CVSS 9.2 的 RCE 漏洞，成因在 PHP 引擎请求状态处理
（内存耗尽时半初始化的请求数据被当有效数据清理；上一请求内部状态被同 worker 下一请求复用）。
php-fpm 受影响，且官方**只为仍维护的版本发修复版**：5.6 / 7.4 早已 EOL，只能自打补丁重编内核。

本仓库 `php5-fpm`（5.6.40）/ `php7-fpm`（7.4.33）改为**从 php.net 官方源码重编译**，
补丁放在各自 `patches/`（来源 <https://github.com/Qsnh/php2shell-fixed>），
`build-php-src.sh` 下载源码、校验 SHA256、打补丁后按官方 docker-library 参数重编。
`php8-fpm` 默认 `PHP_VERSION=8.4`（官方修复版的分支下限），跟官方修复版即可。
该目录**不允许退回 8.2 及更早**——构建期有版本判死（`< 8.4` 直接 fail）、`max_multipart_body_parts` 存在性校验与 `session.upload_progress.enabled` 必须为 Off 的校验，
免得 `--build-arg PHP_VERSION` 一改就悄悄退回未修复状态。

补丁带来的行为变化（业务侧需知）：

- 内存超限或分配溢出时 worker 直接 `_exit(1)`，`register_shutdown_function` / 输出缓冲回调不再执行，
  错误只进 php-fpm 日志（`catch_workers_output = yes` 才看得到），FPM 自动拉起新 worker。
  别把 shutdown 回调当唯一兜底。
- `session.upload_progress` 被关闭；新增 `max_multipart_body_parts`（默认 `max_input_vars + max_file_uploads`）；
  multipart 分段头只保留 `Content-Disposition` / `Content-Type`。

---

## 八、容易踩的点

- **构建卡在 apt 几十分钟**：官方源在部分网络不可达。Dockerfile 默认用 `mirrors.aliyun.com`，
  `--build-arg APT_MIRROR=deb.debian.org` 可改回。Debian trixie 起改用 DEB822 格式
  `sources.list.d/debian.sources`，别再 sed 老路径。
- **php-fpm 的 `listen` 以 `zz-docker.conf` 为准**：官方镜像里它排序晚于 `www.conf`，
  会覆盖你写的值；nginx 与 php-fpm 是不同容器，必须监听 `0.0.0.0`，否则 502。
- **postgres 配置别挂载 `/etc/postgresql/postgresql.conf`**：官方镜像是源码构建
  （`/usr/local/pgsql`），不读 Debian 打包路径；本仓库改为构建期 COPY 进镜像，挂载只会盖掉它。
- **compose 的 `command:` 会整体取代镜像 CMD**，postgres 参数覆盖一律写在那里。
- **pecl 一次只认一个包**：`pecl install a b c` 只有第一个生效，其余静默丢弃。
- prod 下 `opcache.validate_timestamps = 0`，发完代码要重载 php-fpm。
- `nginx.conf` 的 `client_max_body_size` 164M 与 php 的 `post_max_size` / `upload_max_filesize` 1024M 配套。

---

## 九、发布通道

- **主通道（CNB）**：push `main` 自动构建推送本仓库全部镜像到 `docker.cnb.cool/doc5/lnmp`
  （双架构），见 `.cnb.yml`。php5/php7（重编译内核，慢）与 php8/postgres16 拆多条 job 并行。
- **arm64 通道（CNB，本分支）**：push `arm` 产同名单架构 `linux/arm64` tag，原生 arm64 构建。
  刷完 arm64 侧如需恢复双架构，重跑一次 main。
- **备用通道（GitHub Actions）**：`.github/workflows/docker-image.yml` 把 `php*-fpm` 额外推到
  Docker Hub（`holmesian/php*-fpm`，仅 amd64），需要仓库 secret `DOCKER_HUB_PWD`。
  默认运行不依赖此通道，仅作镜像不可达时的兜底。

## License

见 [LICENSE](LICENSE)。
