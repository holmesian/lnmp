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

push 到 `main` 会由 `.cnb.yml` 自动构建推送全部镜像；`.github/workflows/docker-image.yml`
是推 Docker Hub 的备用通道（仅 php*-fpm）。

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
php5-fpm/  php7-fpm/  php8-fpm/                   各版本 Dockerfile
postgres16/                                       postgres 镜像（Dockerfile + postgresql.conf，EAS-8371 迁移）
```

`init.sh` 生成物（已 gitignore）：`docker-compose.yml`、`etc/php/php.ini`、`etc/php/php-fpm.d/www.conf`。
