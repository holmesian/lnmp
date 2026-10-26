# arm 分支：arm64 单架构产出通道

本分支 `arm` 是 main 的**降级单架构版**：目录结构、脚本、Dockerfile 全部与 main 一致，
唯一差别是**产出平台固定 linux/arm64**，用来在原生 arm64 节点上刷新 arm64 镜像。

## 与 main 的关系

| | main | arm |
|---|---|---|
| 产出平台 | `linux/amd64` + `linux/arm64`（双架构 manifest） | `linux/arm64`（单架构 index） |
| 用途 | 默认主通道 | arm64 原生构建 / 修复通道 |
| 镜像 tag | `php5` / `php7` / `php8` / `postgres16` | **同名** |

两条分支推同一个 tag，**单架构 index 会整份替换双架构 index**：

- arm 跑完 → 该 tag 只剩 arm64 那一份；
- main 再跑 → 双架构盖回来。

所以别在两条分支间来回触发，谁最后跑谁定形。arm64 侧刷完要恢复双架构，重跑 main 即可。

## 架构钉在哪

```
.cnb.yml：BUILD_PLATFORMS=linux/arm64（显式，不推导）
   ↑
build.sh：BUILD_PLATFORMS > BUILD_PLATFORM > 分支架构锁(arm -> linux/arm64) > uname -m
   ↑
Dockerfile：无架构假设
```

`build.sh` 的分支架构锁是兜底：CNB 上取 `CNB_BRANCH`，本地回退 git 当前分支，
命中 `arm` 就锁 `linux/arm64`。即使有人在 amd64 机器上手工跑 `./build.sh`，
也不会把 amd64 层推进 arm 的 tag。要越过它，显式给 `BUILD_PLATFORM(S)` —— 环境变量优先级更高。

## 本分支包含什么

与 main 同构，四类镜像都在：

| 目录 | tag | 内容 |
|---|---|---|
| `php5-fpm/` | `php5` | PHP 5.6.40，从官方源码重编译并打 PHP2Shell 补丁 |
| `php7-fpm/` | `php7` | PHP 7.4.33，同上（用官方 712e60f9ed 补丁原文） |
| `php8-fpm/` | `php8` | `php:8.4-fpm`（`ARG PHP_VERSION` 默认 8.4，**不得低于 8.4**） |
| `postgres16/` | `postgres16` | PostgreSQL 16 + pgvector + 内置 postgresql.conf |

早期本分支有 `php8-arm/` 这个分叉目录（8.2 基底、无国内源、无自检），已删除 ——
arm64 不需要单独一份 Dockerfile，`--platform` 就够了。

## 构建期自检（落位即判死）

arm64 是「源上有没有这个架构的包」最容易出问题的地方，四条自检都在构建期拦：

- **php8**：PHP 版本必须 ≥ 8.4（`PHP_VERSION` 是可被改掉的口子，退回 8.2 就丢了
  PHP2Shell 官方修复）；`max_multipart_body_parts` 必须存在；
  `session.upload_progress.enabled` 必须为 Off；`pdftotext` / `pdftoppm` 必须落位；
  `ext-curl` / `ext-pdo_pgsql` 必须加载。
- **php5 / php7**：源码 SHA256 校验、补丁落地校验（`zend_mm_safe_error_ex`）、
  编出来的二进制版本与关键扩展校验。
- **postgres16**：`/usr/share/postgresql/16/extension/vector.control` 必须存在
  （PGDG 源上缺 aarch64 包时会静默装空，只有校验能拦）、`postgresql.conf` 必须落在
  CMD 指定的路径。

## 用起来

```bash
# 拉 arm64 镜像（双架构 tag 在 arm 机器上会自动挑 arm64 层）
docker pull docker.cnb.cool/doc5/lnmp:php8

# 明确要看架构
docker buildx imagetools inspect docker.cnb.cool/doc5/lnmp:php8

# 本分支手工构建（已锁 arm64）
gitTOKEN=<token> ./build.sh php8-fpm
# 只要某几个目录
CNB_SKIP_DIRS=php5-fpm,php7-fpm ./build.sh
```

Apple Silicon / arm64 服务器上 `./init.sh` + `docker compose up -d` 走的仍是
`docker.cnb.cool/doc5/lnmp` 的同名 tag，无需任何额外配置。
