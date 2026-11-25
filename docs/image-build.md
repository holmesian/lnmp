# 镜像构建与发布

四个可构建目录，各自独立 Dockerfile，tag 由目录名推导：

| 目录 | 基础镜像 | tag | 用途 |
|---|---|---|---|
| `php5-fpm/` | 源码重编译 5.6.40（含 CVE-2026 补丁，`patches/`） | `php5` | 老项目兼容 |
| `php7-fpm/` | 源码重编译 7.4.33（含 CVE-2026 补丁，`patches/`） | `php7` | 老项目兼容 |
| `php8-fpm/` | `php:8.4-fpm`（`ARG PHP_VERSION` 可覆盖） | `php8` | 默认主版本 |
| `postgres16/` | `postgres:16` | `postgres16` | PG16 + pgvector + 内置 postgresql.conf |

另有 `php5-fpm/Dockerfile-with-xdebug`、`php7-fpm/Dockerfile-with-xdebug` 两个带 xdebug 的变体，
不属于 `build.sh` 的默认构建集合。

## build.sh

```bash
./build.sh                                   # 当前架构的全部镜像
./build.sh <目录>                             # 单个目录，tag 自动推导
./build.sh <目录> <tag>                       # 单个目录 + 自定义 tag
```

完整签名上方注释里都有，这里只讲行为：

1. **平台**：`BUILD_PLATFORMS` > `BUILD_PLATFORM` > `uname -m`。
2. **是否走 buildx**：多平台（含逗号）或目标平台与宿主不一致时自动走 `docker buildx build --push`；
   否则普通 `docker build` + `docker push`。
3. **认证**：`CNB_TOKEN` + `CNB_TOKEN_USER_NAME`（流水线内置）优先；
   其次 `gitTOKEN`（用户名默认 `cnb`，可用 `GIT_TOKEN_USER_NAME` 覆盖）。都没有则跳过登录——
   此时若 registry 需要认证，push 会失败。
4. **目标仓库**：`LNMP_REGISTRY` / `LNMP_REPO` 可覆盖，未覆盖时取 `CNB_DOCKER_REGISTRY` /
   `CNB_REPO_SLUG_LOWERCASE`（CNB 环境自带）。
5. **构建上下文**：`php5-fpm` / `php7-fpm` 的 Dockerfile 要 `COPY build-php-src.sh`，上下文按
   仓库根处理并用 `-f` 指定 Dockerfile（手工构建即 `docker build -f php7-fpm/Dockerfile -t php7 .`）；
   其余目录上下文即目录本身。
6. **`CNB_SKIP_DIRS`**：逗号分隔的目录名，整体跳过（如 `CNB_SKIP_DIRS=php5-fpm,php7-fpm`）。

镜像全名 = `${REGISTRY}/${REPO}:${TAG}`，本仓库默认即
`docker.cnb.cool/doc5/lnmp:php8` 这种形式。

### 示例

```bash
# 本地推到 CNB 制品库
gitTOKEN=xxxxx ./build.sh postgres16

# 在别的仓库的 CNB 开发环境里推本仓库镜像，避免落到当前仓库名下
LNMP_REGISTRY=docker.cnb.cool LNMP_REPO=doc5/lnmp gitTOKEN=xxxxx ./build.sh php8-fpm

# 只想本地打标签、不想推
docker build -t lnmp/php8:local ./php8-fpm
```

## 只做本地镜像

不需要 registry 和凭据。除了手写 `docker build`，也可以用 compose 的 build 段：

```bash
docker compose build php8-fpm
docker compose up -d php8-fpm
```

compose 模板中 `image:` 与 `build:` 同时存在时，`--build` 会构建并用构建结果替换 `image:` 指向的本地 tag。

## 构建参数

| 目录 | 参数 | 默认 | 说明 |
|---|---|---|---|
| `php5-fpm` | — | — | 无构建参数 |
| `php7-fpm` | `APT_MIRROR` | `mirrors.aliyun.com` | 改回官方源：`--build-arg APT_MIRROR=deb.debian.org` |
| `php8-fpm` | `PHP_VERSION` | `8.4` | 官方修复版分支下限；`< 8.4` 构建期直接判死（PHP2Shell 无修复） |
| `php8-fpm` | `APT_MIRROR` | `mirrors.aliyun.com` | 同上 |
| `postgres16` | — | — | pgvector 走 PGDG 源 |

## 镜像是怎么搭出来的

### php8-fpm

1. 切 APT 源。Debian trixie 起是 DEB822 格式 `sources.list.d/debian.sources`，
   Dockerfile 里两个路径都尝试替换，别只 sed 老路径。
2. apt 装编译依赖 + `poppler-utils`，`docker-php-ext-install` 装核心扩展，
   pecl 装 `redis` / `imagick` / `mongodb`（**每次只装一个**，见下）。
3. 构建期自检：`pdftotext` / `pdftoppm` 必须落位，`ext-curl` / `ext-pdo_pgsql` 必须加载，
   缺任何一个直接 `exit 1`——这类缺失在运行期表现为晦涩的 `command not found`
   或 composer 的 `Problem 1`，故落位即判死。
4. PHP2Shell 自检：PHP 版本必须 ≥ 8.4（`PHP_VERSION` 可被 `--build-arg` 改掉，退回 8.2
   就丢了官方修复），且 `max_multipart_body_parts` 必须存在。
   （`session.upload_progress.enabled` 在官方 8.4 上仍是 On，不作判死条件——它的利用路径
   正是本 CVE 修掉的那条内存超限清理路径。）
   `pecl install mongodb` 另带三次退避重试：pecl 元数据偶发瞬时失败，不该让整条构建红。
5. 装 composer，packagist 指向 `mirrors.aliyun.com/composer`（`packagist.phpcomposer.com` 已停同步）。

### php7-fpm / php5-fpm

两个版本都已 EOL，PHP2Shell（CVE-2026-109618/109619）没有官方修复版，所以镜像改成
**从 php.net 官方源码重编译**，扩展也从同一份补丁后源码树编出来：

1. `build-php-src.sh` 下载官方源码并按公布的 SHA256 校验，打 `patches/` 里的补丁后按
   官方 docker-library 的 configure 参数重编 php-fpm，再把补丁后的源码树回填成
   `docker-php-ext-*` 用的 `php.tar.xz`。
2. 构建期两道校验：补丁未落地即失败、编出来的二进制版本/关键扩展不对即失败。
3. 其余扩展安装同 php8，另加 `mcrypt`。

补丁行为变化（worker 直接 `_exit(1)`、`session.upload_progress` 关闭等）见
[README 的安全一节](../README.md#七安全php2shellcve-2026-109618--cve-2026-109619)。

老版本的 PECL REST 元数据部分已下线 (`does not have REST info xml`)，所以
`mcrypt-1.0.3`、`redis-5.1.1`、`imagick-3.4.4` 改为 `https://pecl.php.net/get/<file>.tgz` 直链安装。
PECL 安装器不认 `https://` 直链本身，需要剥成 `pecl.php.net/get/<file>` 形式——
写法和踩坑都留在 Dockerfile 注释里。

> **`pecl install a b c` 是无效写法**：只有第一个参数被当作包，其余静默丢弃。
> 表现为 `docker-php-ext-enable redis` 报 `'redis' does not exist`。必须一次一个。

### postgres16

- 基于 `postgres:16`，从 PGDG 源装 `postgresql-16-pgvector`。
- 密钥用 armored 文件直下（`ACCC4CF8.asc`）+ `signed-by=`，不用 `gpg --dearmor`
  ——buildkit 下 gpg 打不开 `/dev/tty` 会断管。
- `postgresql.conf` 构建期 COPY 到 `/etc/postgresql/postgresql.conf`，CMD 用
  `-c config_file=...` 显式启用（官方镜像源码构建在 `/usr/local/pgsql`，不读该路径）。
- 为什么不挂载：sibling daemon 场景下 `docker run -v` 的源路径在宿主机解析，
  仓库里的 conf 只存在于构建容器内，bind mount 行不通。
- 构建期自检：`$(pg_config --sharedir)/extension/vector.control` 必须存在、
  `postgresql.conf` 必须落在 CMD 指定的 `/etc/postgresql/postgresql.conf`。
  扩展目录用 `pg_config` 定位而不写死——官方镜像是源码构建（`/usr/local/share/postgresql`），
  PGDG 的 deb 按 Debian 布局装到 `/usr/share/postgresql/16`，写死哪条都会在另一种布局上误判。
  PGDG 源上缺某架构的包时 apt 会静默装个空壳（arm64 的 aarch64 包尤其要判），只有校验能拦。

## 发布

### CNB（主通道）

`.cnb.yml`：

`main` 分支三条 job 并行，各跑一次 `build.sh`，用 `CNB_SKIP_DIRS` 互斥目录；
三条 job 产出的都是**双架构 manifest**（amd64 + arm64 一份 tag）：

| 分支 | job | 命令 |
|---|---|---|
| `main` | php5（双架构） | `BUILD_PLATFORMS=linux/amd64,linux/arm64 CNB_SKIP_DIRS=php7-fpm,php8-fpm,postgres16 ./build.sh` |
| `main` | php7（双架构） | `BUILD_PLATFORMS=linux/amd64,linux/arm64 CNB_SKIP_DIRS=php5-fpm,php8-fpm,postgres16 ./build.sh` |
| `main` | php8 / postgres16（双架构） | `BUILD_PLATFORMS=linux/amd64,linux/arm64 CNB_SKIP_DIRS=php5-fpm,php7-fpm ./build.sh` |
| `arm` | php5（arm64 单架构） | `BUILD_PLATFORMS=linux/arm64 CNB_SKIP_DIRS=php7-fpm,php8-fpm,postgres16 ./build.sh` |
| `arm` | php7（arm64 单架构） | `BUILD_PLATFORMS=linux/arm64 CNB_SKIP_DIRS=php5-fpm,php8-fpm,postgres16 ./build.sh` |
| `arm` | php8 / postgres16（arm64 单架构） | `BUILD_PLATFORMS=linux/arm64 CNB_SKIP_DIRS=php5-fpm,php7-fpm ./build.sh` |

`arm` 分支推的是**同名 tag 的单架构 index**，会整份覆盖 main 的双架构 index；
arm64 侧刷完要恢复双架构，重跑一次 main。详见 [arm-branch.md](arm-branch.md)。

- 拆三条的原因：php5/php7 要重编译内核，amd64 单镜像 15~25 分钟，arm64 走 QEMU 模拟
  编译要慢数倍，两个合在一条 job 里会逼近 4h 上限、且一处失败全挂。目录清单仍只由
  `build.sh` 维护。
- 只在 push 时触发，不挂 PR——全量构建太重。
- `timeout: 4h` 同时放大「无输出超时」与「Job 最长执行」：
  php5/php7 的源码重编译 + pecl 编译段有长时间无输出窗口，不声明会被误杀；
  arm64 那份还要过 QEMU 模拟编译。
- 历史坑（EAS-8371 收口时修）：早先是「分支即架构」（main 推 amd64、arm 分支推 arm64、
  tag 同名）。单架构 index 后推的整份覆盖先推的，arm 分支自身又跑不起来（停在
  `5cceeb7`，连续两次 error），arm64 一度完全取不到。故改 main 单分支出双架构：
  一个 tag 只有一个生产者，不会互相覆盖。arm 分支已不再承担产出职责。

### GitHub Actions（备用通道，仅 amd64）

`.github/workflows/docker-image.yml` 把 `php*-fpm` 额外推到 Docker Hub
（`holmesian/php5-fpm` / `php7-fpm` / `php8-fpm`，`:latest`，仅 amd64），作为镜像不可达时的兜底。
默认运行不依赖此通道（默认镜像来自 `docker.cnb.cool/doc5/lnmp`）。
触发：push `main` / `arm`，或手动 `workflow_dispatch`。需要 secret `DOCKER_HUB_PWD`。

它不构建 postgres16，也不产 arm 镜像——需要这些请走 CNB。

## 排障

| 症状 | 原因 / 处理 |
|---|---|
| apt 卡住几十分钟 | 官方源不可达，确认使用了 `APT_MIRROR` 默认值；公司网络下改成内网源 |
| `does not have REST info xml` | 老版本 pecl 元数据下线，改用 `get` 直链（本仓库已改） |
| `error: '<ext>' does not exist` | `pecl install` 多包写法，拆成逐个安装 |
| 构建到一半 `FATAL: pdftoppm 未落入...` | poppler-utils 装失败或被 `apt-get purge --auto-remove` 误删，看上面的 apt 段 |
| `FATAL: ext-pdo_pgsql 未加载` | 基础镜像变更或扩展安装段失败，比对 `php -m` 输出 |
| `no matching manifest for linux/arm64` | 该 tag 缺 arm64 那份：确认是双架构 manifest（`docker buildx imagetools inspect`），否则先在本机构建 |
| push 报 401/403 | 未登录或令牌无权限：流水线用内置凭据，本地用 `gitTOKEN=...` |
| 推到错误仓库 | 设置了 `LNMP_REPO` 之外的仓库；显式 `LNMP_REPO=doc5/lnmp` |
| arm 机器上跑得很慢 | 大概率在用 amd64 镜像走模拟，`docker image inspect` 看 `Architecture` |
