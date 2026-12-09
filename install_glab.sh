#!/usr/bin/env bash
# 若被 sh/dash 调用，自动切换到 bash 执行
if [ -z "${BASH_VERSION:-}" ]; then
  exec bash "$0" "$@"
fi
set -euo pipefail

# ==========================================
# 模块 1：检查并安装 glab
# ==========================================
install_glab() {
  if command -v glab >/dev/null 2>&1; then
    echo "✓ 检测到已安装 glab ($(glab --version | head -n 1))，跳过安装步骤。"
    return 0
  fi

  echo "未检测到 glab，准备开始安装..."
  local SUDO=""
  if [[ $EUID -ne 0 ]]; then
    SUDO="sudo"
  fi

  local ARCH_RAW ARCH
  ARCH_RAW=$(uname -m)
  case "$ARCH_RAW" in
    x86_64|amd64) ARCH="amd64" ;;
    aarch64|arm64) ARCH="arm64" ;;
    *)
      echo "错误: 不支持的系统架构 ($ARCH_RAW)"
      exit 1
      ;;
  esac

  if ! command -v curl >/dev/null 2>&1; then
    echo "正在安装 curl..."
    $SUDO apt-get update -qq && $SUDO apt-get install -y -qq curl ca-certificates
  fi

  echo "正在查询 glab 最新版本..."
  local API_URL="https://gitlab.com/api/v4/projects/34675721/releases/permalink/latest"
  local TAG_NAME
  TAG_NAME=$(curl -fsSL "$API_URL" | grep -oE '"tag_name"\s*:\s*"v[^"]+"' | head -n 1 | sed -E 's/.*"v([^"]+)".*/\1/')

  if [[ -z "$TAG_NAME" ]]; then
    echo "错误: 无法获取最新版本号，请检查网络或代理设置。"
    exit 1
  fi

  local DEB_FILE="glab_${TAG_NAME}_linux_${ARCH}.deb"
  local DOWNLOAD_URL="https://gitlab.com/gitlab-org/cli/-/releases/v${TAG_NAME}/downloads/${DEB_FILE}"
  local TMP_DIR
  TMP_DIR=$(mktemp -d)
  trap 'rm -rf "$TMP_DIR"' EXIT

  echo "正在下载 ${DEB_FILE}..."
  curl -fL --progress-bar "$DOWNLOAD_URL" -o "${TMP_DIR}/${DEB_FILE}"

  echo "正在安装 glab v${TAG_NAME}..."
  $SUDO apt-get install -y "${TMP_DIR}/${DEB_FILE}"
  echo "✓ glab v${TAG_NAME} 安装完成！"
}

# ==========================================
# 模块 2：交互式管理模式
# ==========================================
manage_glab() {
  while true; do
    echo ""
    echo "=========================================="
    echo "         glab 实例与凭证管理菜单"
    echo "=========================================="
    echo "  1. 查看当前登录与配置状态 (auth status)"
    echo "  2. 新增 / 登录 GitLab 实例凭证"
    echo "  3. 删除已保存的 GitLab 实例凭证"
    echo "  4. 设置实例通信协议 (HTTP / HTTPS) 及 TLS 校验"
    echo "  5. 设置默认主机 (Default Host)"
    echo "  6. 测试实例 API 连通性"
    echo "  0. 退出"
    echo "=========================================="
    read -rp "请选择操作 [0-6]: " CHOICE

    case "$CHOICE" in
      1)
        echo -e "\n--- 当前认证状态 ---"
        glab auth status || true
        echo -e "\n--- 当前默认主机 ---"
        glab config get host 2>/dev/null || echo "未设置默认主机"
        ;;

      2)
        echo -e "\n--- 新增 GitLab 实例凭证 ---"
        read -rp "请输入 GitLab 地址 (例如 192.168.101.180:18008，勿带 http://): " HOST
        HOST=${HOST#http://}
        HOST=${HOST#https://}
        HOST=${HOST%/}

        if [[ -z "$HOST" ]]; then
          echo "地址不能为空。"
          continue
        fi

        read -rp "请选择协议 [1: http, 2: https] (默认 1): " PROTO_CHOICE
        if [[ "$PROTO_CHOICE" == "2" ]]; then
          PROTO="https"
        else
          PROTO="http"
        fi

        read -rsp "请输入 Access Token (输入时屏幕不显示): " TOKEN
        echo ""
        if [[ -z "$TOKEN" ]]; then
          echo "Token 不能为空。"
          continue
        fi

        echo "$TOKEN" | glab auth login --hostname "$HOST" --stdin
        glab config set api_protocol "$PROTO" --host "$HOST"
        glab config set git_protocol "$PROTO" --host "$HOST"

        if [[ "$PROTO" == "https" ]]; then
          read -rp "是否为自签名证书，需要跳过 TLS 校验? [y/N]: " SKIP_TLS
          if [[ "$SKIP_TLS" =~ ^[Yy]$ ]]; then
            glab config set skip_tls_verify true --host "$HOST"
          fi
        fi

        read -rp "是否将 $HOST 设为默认主机? [Y/n]: " SET_DEFAULT
        if [[ ! "$SET_DEFAULT" =~ ^[Nn]$ ]]; then
          glab config set host "$HOST"
        fi

        echo -e "\n✓ 配置已写入，正在验证登录状态："
        glab auth status --hostname "$HOST" || true
        ;;

      3)
        echo -e "\n--- 删除 GitLab 实例凭证 ---"
        glab auth status || true
        echo ""
        read -rp "请输入要注销/删除的实例地址 (例如 192.168.101.180:18008): " DEL_HOST
        if [[ -z "$DEL_HOST" ]]; then
          echo "未输入地址，已取消。"
          continue
        fi
        glab auth logout --hostname "$DEL_HOST" || true
        echo "✓ 已尝试移除 $DEL_HOST 的登录凭证。"
        ;;

      4)
        echo -e "\n--- 修改实例通信协议 (HTTP / HTTPS) ---"
        read -rp "请输入目标主机地址 (例如 192.168.101.180:18008): " CFG_HOST
        if [[ -z "$CFG_HOST" ]]; then
          echo "地址不能为空。"
          continue
        fi

        read -rp "请选择目标协议 [1: http, 2: https]: " P_SEL
        if [[ "$P_SEL" == "1" ]]; then
          glab config set api_protocol http --host "$CFG_HOST"
          glab config set git_protocol http --host "$CFG_HOST"
          echo "✓ 已将 $CFG_HOST 的 API 与 Git 协议设为 http。"
        elif [[ "$P_SEL" == "2" ]]; then
          glab config set api_protocol https --host "$CFG_HOST"
          glab config set git_protocol https --host "$CFG_HOST"
          read -rp "是否跳过自签名证书 TLS 校验? [y/N]: " TLS_SEL
          if [[ "$TLS_SEL" =~ ^[Yy]$ ]]; then
            glab config set skip_tls_verify true --host "$CFG_HOST"
          else
            glab config set skip_tls_verify false --host "$CFG_HOST"
          fi
          echo "✓ 已将 $CFG_HOST 的 API 与 Git 协议设为 https。"
        else
          echo "无效选项。"
        fi
        ;;

      5)
        echo -e "\n--- 设置默认主机 ---"
        read -rp "请输入要设为默认的主机地址 (例如 192.168.101.180:18008): " DEF_HOST
        if [[ -n "$DEF_HOST" ]]; then
          glab config set host "$DEF_HOST"
          echo "✓ 默认主机已设置为: $DEF_HOST"
        fi
        ;;

      6)
        echo -e "\n--- 测试 API 连通性 ---"
        read -rp "请输入要测试的主机地址 (留空则使用默认主机): " TEST_HOST
        if [[ -n "$TEST_HOST" ]]; then
          glab api user --hostname "$TEST_HOST" || true
        else
          glab api user || true
        fi
        ;;

      0)
        echo "退出管理模式。"
        exit 0
        ;;

      *)
        echo "无效选项，请输入 0 到 6 之间的数字。"
        ;;
    esac
  done
}

# ==========================================
# 主流程入口
# ==========================================
install_glab
manage_glab
