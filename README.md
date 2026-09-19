# lnmp

nginx + php8-fpm/php7-fpm/php5-fpm + postgresql（mysql 可选） + redis 的 Docker 开发环境。

**单分支统一结构**：`php8-fpm` 目录同时服务 `linux/amd64` 与 `linux/arm64`，目标架构由构建时所在机器决定，
不再维护 amd64 / arm64 两条并行分支。

## 快速开始

```bash
git clone https://cnb.cool/doc5/lnmp.git   # 或 https://github.com/holmesian/lnmp.git
cd lnmp

cp .env.sample .env      # 按需修改路径与密码
./init.sh                # 交互式选择 PHP 版本 / 组件 / 运行环境
docker compose up -d     # 首次会按当前架构构建 php-fpm 镜像
```

Apple Silicon 上 `docker compose up -d` 会用 compose 文件里的 `build:` 段落本地构建 arm64 镜像，
无需额外参数；首次构建需要编译 PHP 扩展，耗时较长。

## 默认栈

| 组件 | 镜像 | 端口（dev） | 说明 |
|---|---|---|---|
| nginx | `nginx:stable-alpine` | 80 | 站点根目录容器内为 `/www` |
| php-fpm | 由 `php8-fpm/Dockerfile` 构建，基于 `php:8.4-fpm` | 9000（仅容器网络） | 见下方扩展列表 |
| postgresql | `postgres:16` | 5432 | prod 环境不对外暴露端口 |
| redis | `redis:7-alpine` | 6379 | |
| mysql | `mysql:8.0` | 3306 | **可选组件，`init.sh` 默认不启用** |

`php8-fpm` 已内置扩展：`gd` `bcmath` `zip` `pdo_mysql` `pdo_pgsql` `pgsql` `opcache` `mysqli` `intl`
`redis` `imagick` `mongodb`，并附带 composer。

PHP 版本可通过 build arg 覆盖：`docker build --build-arg PHP_VERSION=8.2 ./php8-fpm`。

Dockerfile 默认把 APT 源切到国内镜像（`mirrors.aliyun.com`），可用
`--build-arg APT_MIRROR=deb.debian.org` 改回官方源。原因见「备注与常见坑」。

## 目录结构

```
.cnb.yml                          CNB 流水线（push main 时构建并推送镜像）
.github/workflows/docker-image.yml 备用 CI：推送到 Docker Hub
build.sh                          构建并推送 php-fpm 镜像到 CNB 制品库
init.sh                           交互式生成 docker-compose.yml 与各项配置
docker-compose.yml.sample         compose 源模板（由 init.sh 参考生成 docker-compose.yml）
etc/
  nginx/                          nginx 主配置 + conf.d 站点配置
  php/
    php.ini.base / .dev / .prod         php.ini 模板
    php-fpm.d/www.conf.base / .dev / .prod   php-fpm 进程池模板
  my.cnf, my.cnf.orig             仅在使用可选 mysql 组件时才被挂载
php5-fpm/ php7-fpm/ php8-fpm/     各版本镜像的 Dockerfile
```

`init.sh` 的生成物（已加入 `.gitignore`）：`docker-compose.yml`、`etc/php/php.ini`、
`etc/php/php-fpm.d/www.conf`。
`etc/nginx/conf.d/*.conf` 站点配置（如 `ty.conf`、`typecho.conf`）纳入版本管理，不会被覆盖；
兜底的默认站点（`server_name _`）直接写在 `etc/nginx/nginx.conf` 中。

## 关键设计

### 1. 单分支统一（amd64 / arm64）

`build.sh` 不再按分支判断架构，而是取当前机器架构：

```bash
./build.sh                                              # 构建当前架构的全部 php*-fpm 镜像并推送
./build.sh php8-fpm php8                                # 仅构建指定目录 / 指定 tag
BUILD_PLATFORM=linux/amd64 ./build.sh                   # 强制单平台（跨架构时自动走 buildx）
BUILD_PLATFORMS=linux/amd64,linux/arm64 ./build.sh       # 多架构 manifest
```

镜像地址为 `${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}:<tag>`，
tag 由目录名推导：`php5-fpm -> php5`、`php7-fpm -> php7`、`php8-fpm -> php8`。

### 2. `fastcgi_pass php-fpm:9000` 与 PHP 版本解耦

php-fpm 服务在 compose 里额外挂了 `php-fpm` 网络别名，因此站点配置统一写
`fastcgi_pass php-fpm:9000;`，切换 PHP 版本（php5/7/8）时**不需要改任何 nginx 配置**。

### 3. 本地自建镜像用独立标签

Docker Hub 上 `holmesian/php8-fpm:latest` 是 amd64 镜像。为避免在 Apple Silicon 上误用，
本地自建后用 `PHP8_IMAGE` 指定独立标签：

```bash
# .env
PHP8_IMAGE=holmesian/php8-fpm:arm64
```

不设置该变量时默认用 `holmesian/php8-fpm:latest`。

## PHP 配置模板（dev / prod）

`etc/php` 采用「公共模板 + 环境差异化」：`init.sh` 按所选环境拼接 `base + dev|prod` 生成最终配置，
后者覆盖前者的同名指令。**请改模板文件，不要改生成结果。**

```
etc/php/php.ini.base            + etc/php/php.ini.dev|prod        ->  etc/php/php.ini
etc/php/php-fpm.d/www.conf.base + etc/php/php-fpm.d/www.conf.dev|prod -> etc/php/php-fpm.d/www.conf
```

| 参数 | dev | prod |
|---|---|---|
| `display_errors` / `expose_php` | On / On | Off / Off |
| `error_log` | `/dev/stderr`（docker logs 直达） | `/var/log/php/php_errors.log` |
| `memory_limit` | -1 | 1026M |
| `max_execution_time` / `max_input_time` | 7200 / -1 | 1200 / 1024 |
| `opcache.validate_timestamps` | 1（改代码即时生效） | 0（需重载 php-fpm） |
| `disable_functions` | 不限制 | `exec,passthru,system,...` |
| `pm.max_children` | 10 | 50 |
| `pm.max_requests` | 0 | 1000 |
| `request_terminate_timeout` | 未设置 | 1300s（> max_execution_time） |
| `clear_env` | no | yes |

> `prod` 的 `memory_limit` / `request_terminate_timeout` 同时出现在
> `php.ini.prod` 与 `www.conf.prod` 中，两处需保持一致：php-fpm 池里的
> `php_admin_value[memory_limit]` 优先级更高，会覆盖 php.ini。

切换环境：重新执行 `./init.sh` 并选择对应环境。

## 备注与常见坑

- **构建卡在 `apt-get install` 不动 / 耗时几十分钟**：多半是官方 `deb.debian.org`
  在部分网络下不可达或极慢（实测本机 5s 失败、国内镜像 0.3~0.8s）。
  Dockerfile 里已默认切到 `mirrors.aliyun.com`，可用 `--build-arg APT_MIRROR=` 覆盖。
  另注意 **Debian trixie（`php:8.4-fpm` 的基底）已改用 DEB822 格式**
  `/etc/apt/sources.list.d/debian.sources`，老式 `/etc/apt/sources.list` 已不存在 ——
  只 sed 后者会**静默不生效**，这是旧写法在新基底上失效的原因。
- **PostgreSQL 参数用 `-c` 覆盖**：官方 `postgres` 镜像为源码构建（安装到 `/usr/local/pgsql`），
  并不读取 Debian 打包路径 `/etc/postgresql/postgresql.conf` —— 把配置文件挂到该路径**不会生效**。
  本项目通过 compose 里 `command: postgres -c key=value ...` 传入覆盖项，
  未覆盖的参数沿用镜像默认值；日志默认走 stderr，`docker logs postgresql` 可直接查看。
- **`LOGROOT` 必须存在**：`www.conf` 的 `slowlog` 写入容器内 `/var/log/php/`（对应 `.env` 的 `LOGROOT`），
  目录不存在会导致 php-fpm 启动失败。
- **php-fpm 必须监听 `0.0.0.0:9000`**：nginx 与 php-fpm 是不同容器，
  监听 `127.0.0.1` 会让 nginx 连不进去并返回 502。
  注意官方 php-fpm 镜像内置的 `/usr/local/etc/php-fpm.d/zz-docker.conf` 里有 `listen = 9000`，
  且按文件名排序**晚于** `www.conf`，会覆盖 `www.conf` 中的 `listen` 取值 —— 排查 `listen` 问题时别只看 `www.conf`。
- **生产环境 `opcache.validate_timestamps = 0`**：发布新代码后需重载 php-fpm：

  ```bash
  docker compose exec php8-fpm kill -USR2 1
  ```

- `nginx.conf` 中 `client_max_body_size` 为 164M，与 `php.ini.base` 的
  `post_max_size` / `upload_max_filesize`（1024M）配套，用于大文件上传与数据库导入。
- 容器内网站根目录为 `/www`。

## 从 MySQL 迁移到 PostgreSQL

本仓库当前默认栈为 PostgreSQL。若从旧的 MySQL 版本迁移上来：

1. `.env` 中的 `MYSQLDATA` / `MYSQLPORT` / `MYSQLPASWD` 已不再需要（`init.sh` 默认不生成 mysql 服务）。
2. 需要保留 MySQL 时，在 `init.sh` 的「启用 mysql ?」处选 `y`，或在 `docker-compose.yml.sample`
   中取消 mysql 段的注释。
3. Dockerfile 同时保留 `pdo_mysql` 与 `pdo_pgsql`，PHP 侧两者都可用。
