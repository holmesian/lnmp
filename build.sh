#!/usr/bin/env bash
#
# 构建 php-fpm 镜像并推送到 CNB 制品库
#
# 用法:
#   ./build.sh                 # 构建当前架构下的【全部】 php*-fpm 镜像并推送
#   ./build.sh <目录>           # 仅构建指定目录（镜像 tag 由目录名推导，如 php7-fpm -> php7）
#   ./build.sh <目录> [tag]     # 指定目录并显式指定 tag
#
# 镜像地址: ${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}:<tag>
#   - 默认 tag 由目录名推导：php5-fpm -> php5，php7-fpm -> php7，php8-fpm/php8-arm -> php8
#
# 说明:
#   - 默认分支 main 构建 linux/amd64 镜像；arm 分支构建 linux/arm64 镜像。
#   - 在 CNB 流水线中无需手动 docker login，内置凭据会自动认证到 CNB 制品库；
#     本地手动构建时可设置 CNB_TOKEN / CNB_TOKEN_USER_NAME 进行登录。
#
set -euo pipefail

# ---------- CNB 镜像仓库地址 (由 CI 内置环境变量提供) ----------
REGISTRY="${CNB_DOCKER_REGISTRY:?未设置 CNB_DOCKER_REGISTRY 环境变量}"
REPO="${CNB_REPO_SLUG_LOWERCASE:?未设置 CNB_REPO_SLUG_LOWERCASE 环境变量}"

# ---------- 根据分支决定目标架构 ----------
# CNB 流水线内置 CNB_BRANCH；本地回退到 git 分支或当前机器架构
BRANCH="${CNB_BRANCH:-$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")}"
case "${BRANCH}" in
  arm*|ARM*) PLATFORM="linux/arm64" ;;
  *)         PLATFORM="linux/amd64" ;;
esac
# 允许通过环境变量覆盖目标架构
PLATFORM="${BUILD_PLATFORM:-${PLATFORM}}"

# ---------- 登录 CNB 制品库 ----------
# CNB 流水线内置凭据可免登录；本地手动构建时通过令牌登录
if [ -n "${CNB_TOKEN:-}" ] && [ -n "${CNB_TOKEN_USER_NAME:-}" ]; then
  echo "==> 使用 CNB_TOKEN 登录 ${REGISTRY}"
  echo "${CNB_TOKEN}" | docker login "${REGISTRY}" -u "${CNB_TOKEN_USER_NAME}" --password-stdin >/dev/null
fi

# ---------- 由目录名推导镜像 tag ----------
# php5-fpm -> php5 ; php7-fpm -> php7 ; php8-fpm -> php8 ; php8-arm -> php8
tag_from_dir() {
  local d="${1%-fpm}"   # 去掉 -fpm
  d="${d%-arm}"         # 去掉 -arm
  echo "${d}"
}

# ---------- 构建并推送单个目录 ----------
build_one() {
  local CONTEXT_DIR="$1"
  local TAG="${2:-}"
  local DOCKERFILE="${CONTEXT_DIR}/Dockerfile"

  if [ ! -f "${DOCKERFILE}" ]; then
    echo "==> 跳过（无 Dockerfile）: ${CONTEXT_DIR}" >&2
    return 0
  fi
  [ -z "${TAG}" ] && TAG="$(tag_from_dir "${CONTEXT_DIR}")"
  local IMAGE="${REGISTRY}/${REPO}:${TAG}"

  echo
  echo "==> [${CONTEXT_DIR}] 构建 ${IMAGE}"
  echo "==> 目标架构: ${PLATFORM} (分支: ${BRANCH:-未知})"

  if [ -n "${BUILD_PLATFORM:-}" ] && docker buildx version >/dev/null 2>&1; then
    docker buildx build \
      --platform "${BUILD_PLATFORM}" \
      --file "${DOCKERFILE}" \
      --tag "${IMAGE}" \
      --push \
      "${CONTEXT_DIR}"
  else
    docker build --file "${DOCKERFILE}" --tag "${IMAGE}" "${CONTEXT_DIR}"
    docker push "${IMAGE}"
  fi
  echo "==> 完成: ${IMAGE}"
}

# ---------- 入口 ----------
if [ $# -ge 1 ]; then
  build_one "$1" "${2:-}"
else
  echo "==> 未指定目录，构建当前架构(${PLATFORM})下的全部 php-fpm 镜像"
  shopt -s nullglob
  DIRS=( php*/ )
  shopt -u nullglob
  COUNT=0
  for d in "${DIRS[@]}"; do
    d="${d%/}"
    [ -f "${d}/Dockerfile" ] || continue
    COUNT=$((COUNT + 1))
    build_one "${d}" ""
  done
  if [ "${COUNT}" -eq 0 ]; then
    echo "错误: 未找到任何包含 Dockerfile 的 php 目录" >&2
    exit 1
  fi
  echo
  echo "==> 全部 ${COUNT} 个镜像已构建并推送完成"
fi
