#!/usr/bin/env bash
#
# 构建 php-fpm / postgres 镜像并推送到 CNB 制品库
#
# 用法:
#   ./build.sh                      # 构建当前架构下的【全部】镜像（php*-fpm + postgres16）并推送
#   ./build.sh <目录>                # 仅构建指定目录（镜像 tag 由目录名推导，如 php7-fpm -> php7）
#   ./build.sh <目录> [tag]          # 指定目录并显式指定 tag
#
# 镜像地址: ${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}:<tag>
#   - 默认 tag 由目录名推导：php5-fpm -> php5，php7-fpm -> php7，php8-fpm -> php8，
#     postgres16 -> postgres16（PG 大版本目录，目录名即 tag，EAS-8371）。
#   - postgres16 tag 与 docker-compose.yml.sample 的默认 postgres 镜像取值
#     （${PG16_IMAGE:-docker.cnb.cool/doc5/lnmp:postgres16}）保持一致。
#
# 目标架构（三层优先级，高者胜）:
#       BUILD_PLATFORMS=linux/amd64,linux/arm64   # 多平台（buildx 多架构 manifest）
#       BUILD_PLATFORM=linux/arm64                # 单个平台
#       ARCH_LOCK（按分支）：arm 分支锁 linux/arm64，其余分支不锁
#       当前机器架构（uname -m）
#   - arch_lock(): arm 分支是「arm 单架构产出通道」（arm 分支的 .cnb.yml 以
#     BUILD_PLATFORMS=linux/arm64 覆盖，此处只是兜底，防手工执行时按宿主架构产错架构，
#     把 amd64 层推进 arm 的分支 tag）。CNB_BRANCH 优先，本地回退 git 当前分支。
#     想在该分支上产别的架构时显式给 BUILD_PLATFORM(S) 即可，环境变量优先级更高。
#   - 请求平台与宿主架构不一致（或指定了多平台）时自动走 buildx。
#
# 构建上下文:
#   - php5-fpm / php7-fpm 的 Dockerfile 要用仓库根的 build-php-src.sh（自编译内核打
#     CVE-2026-109618/109619 补丁），故对这两个目录的上下文上提到仓库根，用 -f 指定
#     Dockerfile；其余目录（php8-fpm / postgres16）上下文即目录本身，与原先一致。
#
# 认证:
#   - 在 CNB 流水线中无需手动 docker login，内置凭据会自动认证到 CNB 制品库；
#     设置了 CNB_TOKEN / CNB_TOKEN_USER_NAME 时以该内置凭据登录（流水线路径，保持原样）。
#   - 本地「制作并推送」（EAS-8371）：导出 gitTOKEN 作为密钥登录 docker.cnb.cool
#     （用户名与内置凭据同口径取 cnb，可用 GIT_TOKEN_USER_NAME 覆盖）。
#     两个令牌都在时 CNB_TOKEN 优先（流水线内置凭据路径不变）；只想要 gitTOKEN 时
#     可 `env -u CNB_TOKEN -u CNB_TOKEN_USER_NAME gitTOKEN=<token> ./build.sh ...`。
#
# 环境变量 CNB_SKIP_DIRS（逗号分隔）可整体跳过已由其它 job 产出的目录，例如
# .cnb.yml 把 php5/php7 与 php8/postgres 拆成两条 job 并行时：
#   CNB_SKIP_DIRS=php5-fpm,php7-fpm ./build.sh    # 只构建 php8-fpm + postgres16
#
# 仓库地址覆盖:
#   - 流水线内由 CNB 内置环境变量提供；在其它仓库的 CNB 开发环境里本地推送本仓库镜像时，
#     用 LNMP_REGISTRY / LNMP_REPO 显式覆盖（如 LNMP_REPO=doc5/lnmp），避免落到当前
#     开发环境所属仓库名下。
#
set -euo pipefail

# ---------- CNB 镜像仓库地址 (由 CI 内置环境变量提供，可显式覆盖) ----------
REGISTRY="${LNMP_REGISTRY:-${CNB_DOCKER_REGISTRY:?未设置 CNB_DOCKER_REGISTRY 环境变量}}"
REPO="${LNMP_REPO:-${CNB_REPO_SLUG_LOWERCASE:?未设置 CNB_REPO_SLUG_LOWERCASE 环境变量}}"

# ---------- 目标架构：按当前机器架构决定，允许环境变量覆盖 ----------
HOST_RAW="$(uname -m)"
case "${HOST_RAW}" in
  aarch64|arm64) HOST_ARCH="arm64" ;;
  x86_64|amd64)  HOST_ARCH="amd64" ;;
  *)             HOST_ARCH="amd64" ;;
esac

# 分支架构锁：arm 分支只产 linux/arm64（见上方「目标架构」注释）
arch_lock() {
  local branch="${CNB_BRANCH:-}"
  if [ -z "${branch}" ]; then
    branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  fi
  case "${branch}" in
    arm|arm/*) echo "linux/arm64" ;;
    *)         echo "" ;;
  esac
}
ARCH_LOCK="$(arch_lock)"

# 优先级: BUILD_PLATFORMS > BUILD_PLATFORM > ARCH_LOCK > 当前机器架构
if [ -n "${BUILD_PLATFORMS:-}" ]; then
  PLATFORMS="${BUILD_PLATFORMS}"
elif [ -n "${BUILD_PLATFORM:-}" ]; then
  PLATFORMS="${BUILD_PLATFORM}"
elif [ -n "${ARCH_LOCK}" ]; then
  PLATFORMS="${ARCH_LOCK}"
else
  PLATFORMS="linux/${HOST_ARCH}"
fi

# 判断是否需要 buildx（多平台，或请求平台与宿主架构不一致）
NEED_BUILDX=0
case "${PLATFORMS}" in
  *,*) NEED_BUILDX=1 ;;
esac
if [ "${NEED_BUILDX}" -eq 0 ] && ! printf '%s' "${PLATFORMS}" | tr -d ' ' | grep -q "${HOST_ARCH}"; then
  NEED_BUILDX=1
fi

echo "宿主架构: ${HOST_RAW} (${HOST_ARCH})   目标平台: ${PLATFORMS}${ARCH_LOCK:+（分支架构锁）}"
echo "镜像仓库: ${REGISTRY}/${REPO}"

# ---------- 登录 CNB 制品库 ----------
# CNB 流水线内置凭据可免登录；本地手动构建时通过令牌登录。
# 两条路径互斥执行，优先 CNB_TOKEN（流水线内置凭据路径保持不变）；
# 未设置 CNB_TOKEN 而导出了 gitTOKEN 时，走 gitTOKEN 登录（本地制作并推送，EAS-8371）。
if [ -n "${CNB_TOKEN:-}" ] && [ -n "${CNB_TOKEN_USER_NAME:-}" ]; then
  echo "==> 使用 CNB_TOKEN 登录 ${REGISTRY}"
  echo "${CNB_TOKEN}" | docker login "${REGISTRY}" -u "${CNB_TOKEN_USER_NAME}" --password-stdin >/dev/null
elif [ -n "${gitTOKEN:-}" ]; then
  echo "==> 使用 gitTOKEN 登录 ${REGISTRY}"
  echo "${gitTOKEN}" | docker login "${REGISTRY}" -u "${GIT_TOKEN_USER_NAME:-cnb}" --password-stdin >/dev/null
fi

# ---------- 由目录名推导镜像 tag ----------
# php5-fpm -> php5 ; php7-fpm -> php7 ; php8-fpm -> php8（去掉 -fpm 后缀）
# postgres16 -> postgres16（PG 大版本目录：目录名即 tag，EAS-8371；
#   与 docker-compose.yml.sample 的 ${PG16_IMAGE:-docker.cnb.cool/doc5/lnmp:postgres16} 对齐）
tag_from_dir() {
  local d="$1"
  case "$d" in
    *-fpm)     d="${d%-fpm}" ;;
    postgres*) ;;   # 目录名即 tag
    *)         echo "警告: 目录 ${d} 不匹配既定命名（php*-fpm / postgres*），按原名作为 tag" >&2 ;;
  esac
  echo "${d}"
}

# ---------- 构建并推送单个目录 ----------
build_one() {
  local CONTEXT_DIR="$1"
  local TAG="${2:-}"
  local DOCKERFILE="${CONTEXT_DIR}/Dockerfile"
  local CTX="."

  if [ ! -f "${DOCKERFILE}" ]; then
    echo "==> 跳过（无 Dockerfile）: ${CONTEXT_DIR}" >&2
    return 0
  fi
  [ -z "${TAG}" ] && TAG="$(tag_from_dir "${CONTEXT_DIR}")"
  local IMAGE="${REGISTRY}/${REPO}:${TAG}"

  # php5/php7 需要仓库根的 build-php-src.sh（Dockerfile 里 COPY 的），上下文只能是仓库根
  case "${CONTEXT_DIR}" in
    php5-fpm|php7-fpm) CTX="." ;;
    *)                 CTX="${CONTEXT_DIR}" ;;
  esac

  echo
  echo "==> [${CONTEXT_DIR}] 构建 ${IMAGE}（上下文 ${CTX}）"
  echo "==> 目标平台: ${PLATFORMS}"

  if [ "${NEED_BUILDX}" -eq 1 ]; then
    if ! docker buildx version >/dev/null 2>&1; then
      echo "错误: 需要 buildx 才能构建 ${PLATFORMS}，当前环境不可用" >&2
      exit 1
    fi
    docker buildx build \
      --platform "${PLATFORMS}" \
      --file "${DOCKERFILE}" \
      --tag "${IMAGE}" \
      --push \
      "${CTX}"
  else
    docker build --file "${DOCKERFILE}" --tag "${IMAGE}" "${CTX}"
    docker push "${IMAGE}"
  fi
  echo "==> 完成: ${IMAGE}"
}

# ---------- 入口 ----------
# 切到仓库根（脚本所在目录）：构建上下文 . 与 Dockerfile 里的相对 COPY 路径都以它为基准，
# 从其它目录调用（如 bash ../build.sh）时相对路径会落空。
cd "$(dirname "${BASH_SOURCE[0]}")"

if [ $# -ge 1 ]; then
  build_one "$1" "${2:-}"
else
  echo "==> 未指定目录，构建 ${PLATFORMS} 下的全部镜像（php*-fpm + postgres16）"
  shopt -s nullglob
  DIRS=( php*/ postgres*/ )
  shopt -u nullglob
  COUNT=0
  for d in "${DIRS[@]}"; do
    d="${d%/}"
    [ -f "${d}/Dockerfile" ] || continue
    case ",${CNB_SKIP_DIRS:-}," in
      *",${d},"*) echo "==> 按 CNB_SKIP_DIRS 跳过: ${d}" >&2; continue ;;
    esac
    COUNT=$((COUNT + 1))
    build_one "${d}" ""
  done
  if [ "${COUNT}" -eq 0 ]; then
    echo "错误: 未找到任何包含 Dockerfile 的构建目录" >&2
    exit 1
  fi
  echo
  echo "==> 全部 ${COUNT} 个镜像已构建并推送完成"
fi
