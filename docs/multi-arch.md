# 多架构：x86 / arm 怎么共用这套环境

本仓库是**单分支统一结构**：`php5-fpm` / `php7-fpm` / `php8-fpm` / `postgres16`
四个目录同时服务 amd64 与 arm64，没有 `php8-fpm-arm64` 这种分叉目录。
架构差异只在「构建那一刻」体现。

## 1. 决定架构的三层

从下往上，谁能拍板：

```
Dockerfile（无架构假设，只有 apt 源与编译参数）
   ↑
build.sh：BUILD_PLATFORMS > BUILD_PLATFORM > uname -m（宿主架构）
   ↑
.cnb.yml：main 分支钉 linux/amd64，arm 分支钉 linux/arm64
```

所以：

- 本机 `./build.sh` → 本机是什么架构就产什么架构。
- 想产别的架构 → 显式给 `BUILD_PLATFORM`，`build.sh` 自动切到 buildx。
- 流水线 → `.cnb.yml` 已按分支钉死，不会因 runner 节点异构偶尔产错架构。

## 2. 三种取用方式

### 2.1 本地构建（default）

compose 模板里 php-fpm 与 postgresql 都带 `build:` 上下文（仅在非 CNB 环境下由
`init.sh` 生成），因此：

```bash
docker compose up -d --build        # 按本机架构构建，镜像留在本地
```

不需要 registry、不需要凭据。适合个人机器与离线环境。

### 2.2 拉制品库镜像（单一架构 tag）

`docker.cnb.cool/doc5/lnmp` 下的 tag：

| tag | 内容 |
|---|---|
| `php5` | PHP 5.6-fpm |
| `php7` | PHP 7.4-fpm |
| `php8` | PHP 8.4-fpm |
| `postgres16` | PostgreSQL 16 + pgvector |

按分支产出：`main` 分支产 amd64 那份，`arm` 分支产 arm64 那份，**同名 tag**。
也就是说 `:php8` 这个 tag 在某个时刻只指向一个架构——由最近一次推送决定。

这种模式下，取镜像要看清是哪一份：

```bash
docker buildx imagetools inspect docker.cnb.cool/doc5/lnmp:php8
# 输出里 Platforms 只有一种，说明是单架构 tag

docker pull --platform linux/arm64 docker.cnb.cool/doc5/lnmp:php8
```

> 单架构 tag 的兼容性靠 docker 的报错兜底：架构不匹配时 pull 会直接失败
> （`no matching manifest for linux/arm64`），不会静默跑到模拟层。

### 2.3 多架构 manifest（推荐给混合集群）

一次构建，一个 tag 同时挂两个架构：

```bash
BUILD_PLATFORMS=linux/amd64,linux/arm64 ./build.sh
# 或只发某一个组件
BUILD_PLATFORMS=linux/amd64,linux/arm64 ./build.sh php8-fpm php8
```

之后 x86 机器与 arm 机器 `docker pull` 同一个 tag，docker 自动挑对应层，无需 `--platform`。

代价：buildx 多平台构建在 QEMU 模拟下跑另一架构，php7/php5 的 pecl 编译段会明显变慢
（单架构约 20 分钟，交叉构建更久）。`.cnb.yml` 的 stage `timeout: 4h` 就是为此留的余量。

## 3. 各架构下的已知差异

| 项 | amd64 | arm64 | 说明 |
|---|---|---|---|
| php5 / php7 的 imagick / mcrypt / redis | 走 `pecl.php.net/get/<file>.tgz` 直链 | 同 | pecl 的 REST 元数据对这些老版本已下线，直链仍可用 |
| php8 的 poppler-utils | apt 装 | 同 | 构建期自检 `pdftotext` / `pdftoppm` 落位，缺了直接 fail |
| postgres16 的 pgvector | PGDG apt 源 | 同 | 用 armored key 直下，避免 buildkit 下 gpg 打不开 `/dev/tty` |
| APT 源 | `mirrors.aliyun.com` | 同 | 部分网络下官方源不可达，apt 会挂几十分钟 |
| 时区 / locale | Asia/Shanghai / C | 同 | 镜像内统一 |

结论：**行为一致，只有构建耗时不同**。arm64 上首次构建会比 x86 慢一些，
构建缓存（`--cache-from` / buildx cache）预热后差别不大。

## 4. Apple Silicon 注意事项

- Docker Desktop for Mac 默认跑 arm64 容器，`uname -m` 在容器内是 `aarch64`，
  `build.sh` 会产 `linux/arm64`，符合预期。
- Docker Hub 的 `holmesian/php8-fpm:latest` 是历史 amd64 镜像。不显式 `--build` 时
  compose 会拉它，然后走模拟层，表现为「慢 + 偶发扩展异常」。
  本机开发在 `.env` 里指定自建 tag（如 `PHP8_IMAGE=holmesian/php8-fpm:arm64`）即可避开。
- 需要在本机产 amd64 镜像给 x86 服务器用时：

```bash
BUILD_PLATFORM=linux/amd64 ./build.sh php8-fpm php8
# buildx 会自动启用 QEMU 模拟；首次需要 binfmt：
docker run --privileged --rm tonistiigi/binfmt --install all
```

## 5. 校验清单

新机器接入时按顺序确认：

```bash
uname -m                                                  # 宿主架构
docker buildx version                                     # 有 buildx
docker buildx ls                                          # 有当前平台 builder
./build.sh php8-fpm && docker images | grep php8          # 本地构建通路
docker run --rm docker.cnb.cool/doc5/lnmp:php8 php -v     # 制品库通路
docker run --rm docker.cnb.cool/doc5/lnmp:php8 php -m | tr '\n' ' '   # 扩展是否齐
docker run --rm docker.cnb.cool/doc5/lnmp:postgres16 psql --version
```
