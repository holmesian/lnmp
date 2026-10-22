# lnmp

nginx + php8/7/5-fpm + postgresql（mysql 可选）+ redis 的 Docker 开发环境。

一个仓库同时管三件事：

- **跑起来**：`init.sh` 交互式生成 `docker-compose.yml` 与 php 配置，一条命令拉起整栈。
- **用起来**：站点、PHP 参数、dev/prod 形态都按模板管理，配置纳入版本库。
- **发镜像**：`build.sh` 本地或流水线构建 php-fpm / postgres 镜像，推送 CNB 制品库，x86 与 arm 同一套代码。

## 目录

```
init.sh / build.sh / docker-compose.yml.sample   生成器、镜像构建、compose 模板
.env.sample                                      环境变量样例
etc/nginx/                                       nginx 主配置 + conf.d 站点
etc/php/                                         php.ini 与 www.conf 的 base/dev/prod 模板
php5-fpm/  php7-fpm/  php8-fpm/                  各版本 Dockerfile（php5/php7 含 patches/，内核源码重编译）
build-php-src.sh                                 php5/php7 的内核编译脚本（官方源码 + CVE-2026 补丁）
postgres16/                                      postgres 镜像（Dockerfile + postgresql.conf，内置 pgvector）
docs/                                            多架构、镜像构建、配置与排障
.cnb.yml / .github/workflows/                    CNB 流水线（主）/ GitHub Docker Hub 备份通道
```

`init.sh` 生成物（已 gitignore）：`docker-compose.yml`、`etc/php/php.ini`、`etc/php/php-fpm.d/www.conf`。

---

## 一、快速开始

```bash
git clone https://cnb.cool/doc5/lnmp.git   # 或 https://github.com/holmesian/lnmp.git
cd lnmp

cp .env.sample .env         # 改路径与密码
./init.sh                   # 选 PHP 版本 / 组件 / 环境（dev | prod）
docker compose up -d        # 首次会按当前架构构建 php-fpm 镜像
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

> 前置条件：Docker 20.10+ 且装了 compose v2 插件（`docker compose`，不是 `docker-compose`）。
> 跨架构构建还需要 buildx（`docker buildx version` 能跑即可，Docker Desktop 自带）。

---

## 二、选架构：x86 / arm 怎么用

**结论先说：同一份代码、同一个目录、同一个 tag，架构由「在哪台机器上构建」决定。**

| 你的机器 | 本地 `docker compose up -d` | 用制品库镜像 |
|---|---|---|
| x86_64（Intel/AMD、普通云主机） | 直接可用，`build.sh` 默认产 `linux/amd64` | 同一个 tag（制品库是双架构 manifest），docker 自动挑 |
| arm64（Apple Silicon、鲲鹏、Graviton） | 直接可用，`build.sh` 默认产 `linux/arm64` | 同一个 tag（制品库是双架构 manifest），docker 自动挑 |
| x86 机器上要跑 arm 镜像（或反过来） | 必须用 buildx 交叉构建，见下 | 同上，无需额外处理 |

### 1. 本地自建（最省事，推荐个人开发）

不用关心架构。compose 模板里 php-fpm / postgresql 都带 `build:` 上下文，
`docker compose up -d --build` 按本机架构现建现用。

```bash
docker compose up -d --build php8-fpm
docker compose up -d --build postgresql
```

### 2. 用制品库镜像（多机部署 / 免构建）

镜像地址：`docker.cnb.cool/doc5/lnmp:<tag>`，tag 由目录名推导：

| 目录 | tag |
|---|---|
| `php5-fpm/` | `php5` |
| `php7-fpm/` | `php7` |
| `php8-fpm/` | `php8` |
| `postgres16/` | `postgres16` |

```bash
# 拉哪个架构由 docker 按当前机器自动挑（镜像为多架构 manifest 时）
docker pull docker.cnb.cool/doc5/lnmp:php8
docker pull docker.cnb.cool/doc5/lnmp:postgres16

# 想明确指定架构
docker pull --platform linux/amd64 docker.cnb.cool/doc5/lnmp:php8
docker pull --platform linux/arm64 docker.cnb.cool/doc5/lnmp:php8

# 看某个 tag 到底有哪些架构
docker buildx imagetools inspect docker.cnb.cool/doc5/lnmp:php8
```

要拉私有制品库，先登录：`docker login docker.cnb.cool -u cnb`（密码用 gitTOKEN）。

compose 侧用变量覆盖默认镜像即可（`.env` 里写，别改生成物）：

```ini
PHP8_IMAGE=docker.cnb.cool/doc5/lnmp:php8
PG16_IMAGE=docker.cnb.cool/doc5/lnmp:postgres16
```

### 3. 一条命令要两种架构都给（混合集群）

产多架构 manifest，同一个 tag 底下同时挂 amd64 与 arm64：

```bash
BUILD_PLATFORMS=linux/amd64,linux/arm64 ./build.sh
```

这样 `docker pull <image>:php8` 在两边的机器上都不用加 `--platform`。

### 4. 流水线里怎么发

`.cnb.yml` 在 `main` 分支上出**双架构 manifest**：

- `main` 分支 push → 两条 job 各跑 `BUILD_PLATFORMS=linux/amd64,linux/arm64 ./build.sh`
  （用 `CNB_SKIP_DIRS` 互斥目录），同一个 tag 底下同时挂 amd64 与 arm64。

早先是「分支即架构」（main 产 amd64、arm 分支产 arm64、tag 同名）：单架构 index
后推的整份覆盖先推的，arm 分支自身又跑不起来，arm64 一度完全取不到（EAS-8371 收口
时改为双架构）。arm 分支已不再承担产出职责。
细节与踩坑：[docs/multi-arch.md](docs/multi-arch.md)。

### 5. Apple Silicon 的坑

Docker Hub 上 `holmesian/php8-fpm:latest` 是历史遗留的 amd64 镜像，在 M 系列上会被
模拟执行（慢，且个别扩展行为异常）。本机开发请给自建镜像单独打标签：

```ini
# .env
PHP8_IMAGE=holmesian/php8-fpm:arm64
```

`init.sh` 检测到当前不是 CNB 环境时，默认给的是 `holmesian/php*-fpm:latest` 并附带
`build:` 段——只要带 `--build` 就会用本机构建结果覆盖，不会被远端 amd64 版本坑到。

---

## 三、制作镜像

主脚本 `build.sh`，行为可预测：**没指定平台就按当前机器架构来**。

```bash
./build.sh                                  # 当前架构的全部镜像（php*-fpm + postgres16）
./build.sh php8-fpm                         # 只构建 php8（tag 由目录名推导 → php8）
./build.sh php7-fpm php74                   # 目录 + 自定义 tag
./build.sh postgres16                       # 只构建 postgres16（tag 即目录名）
CNB_SKIP_DIRS=php5-fpm,php7-fpm ./build.sh  # 跳过指定目录（.cnb.yml 用它把活拆到两条 job）

BUILD_PLATFORM=linux/amd64 ./build.sh       # 强制平台（宿主不同则自动走 buildx）
BUILD_PLATFORMS=linux/amd64,linux/arm64 ./build.sh   # 多架构 manifest
```

### 认证

| 场景 | 做法 |
|---|---|
| CNB 流水线 | 无需手动登录，内置凭据自动认证 |
| 本机/其它环境手动推 | `gitTOKEN=<token> ./build.sh postgres16`，脚本自动 `docker login docker.cnb.cool` |

在别的仓库的 CNB 开发环境里推本仓库镜像，显式指定目标，避免落到当前仓库名下：

```bash
LNMP_REGISTRY=docker.cnb.cool LNMP_REPO=doc5/lnmp gitTOKEN=<token> ./build.sh php8-fpm
```

### 只构建本地镜像，不推送

不需要 CNB 凭据，直接用 compose 的 build 段，或手写 `docker build`：

```bash
docker build -t lnmp/php8:local ./php8-fpm
docker build -t lnmp/postgres16:local ./postgres16

# 换 PHP 小版本（php8 支持 --build-arg，已验证 8.4）
docker build --build-arg PHP_VERSION=8.2 -t lnmp/php8:82 ./php8-fpm
```

### 扩展集合

`gd bcmath zip pdo_mysql pdo_pgsql pgsql opcache mysqli intl redis imagick mongodb`（php8；
php7/php5 按各自 Dockerfile 为准，多一个 `mcrypt`），另含基础镜像内置的
`curl / mbstring / xml / dom / json / openssl`，php8 额外装了 `poppler-utils`（PDF 抽取）。
含 composer（packagist 走 mirrors.aliyun.com）。

### xdebug 版本

`php5-fpm/Dockerfile-with-xdebug`、`php7-fpm/Dockerfile-with-xdebug` 是带 xdebug 的变体，
用 `-f` 指定：

```bash
docker build -f php7-fpm/Dockerfile-with-xdebug -t lnmp/php7:xdebug ./php7-fpm
```

### postgres 镜像

`postgres16/` 基于 `postgres:16`，镜像内装了 pgvector，并把 `postgresql.conf` 烘进
`/etc/postgresql/postgresql.conf`，由 CMD 的 `-c config_file=...` 显式启用。
单独 `docker run` 时走这份配置；`docker compose` 里的 `command:` 会整体取代 CMD，参数请在 compose 里写。

php5 / php7 的构建上下文是**仓库根**（Dockerfile 要 `COPY build-php-src.sh`），手工构建时别漏：

```bash
docker build -f php7-fpm/Dockerfile -t php7 .     # 不是 ./php7-fpm
```

完整的构建/推送/发布流程、参数表与排障：[docs/image-build.md](docs/image-build.md)。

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

dev / prod 形态切换：重跑 `./init.sh` 选对应环境。prod 下数据库与 redis 不对外暴露端口、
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
| `PHP5_IMAGE` / `PHP7_IMAGE` / `PHP8_IMAGE` | 覆盖对应版本 php-fpm 镜像 |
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

配置项逐条解释与常见故障：[docs/configuration.md](docs/configuration.md)

---

## 六、默认栈

| 组件 | 镜像 | dev 端口 |
|---|---|---|
| nginx | `nginx:stable-alpine` | 80 |
| php-fpm | `php8-fpm/Dockerfile`（基于 `php:8.4-fpm`） | 9000（仅容器网络） |
| postgresql | `postgres16/Dockerfile`（基于 `postgres:16`，内置 pgvector + postgresql.conf） | 5432 |
| redis | `redis:7-alpine` | 6379 |
| mysql | `mysql:8.0` | 3306（**可选，默认不启用**） |

---

## 七、安全：PHP2Shell（CVE-2026-109618 / CVE-2026-109619）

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

补丁带来的行为变化（官方补丁同款，业务侧需知）：

- 内存超限或分配溢出时，worker 直接 `_exit(1)`，不再走 Fatal error 流程：
  `register_shutdown_function`、输出缓冲回调**不再执行**，错误只进 php-fpm 日志 ——
  需要 `catch_workers_output = yes` 才看得到。FPM 会自动拉起新 worker，后续请求正常。
  换句话说：以前靠 shutdown 回调做的兜底收尾（写崩溃日志、回滚事务、清理临时文件）
  在这类错误上不会再跑，别把它当唯一保险。
- `session.upload_progress` 功能被关闭。
- 新增 `max_multipart_body_parts`，默认 `max_input_vars + max_file_uploads`，超出部分丢弃并告警。
- multipart 分段头只保留 `Content-Disposition` / `Content-Type`，重复的忽略。

---

## 八、容易踩的点

- **构建卡在 apt 几十分钟**：官方 `deb.debian.org` 在部分网络下不可达。Dockerfile 默认用
  `mirrors.aliyun.com`，`--build-arg APT_MIRROR=deb.debian.org` 可改回。trixie 起 Debian 改用
  DEB822 格式 `sources.list.d/debian.sources`，别再 sed 老路径。
- **php-fpm 的 `listen` 以 `zz-docker.conf` 为准**：官方镜像里它排序晚于 `www.conf`，
  会覆盖你写的值。nginx 与 php-fpm 是不同容器，必须监听 `0.0.0.0`，否则 502。
- **postgres 的配置别挂载到 `/etc/postgresql/postgresql.conf`**：官方镜像是源码构建
  （`/usr/local/pgsql`），不读 Debian 打包路径；本仓库改为构建期 COPY 进镜像。挂载只会盖掉镜像内文件。
- **compose 的 `command:` 会整体取代镜像 CMD**，postgres 参数覆盖一律写在那里。
- **pecl 一次只认一个包**：`pecl install a b c` 只有第一个生效，其余静默丢弃（CI 已按此修正）。
- prod 下 `opcache.validate_timestamps = 0`，发完代码要重载 php-fpm。
- `nginx.conf` 的 `client_max_body_size` 164M 与 php 的 `post_max_size` / `upload_max_filesize` 1024M 配套。
- 从旧 MySQL 环境迁上来：默认不启 mysql，需要时在 `./init.sh` 里选 `y`（PHP 侧 `pdo_mysql` 仍保留）。

---

## 九、发布与备份通道

- **主通道（CNB）**：push `main` / `arm` 分支自动构建推送本仓库全部镜像，见 `.cnb.yml`。
  php5/php7（要重编译内核，慢）与 php8/postgres16 分成两条 job 并行，各跑一次 `build.sh`
  并用 `CNB_SKIP_DIRS` 互斥目录。不挂 PR 触发——php7 单架构要跑约 20 分钟，PR 阶段只做配置走查。
- **备份通道（GitHub Actions）**：`.github/workflows/docker-image.yml` 把 `php*-fpm` 推到
  Docker Hub（`holmesian/php<版本>-fpm`，仅 amd64）。需要仓库 secret `DOCKER_HUB_PWD`。

## License

见 [LICENSE](LICENSE)。
