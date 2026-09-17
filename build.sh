#!/usr/bin/env bash
#
# 构建对应目录下的 Dockerfile 镜像并推送到 CNB 制品库
#
# 用法:
#   ./build.sh <Dockerfile目录> [镜像tag]
#
# 示例:
#   ./build.sh php7-fpm            # 推送到 ${CNB_DOCKER_REGISTRY}/${CNB_REPO_SLUG_LOWERCASE}:latest
#   ./build.sh php8 v1.2.3        # 自定义 tag
#
# 说明:
#   - 默认分支 master 构建 linux/amd64 镜像；arm 分支构建 linux/arm64 镜像。
#   - 在 CNB 流水线中无需手动 docker login，内置凭据会自动认证到 CNB 制品库；
#     本地手动构建时可设置 CNB_TOKEN / CNB_TOKEN_USER_NAME 进行登录。
#
set -euo pipefail

# ---------- 参数 ----------
CONTEXT_DIR="${1:?错误: 请指定 Dockerfile 所在目录，例如 ./build.sh php7-fpm}"
TAG="${2:-latest}"

DOCKERFILE="${CONTEXT_DIR}/Dockerfile"
if [ ! -f "${DOCKERFILE}" ]; then
  echo "错误: 未找到 ${DOCKERFILE}" >&2
  exit 1
fi

# ---------- CNB 镜像仓库地址 (由 CI 内置环境变量提供) ----------
REGISTRY="${CNB_DOCKER_REGISTRY:?未设置 CNB_DOCKER_REGISTRY 环境变量}"
REPO="${CNB_REPO_SLUG_LOWERCASE:?未设置 CNB_REPO_SLUG_LOWERCASE 环境变量}"
IMAGE="${REGISTRY}/${REPO}:${TAG}"

# ---------- 根据分支决定目标架构 ----------
# CNB 流水线内置 CNB_BRANCH；本地回退到 git 分支或当前机器架构
BRANCH="${CNB_BRANCH:-$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")}"
case "${BRANCH}" in
  arm*|ARM*) PLATFORM="linux/arm64" ;;
  *)         PLATFORM="linux/amd64" ;;
esac
# 允许通过环境变量覆盖目标架构
PLATFORM="${BUILD_PLATFORM:-${PLATFORM}}"

echo "==> 构建上下文 : ${CONTEXT_DIR}"
echo "==> Dockerfile : ${DOCKERFILE}"
echo "==> 目标镜像   : ${IMAGE}"
echo "==> 目标架构   : ${PLATFORM} (分支: ${BRANCH:-未知})"

# ---------- 登录 CNB 制品库 ----------
# CNB 流水线内置凭据可免登录；本地手动构建时通过令牌登录
if [ -n "${CNB_TOKEN:-}" ] && [ -n "${CNB_TOKEN_USER_NAME:-}" ]; then
  echo "==> 使用 CNB_TOKEN 登录 ${REGISTRY}"
  echo "${CNB_TOKEN}" | docker login "${REGISTRY}" -u "${CNB_TOKEN_USER_NAME}" --password-stdin
fi

# ---------- 构建并推送 ----------
# 若显式指定 BUILD_PLATFORM 且 buildx 可用，则使用 buildx 指定平台构建；
# 否则使用当前 runner 原生架构进行普通 docker build（master=amd64, arm=arm64）。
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

echo "==> 推送完成: ${IMAGE}"
