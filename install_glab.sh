#!/usr/bin/env bash
set -euo pipefail

# 1. 权限与架构检查
if [[ $EUID -ne 0 ]]; then
  SUDO="sudo"
else
  SUDO=""
fi

ARCH_RAW=$(uname -m)
case "$ARCH_RAW" in
  x86_64|amd64)
    ARCH="amd64"
    ;;
  aarch64|arm64)
    ARCH="arm64"
    ;;
  *)
    echo "错误: 不支持的系统架构 ($ARCH_RAW)"
    exit 1
    ;;
esac

# 2. 检查依赖 (curl / jq 非必需，使用 grep/sed 即可解析)
if ! command -v curl >/dev/null 2>&1; then
  echo "正在安装 curl..."
  $SUDO apt-get update -qq && $SUDO apt-get install -y -qq curl ca-certificates
fi

# 3. 从 GitLab 官方 API 获取最新版本号 (project_id: 34675721)
echo "正在查询 glab 最新版本..."
API_URL="https://gitlab.com/api/v4/projects/34675721/releases/permalink/latest"
TAG_NAME=$(curl -fsSL "$API_URL" | grep -oE '"tag_name"\s*:\s*"v[^"]+"' | head -n 1 | sed -E 's/.*"v([^"]+)".*/\1/')

if [[ -z "$TAG_NAME" ]]; then
  echo "错误: 无法获取最新版本号，请检查网络连接。"
  exit 1
fi

DEB_FILE="glab_${TAG_NAME}_linux_${ARCH}.deb"
DOWNLOAD_URL="https://gitlab.com/gitlab-org/cli/-/releases/v${TAG_NAME}/downloads/${DEB_FILE}"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# 4. 下载并安装 .deb 包
echo "正在下载 ${DEB_FILE}..."
curl -fL --progress-bar "$DOWNLOAD_URL" -o "${TMP_DIR}/${DEB_FILE}"

echo "正在安装 glab v${TAG_NAME}..."
$SUDO apt-get install -y "${TMP_DIR}/${DEB_FILE}"

# 5. 验证安装结果
echo "----------------------------------------"
glab --version
echo "glab 安装完成！"
