#!/usr/bin/env bash
set -euo pipefail
{

# One-click Rose (Bud protocol) server deployment & FlClash profile generator for Linux.
# Pairs with lincheuk/FlClash (v0.9.7-pre.1+ / Concord core).

DEFAULT_REPO="BitrateLLC/Rose"
DEFAULT_SOURCE_REPO="https://github.com/lincheuk/Rose.git"
DEFAULT_INSTALL_DIR="/usr/local/bin/Rose"
SELF_URL="${BUD_SCRIPT_URL:-https://raw.githubusercontent.com/lincheuk/FlClash/deploy/deploy-bud.sh}"
SERVICE_NAME="rose"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
SYMLINK_PATH="/usr/local/bin/rose"
BUD_SYMLINK="${BUD_SYMLINK_PATH:-/usr/local/bin/bud}"
HELPER_SYMLINK="${ROSE_BUD_SYMLINK_PATH:-/usr/local/bin/rose-bud}"
SYSCTL_FILE="/etc/sysctl.d/99-rose-bud.conf"
MIN_GLIBC_MAJOR=2
MIN_GLIBC_MINOR=35

ACTION=""
REPO="${ROSE_REPO:-${DEFAULT_REPO}}"
SOURCE_REPO="${ROSE_SOURCE_REPO:-${DEFAULT_SOURCE_REPO}}"
VERSION="${ROSE_VERSION:-}"
INSTALL_DIR="${ROSE_INSTALL_DIR:-${DEFAULT_INSTALL_DIR}}"
INSTALL_DIR="${INSTALL_DIR%/}"
LOCAL_FILE="${ROSE_LOCAL_FILE:-}"
FROM_SOURCE=0

APPEARANCE="${BUD_APPEARANCE:-stealth}"
LISTEN_IP="${BUD_LISTEN_IP:-}"
PUBLIC_HOST="${BUD_HOST:-}"
PORT="${BUD_PORT:-443}"
HOP_PORTS="${BUD_HOP_PORTS:-20000-20015}"
CONGESTION="${BUD_CC:-auto}"
UP_MBPS="${BUD_UP_MBPS:-}"
DOWN_MBPS="${BUD_DOWN_MBPS:-}"
QUIC_POLICY="${BUD_QUIC:-auto}"
CLIENT_CIPHER="${BUD_CIPHER:-}"
USER_NAME="${BUD_USER_NAME:-flclash}"
NODE_NAME="${BUD_NODE_NAME:-}"

CERT_PATH="${BUD_CERT:-}"
CERT_KEY_PATH="${BUD_CERT_KEY:-}"
SELF_SIGNED=0
CERT_PIN=""
SNI="${BUD_SNI:-}"
SITE_DIR="${BUD_SITE_DIR:-}"
AUTH_PATH="${BUD_AUTH_PATH:-}"
TCP_FALLBACK=1

RUN_USER="${ROSE_USER:-}"
RUN_GROUP="${ROSE_GROUP:-}"
YES_MODE=0
HAS_CLI_OPTIONS=0
HAS_DEPLOY_FLAGS=0
FORCE_CONFIG=0
SKIP_BINARY_INSTALL=0
PURGE=0
KEEP_CONFIG=0
NO_ROOT="${ROSE_NO_ROOT:-0}"
NO_SYSTEMD="${ROSE_NO_SYSTEMD:-0}"
NO_START="${ROSE_NO_START:-0}"
NO_FIREWALL="${ROSE_NO_FIREWALL:-0}"
NO_SYSCTL="${ROSE_NO_SYSCTL:-0}"
SKIP_GLIBC_CHECK=0

ADD_USER_NAME=""
DEL_USER_NAME=""
SET_CC_MODE=""
ADD_USER_SEND_MBPS=""
ORIG_ARGS=()

TMP_DIR=""
DOWNLOADED_ARCHIVE=""

if [[ -t 1 ]]; then
  C_RED='\033[0;31m'
  C_GREEN='\033[0;32m'
  C_YELLOW='\033[0;33m'
  C_BLUE='\033[0;34m'
  C_CYAN='\033[0;36m'
  C_BOLD='\033[1m'
  C_RESET='\033[0m'
else
  C_RED=''
  C_GREEN=''
  C_YELLOW=''
  C_BLUE=''
  C_CYAN=''
  C_BOLD=''
  C_RESET=''
fi

info()  { printf "%b[INFO]%b %s\n" "${C_BLUE}" "${C_RESET}" "$*"; }
ok()    { printf "%b[OK]%b   %s\n" "${C_GREEN}" "${C_RESET}" "$*"; }
warn()  { printf "%b[WARN]%b %s\n" "${C_YELLOW}" "${C_RESET}" "$*" >&2; }
err()   { printf "%b[ERR]%b  %s\n" "${C_RED}" "${C_RESET}" "$*" >&2; }
die()   { err "$*"; exit 1; }

cleanup() {
  if [[ -n "${TMP_DIR}" && -d "${TMP_DIR}" ]]; then
    rm -rf "${TMP_DIR}"
  fi
}
trap cleanup EXIT

refresh_paths() {
  BIN_PATH="${INSTALL_DIR}/rose"
  HELPER_PATH="${INSTALL_DIR}/deploy-bud.sh"
  CONFIG_FILE="${INSTALL_DIR}/config.json"
  FLCLASH_YAML="${INSTALL_DIR}/flclash-bud.yaml"
  CLIENT_INFO_FILE="${INSTALL_DIR}/client-info.txt"
  DEFAULT_CERT_DIR="${INSTALL_DIR}/certs"
  DEFAULT_SITE_DIR="${INSTALL_DIR}/site"
}
refresh_paths

need_cmd() {
  command -v "$1" >/dev/null 2>&1
}

usage() {
  cat <<'EOF'
Rose Bud 一键部署与管理脚本（服务端 rose + FlClash 客户端配置生成）

用法:
  bud                       直接进入交互式管理面板（在非 root 下将自动调用 sudo）
  bud [ACTION] [OPTIONS]    直接执行指定子命令
  sudo bash deploy-bud.sh [ACTION] [OPTIONS]

动作 (ACTION):
  menu | manage | panel    打开交互式管理面板（输入 bud 时的默认交互行为）
  install                  部署或更新 Bud 服务端，生成密钥、服务端 config.json、
                           FlClash 配置与 bud:// 分享链接（管道安装时的默认动作）
  upgrade                  install 的别名（保留已有 config.json，除非传 --force-config）
  update                   更新 rose 服务端二进制与 bud 管理脚本（保留配置）
  reconfig                 交互式或按参数重新生成密钥与 config.json
  set-cc MODE              原地切换拥塞控制（auto/bbr/cubic），保留密钥与分享链接，
                           旧链接无需重新导入
  show | link              打印已生成的 bud:// 分享链接与 FlClash YAML 路径（含终端二维码）
  users | list-users       列出所有已配置用户及其专属 bud:// 分享链接
  add-user [name]          向现有 config.json 新增一位 Bud 用户并输出其专属 bud:// 链接
  del-user [name]          从 config.json 删除指定用户（别名 rm-user，至少保留 1 位用户）
  del-config               停止服务并删除服务端与客户端配置文件/密钥（保留 rose 程序，
                           别名 rm-config / clean-config）
  check                    使用 rose check 校验当前 config.json
  status                   查看 systemd 服务状态
  start                    启动 rose systemd 服务
  stop                     停止 rose systemd 服务
  logs                     实时跟踪 rose 服务日志
  restart                  重启 rose 服务
  uninstall                停止服务并卸载 rose（交互下会询问是否删配置；加 --purge 直接全删）
  purge                    彻底删除 rose 服务、二进制以及全部配置/证书（等价 uninstall --purge）

部署选项:
  -y, --yes                非交互模式，直接使用参数或默认值完成部署
  --appearance MODE        外观模式: stealth（默认，无特征隐身 + 0-RTT + 端口跳跃）
                           或 h3（标准 HTTPS/HTTP3 站点伪装）
  --host HOST              公网 IP 或域名（默认自动探测公网 IP）
  -p, --port PORT          主监听 UDP 端口（h3 模式同时作 HTTPS TCP 回落端口，默认 443）
  --listen IP              绑定地址（默认 0.0.0.0，公网为纯 IPv6 时默认 ::）
  --hop-ports PORTS        stealth 附加跳跃端口/范围（默认 20000-20015；传 off 关闭）
  --cc MODE                拥塞控制: auto（默认，网络干净时用 bbr 不限速；客户端测到
                           下行丢包时声明速率，服务端改为不因丢包降速；旧客户端为 bbr）、
                           bbr、brutal（固定速率）或 cubic
  --up-mbps N              Brutal 上行带宽（Mbps，默认在 brutal 下为 50）
  --down-mbps N            Brutal 下行带宽（Mbps，默认在 brutal 下为 100）
  --quic POLICY            隧道内 443 UDP/QUIC 策略: auto（默认）、block 或 tunnel
  --cipher CIPHER          客户端加密套件: aes 或 chacha（默认留空自动选择）
  --user-name NAME         初始用户名（默认 flclash）
  --name NODE_NAME         FlClash 节点显示名称（默认 bud-<host>）
  --send-mbps N            （仅 add-user 在 brutal 下）单用户下行速率上限（Mbps）

HTTP/3 外观 (--appearance h3) 选项:
  --self-signed            使用 openssl 生成自签 ECDSA 证书并自动输出证书 SHA-256 指纹 pin
  --cert FILE              PEM 证书链路径（如 Let's Encrypt fullchain.pem）
  --cert-key FILE          PEM 私钥路径（如 privkey.pem）
  --sni NAME               TLS SNI 域名（自签默认随 --host 或 cdn.example.com）
  --site-dir DIR           伪装静态站点目录（默认 <dir>/site，自动生成 index.html）
  --auth-path PATH         H3 认证路径（需以 / 开头；默认随机生成 /api/v2/<16hex>）
  --no-tcp-fallback        关闭同端口 HTTPS TCP 回落站点

安装源与运行环境选项:
  -d, --dir DIR            安装目录（默认 /usr/local/bin/Rose）
  -r, --repo OWNER/REPO    发行版仓库（默认 BitrateLLC/Rose）
  -v, --version TAG        指定 Release 标签（如 v0.1.16；默认自动获取 latest）
  -f, --file PATH          离线使用本地 rose-*.tar.gz 安装包
  --from-source            从源码编译 rose-server（glibc < 2.35 或 musl 时自动启用）
  --source-repo URL        源码仓库（默认 https://github.com/lincheuk/Rose.git）
  -u, --user USER          systemd 运行用户（默认 nobody）
  -g, --group GROUP        systemd 运行组（默认自动探测 nogroup/nobody）
  --force-config           强制覆盖已有的 config.json
  --no-root                跳过 root 权限检查（配合 --no-systemd 等本地测试）
  --no-systemd             仅落盘二进制与配置，不安装 systemd 服务
  --no-start               安装 systemd 单元但不立即启动
  --no-firewall            跳过 ufw / firewalld 自动放行端口
  --no-sysctl              跳过 net.core.rmem_max / wmem_max 内核调优
  --skip-glibc-check       跳过 glibc >= 2.35 检查
  --purge                  配合 uninstall 使用，彻底删除安装目录与所有配置/证书
  --keep-config            配合 uninstall 使用，跳过询问直接保留配置目录
  -h, --help               显示帮助

示例:
  # 1. 一键交互式向导（任意新服务器直接运行）
  curl -fsSL https://raw.githubusercontent.com/lincheuk/FlClash/deploy/deploy-bud.sh | sudo bash

  # 2. 一键部署 Stealth 默认模式（端口 443 + 端口跳跃 20000-20015）
  curl -fsSL https://raw.githubusercontent.com/lincheuk/FlClash/deploy/deploy-bud.sh | sudo bash -s -- install --yes --port 443 --hop-ports 20000-20015

  # 3. 安装后直接输入 bud 进入管理面板，或直接执行子命令：
  bud                       # 进入交互式管理面板
  bud show                  # 查看 bud:// 分享链接与二维码
  bud users                 # 查看全部用户与专属链接
  bud add-user alice        # 新增用户
  bud del-user alice        # 删除用户
  bud reconfig              # 重新配置节点
  bud set-cc auto           # 切换为自适应满速模式（保留密钥与链接）
  bud update                # 更新 rose 核心与 bud 管理脚本
  bud del-config            # 清理配置与证书（保留程序）
  bud purge                 # 彻底卸载
EOF
}

parse_args() {
  if [[ $# -gt 0 ]]; then
    case "$1" in
      menu|manage|panel|install|upgrade|update|reconfig|set-cc|show|link|users|list-users|add-user|del-user|rm-user|del-config|rm-config|clean-config|check|status|start|stop|logs|restart|uninstall|purge)
        ACTION="$1"
        shift
        if [[ "${ACTION}" == "add-user" && $# -gt 0 && "$1" != -* ]]; then
          ADD_USER_NAME="$1"
          shift
        elif [[ ( "${ACTION}" == "del-user" || "${ACTION}" == "rm-user" ) && $# -gt 0 && "$1" != -* ]]; then
          DEL_USER_NAME="$1"
          shift
        elif [[ "${ACTION}" == "set-cc" && $# -gt 0 && "$1" != -* ]]; then
          SET_CC_MODE="${1,,}"
          shift
        fi
        ;;
    esac
  fi

  while [[ $# -gt 0 ]]; do
    HAS_CLI_OPTIONS=1
    case "$1" in
      -y|--yes) YES_MODE=1; shift ;;
      --appearance) [[ $# -ge 2 ]] || die "缺少参数: $1"; APPEARANCE="${2,,}"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --host) [[ $# -ge 2 ]] || die "缺少参数: $1"; PUBLIC_HOST="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      -p|--port) [[ $# -ge 2 ]] || die "缺少参数: $1"; PORT="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --listen) [[ $# -ge 2 ]] || die "缺少参数: $1"; LISTEN_IP="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --hop-ports) [[ $# -ge 2 ]] || die "缺少参数: $1"; HOP_PORTS="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --cc|--congestion) [[ $# -ge 2 ]] || die "缺少参数: $1"; CONGESTION="${2,,}"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --up-mbps) [[ $# -ge 2 ]] || die "缺少参数: $1"; UP_MBPS="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --down-mbps) [[ $# -ge 2 ]] || die "缺少参数: $1"; DOWN_MBPS="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --quic) [[ $# -ge 2 ]] || die "缺少参数: $1"; QUIC_POLICY="${2,,}"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --cipher) [[ $# -ge 2 ]] || die "缺少参数: $1"; CLIENT_CIPHER="${2,,}"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --user-name) [[ $# -ge 2 ]] || die "缺少参数: $1"; USER_NAME="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --name) [[ $# -ge 2 ]] || die "缺少参数: $1"; NODE_NAME="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --send-mbps) [[ $# -ge 2 ]] || die "缺少参数: $1"; ADD_USER_SEND_MBPS="$2"; shift 2 ;;
      --self-signed) SELF_SIGNED=1; HAS_DEPLOY_FLAGS=1; shift ;;
      --cert) [[ $# -ge 2 ]] || die "缺少参数: $1"; CERT_PATH="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --cert-key) [[ $# -ge 2 ]] || die "缺少参数: $1"; CERT_KEY_PATH="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --sni) [[ $# -ge 2 ]] || die "缺少参数: $1"; SNI="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --site-dir) [[ $# -ge 2 ]] || die "缺少参数: $1"; SITE_DIR="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --auth-path) [[ $# -ge 2 ]] || die "缺少参数: $1"; AUTH_PATH="$2"; HAS_DEPLOY_FLAGS=1; shift 2 ;;
      --no-tcp-fallback) TCP_FALLBACK=0; HAS_DEPLOY_FLAGS=1; shift ;;
      -d|--dir)
        [[ $# -ge 2 ]] || die "缺少参数: $1"
        INSTALL_DIR="${2%/}"
        [[ -n "${INSTALL_DIR}" ]] || die "安装目录不能为空"
        refresh_paths
        shift 2
        ;;
      -r|--repo) [[ $# -ge 2 ]] || die "缺少参数: $1"; REPO="$2"; shift 2 ;;
      -v|--version) [[ $# -ge 2 ]] || die "缺少参数: $1"; VERSION="$2"; shift 2 ;;
      -f|--file) [[ $# -ge 2 ]] || die "缺少参数: $1"; LOCAL_FILE="$2"; shift 2 ;;
      --from-source) FROM_SOURCE=1; shift ;;
      --source-repo) [[ $# -ge 2 ]] || die "缺少参数: $1"; SOURCE_REPO="$2"; shift 2 ;;
      -u|--user) [[ $# -ge 2 ]] || die "缺少参数: $1"; RUN_USER="$2"; shift 2 ;;
      -g|--group) [[ $# -ge 2 ]] || die "缺少参数: $1"; RUN_GROUP="$2"; shift 2 ;;
      --force-config) FORCE_CONFIG=1; shift ;;
      --no-root) NO_ROOT=1; shift ;;
      --no-systemd) NO_SYSTEMD=1; shift ;;
      --no-start) NO_START=1; shift ;;
      --no-firewall) NO_FIREWALL=1; shift ;;
      --no-sysctl) NO_SYSCTL=1; shift ;;
      --skip-glibc-check) SKIP_GLIBC_CHECK=1; shift ;;
      --purge) PURGE=1; shift ;;
      --keep-config) KEEP_CONFIG=1; shift ;;
      -h|--help) usage; exit 0 ;;
      *) die "未知参数: $1（运行 --help 查看用法）" ;;
    esac
  done

  if [[ -z "${ACTION}" ]]; then
    local self_base
    self_base="$(basename -- "${0:-}")"
    if [[ "${HAS_CLI_OPTIONS}" -eq 0 && ( "${self_base}" == "bud" || "${self_base}" == "rose-bud" ) ]]; then
      if has_interactive_tty; then
        ACTION="menu"
      else
        usage
        exit 0
      fi
    else
      ACTION="install"
    fi
  fi
}

require_root_if_needed() {
  if [[ "${NO_ROOT}" -eq 1 || "$(id -u)" -eq 0 ]]; then
    return 0
  fi
  local self_base
  self_base="$(basename -- "${0:-}")"
  if [[ -f "${0:-}" && "${self_base}" != "bash" && "${self_base}" != "sh" && "${self_base}" != "-bash" ]] && need_cmd sudo && { sudo -n true 2>/dev/null || has_interactive_tty; }; then
    info "需要管理员权限，正在通过 sudo 提权..."
    if [[ "${#ORIG_ARGS[@]}" -gt 0 ]]; then
      exec sudo -- "$0" "${ORIG_ARGS[@]}"
    else
      exec sudo -- "$0"
    fi
  fi
  die "请使用 root 权限或 sudo 运行此脚本（例如: sudo bud；若仅在用户目录测试，可附加 --no-root --no-systemd）。"
}

json_escape() {
  local s="$1" out="" i ch len="${#1}"
  for (( i = 0; i < len; i++ )); do
    ch="${s:i:1}"
    case "${ch}" in
      '\')   out+='\\' ;;
      '"')   out+='\"' ;;
      $'\t') out+='\t' ;;
      $'\r') out+='\r' ;;
      $'\n') out+='\n' ;;
      *)     out+="${ch}" ;;
    esac
  done
  printf '%s' "${out}"
}

url_encode() {
  local s="$1"
  [[ -n "${s}" ]] || return 0
  printf '%s' "${s}" | od -An -tx1 -v | awk '
    BEGIN {
      for (i = 0; i < 256; i++) enc[sprintf("%02x", i)] = sprintf("%%%02X", i)
      split("45 46 95 126", extra, " ")
      for (k in extra) {
        c = extra[k] + 0
        enc[sprintf("%02x", c)] = sprintf("%c", c)
      }
      for (c = 48; c <= 57; c++) enc[sprintf("%02x", c)] = sprintf("%c", c)
      for (c = 65; c <= 90; c++) enc[sprintf("%02x", c)] = sprintf("%c", c)
      for (c = 97; c <= 122; c++) enc[sprintf("%02x", c)] = sprintf("%c", c)
    }
    {
      for (i = 1; i <= NF; i++) printf "%s", enc[tolower($i)]
    }
  '
}

is_ipv6() {
  local h="${1#[}"
  h="${h%]}"
  [[ "${h}" == *:* ]]
}

format_host_for_url() {
  local h="${1#[}"
  h="${h%]}"
  if is_ipv6 "${h}"; then
    printf '[%s]' "${h}"
  else
    printf '%s' "${h}"
  fi
}

strip_brackets() {
  local h="${1#[}"
  printf '%s' "${h%]}"
}

is_positive_int() {
  [[ "$1" =~ ^[0-9]+$ ]] && (( 10#$1 >= 1 ))
}

is_valid_port() {
  [[ "$1" =~ ^[0-9]+$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

is_valid_mbps() {
  awk -v v="$1" 'BEGIN { exit !(v ~ /^[0-9]+([.][0-9]+)?$/ && (v + 0) >= 0.525) }'
}

has_interactive_tty() {
  [[ -t 0 ]] || { [[ -t 1 ]] && ( : </dev/tty ) 2>/dev/null; }
}

prompt_default() {
  local prompt_msg="$1"
  local default_val="$2"
  local answer=""
  if [[ -t 0 ]]; then
    if [[ -n "${default_val}" ]]; then
      read -r -p "${prompt_msg} [默认: ${default_val}]: " answer || true
    else
      read -r -p "${prompt_msg}: " answer || true
    fi
  else
    if [[ -n "${default_val}" ]]; then
      read -r -p "${prompt_msg} [默认: ${default_val}]: " answer </dev/tty || true
    else
      read -r -p "${prompt_msg}: " answer </dev/tty || true
    fi
  fi
  if [[ -n "${default_val}" ]]; then
    printf '%s' "${answer:-${default_val}}"
  else
    printf '%s' "${answer}"
  fi
}

run_interactive_wizard() {
  printf "\n%b=== Rose Bud 服务端 + FlClash 一键部署向导 ===%b\n\n" "${C_BOLD}${C_CYAN}" "${C_RESET}"
  printf "请选择外观模式:\n"
  printf "  1) %bstealth%b (默认推荐：全加密隐身 QUIC + Noise NK 0-RTT + 端口跳跃，无需证书/域名)\n" "${C_GREEN}" "${C_RESET}"
  printf "  2) %bh3%b      (标准 TLS 1.3 + HTTP/3 伪装站点，适合阻断非标准 UDP 的网络环境)\n" "${C_YELLOW}" "${C_RESET}"
  local choice
  choice="$(prompt_default "输入编号 (1/2)" "1")"
  case "${choice}" in
    2|h3|H3) APPEARANCE="h3" ;;
    *) APPEARANCE="stealth" ;;
  esac

  PORT="$(prompt_default "监听 UDP 端口" "${PORT}")"

  if [[ "${APPEARANCE}" == "stealth" ]]; then
    local hop_in
    hop_in="$(prompt_default "端口跳跃范围（填 off 关闭）" "${HOP_PORTS}")"
    HOP_PORTS="${hop_in}"
  else
    SNI="$(prompt_default "TLS 伪装域名 / SNI（若无真实域名可直接回车使用自签证书+Pin）" "")"
    local use_ss
    use_ss="$(prompt_default "使用自签证书 + FlClash 自动证书指纹绑定(pin)? (y/n)" "y")"
    if [[ "${use_ss,,}" == y* ]]; then
      SELF_SIGNED=1
    else
      CERT_PATH="$(prompt_default "PEM 证书路径 (fullchain.pem)" "/etc/ssl/bud/fullchain.pem")"
      CERT_KEY_PATH="$(prompt_default "PEM 私钥路径 (privkey.pem)" "/etc/ssl/bud/privkey.pem")"
    fi
    local ap
    ap="$(prompt_default "H3 认证路径（留空则自动生成随机路径）" "")"
    AUTH_PATH="${ap}"
  fi

  printf "\n拥塞控制算法: 1) auto (默认，自适应满速，抗丢包)  2) brutal (固定带宽抢占)  3) cubic  4) bbr\n"
  local cc_choice
  cc_choice="$(prompt_default "输入编号或名称" "auto")"
  case "${cc_choice,,}" in
    2|brutal)
      CONGESTION="brutal"
      UP_MBPS="$(prompt_default "客户端上行限速 Mbps（最低 0.525）" "50")"
      DOWN_MBPS="$(prompt_default "服务端下行速率 Mbps（最低 0.525）" "100")"
      ;;
    3|cubic)
      CONGESTION="cubic"
      ;;
    4|bbr)
      CONGESTION="bbr"
      ;;
    *)
      CONGESTION="auto"
      ;;
  esac

  local det_host
  det_host="$(detect_public_ip || true)"
  PUBLIC_HOST="$(prompt_default "服务器公网 IP 或域名（写入 FlClash 配置）" "${det_host}")"
  USER_NAME="$(prompt_default "初始用户名" "${USER_NAME}")"
  printf "\n"
}

detect_os_and_arch() {
  local os arch
  os="$(uname -s)"
  [[ "${os}" == "Linux" ]] || die "仅支持 Linux 服务器，当前系统为: ${os}"

  arch="$(uname -m)"
  case "${arch}" in
    x86_64|amd64) PKG_ARCH="linux-amd64" ;;
    aarch64|arm64) PKG_ARCH="linux-arm64" ;;
    *) die "不支持的 CPU 架构: ${arch}（仅支持 x86_64 / aarch64）" ;;
  esac
  info "检测到系统架构: Linux / ${PKG_ARCH}"
}

check_glibc_or_fallback_source() {
  if [[ "${FROM_SOURCE}" -eq 1 || -n "${LOCAL_FILE}" || "${SKIP_GLIBC_CHECK}" -eq 1 ]]; then
    return
  fi

  if ! need_cmd ldd; then
    return
  fi

  local ldd_out ver major minor
  ldd_out="$(ldd --version 2>&1 || true)"
  if [[ "${ldd_out,,}" == *"musl"* ]]; then
    warn "检测到 musl libc（如 Alpine），预编译发行版需要 glibc，将自动切换为从源码编译 rose-server。"
    FROM_SOURCE=1
    return
  fi

  ver="$(echo "${ldd_out}" | head -n 1 | grep -oE '[0-9]+\.[0-9]+' | tail -n 1 || true)"
  if [[ -n "${ver}" ]]; then
    major="${ver%%.*}"
    minor="${ver#*.}"
    if (( major < MIN_GLIBC_MAJOR || (major == MIN_GLIBC_MAJOR && minor < MIN_GLIBC_MINOR) )); then
      warn "检测到 glibc ${ver} (< ${MIN_GLIBC_MAJOR}.${MIN_GLIBC_MINOR})，将自动切换为从源码编译 rose-server。"
      FROM_SOURCE=1
    else
      info "glibc 版本校验通过: ${ver}"
    fi
  fi
}

detect_public_ip() {
  local ip="" url
  for url in "https://api.ipify.org" "https://ifconfig.me/ip" "https://ipv4.icanhazip.com" "https://api64.ipify.org"; do
    if need_cmd curl; then
      ip="$(curl -fsSL --max-time 4 "${url}" 2>/dev/null | tr -d '[:space:]' || true)"
    elif need_cmd wget; then
      ip="$(wget -qO- --timeout=4 "${url}" 2>/dev/null | tr -d '[:space:]' || true)"
    fi
    if [[ -n "${ip}" && ! "${ip}" =~ [[:space:]\<\>] ]]; then
      printf '%s' "${ip}"
      return 0
    fi
  done
  return 1
}

http_get() {
  local url="$1" out="$2"
  if need_cmd curl; then
    curl -fsSL --retry 3 --retry-delay 1 -o "${out}" "${url}"
  elif need_cmd wget; then
    wget -qO "${out}" "${url}"
  else
    die "缺少 curl 或 wget，请先安装其中之一后重试。"
  fi
}

resolve_latest_version() {
  if [[ -n "${VERSION}" ]]; then
    return
  fi
  info "正在查询 ${REPO} 最新版本..."
  local tag=""
  if need_cmd curl; then
    local effective_url
    effective_url="$(curl -fsSL -o /dev/null -w '%{url_effective}' "https://github.com/${REPO}/releases/latest" 2>/dev/null || true)"
    if [[ "${effective_url}" == *"/releases/tag/"* ]]; then
      tag="${effective_url##*/releases/tag/}"
      tag="${tag%%\?*}"
    fi
  fi
  if [[ -z "${tag}" ]]; then
    local api_json="${TMP_DIR}/latest.json"
    if http_get "https://api.github.com/repos/${REPO}/releases/latest" "${api_json}" 2>/dev/null; then
      tag="$(grep -m1 '"tag_name"' "${api_json}" | sed -E 's/.*"tag_name"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/' || true)"
    fi
  fi
  [[ -n "${tag}" ]] || die "无法获取 ${REPO} 最新版本号，可通过 --version v0.1.16 手动指定，或使用 --from-source 编译安装。"
  VERSION="${tag}"
  info "选定 Rose 服务端版本: ${VERSION}"
}

verify_sha256() {
  local archive="$1" sums_file="$2"
  local archive_name expected actual
  archive_name="$(basename "${archive}")"
  expected="$(awk -v name="${archive_name}" '$2 == name || $2 == "*" name { print $1; exit }' "${sums_file}")"
  [[ -n "${expected}" ]] || die "校验清单 ${sums_file} 中未找到 ${archive_name}"

  if need_cmd sha256sum; then
    actual="$(sha256sum "${archive}" | awk '{print $1}')"
  elif need_cmd shasum; then
    actual="$(shasum -a 256 "${archive}" | awk '{print $1}')"
  elif need_cmd openssl; then
    actual="$(openssl dgst -sha256 "${archive}" | awk '{print $NF}')"
  else
    die "缺少 sha256sum / shasum / openssl，无法验证安装包完整性。"
  fi

  [[ "${actual,,}" == "${expected,,}" ]] || die "SHA256 校验失败: 期望 ${expected}，实际 ${actual}"
  ok "SHA256 校验通过: ${archive_name}"
}

download_rose_release() {
  local base_url="https://github.com/${REPO}/releases/download/${VERSION}"
  local archive_name="rose-standalone-${VERSION}-${PKG_ARCH}.tar.gz"
  local archive_path="${TMP_DIR}/${archive_name}"
  local sums_path="${TMP_DIR}/SHA256SUMS.txt"

  info "正在下载 ${base_url}/${archive_name} ..."
  if ! http_get "${base_url}/${archive_name}" "${archive_path}" 2>/dev/null; then
    warn "未找到 standalone 包 ${archive_name}，尝试下载完整包 rose-${VERSION}-${PKG_ARCH}.tar.gz ..."
    archive_name="rose-${VERSION}-${PKG_ARCH}.tar.gz"
    archive_path="${TMP_DIR}/${archive_name}"
    http_get "${base_url}/${archive_name}" "${archive_path}" || die "下载 ${base_url}/${archive_name} 失败"
  fi

  info "正在验证 SHA256..."
  if http_get "${base_url}/SHA256SUMS.txt" "${sums_path}" 2>/dev/null; then
    verify_sha256 "${archive_path}" "${sums_path}"
  elif http_get "${base_url}/${archive_name}.sha256" "${sums_path}" 2>/dev/null; then
    verify_sha256 "${archive_path}" "${sums_path}"
  else
    die "无法下载校验文件 SHA256SUMS.txt，已中止安装。"
  fi

  DOWNLOADED_ARCHIVE="${archive_path}"
}

install_from_source() {
  need_cmd git || die "--from-source 编译需要 git，请先安装 git。"
  if ! need_cmd cargo; then
    info "未检测到 cargo，正在通过 rustup 安装 Rust 工具链..."
    need_cmd curl || die "安装 rustup 需要 curl。"
    curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal
    # shellcheck disable=SC1091
    [[ -f "${HOME}/.cargo/env" ]] && source "${HOME}/.cargo/env"
    export PATH="${HOME}/.cargo/bin:${PATH}"
  fi
  need_cmd cargo || die "cargo 仍不可用，无法继续从源码编译。"

  local src_dir="${TMP_DIR}/rose-src"
  info "正在克隆源码 ${SOURCE_REPO} ..."
  git clone --depth 1 "${SOURCE_REPO}" "${src_dir}"
  info "正在编译 rose-server（pure-Rust, standalone, release）..."
  cargo build --manifest-path "${src_dir}/rose-server/Cargo.toml" --release --no-default-features --locked
  local built_bin="${src_dir}/rose-server/target/release/rose"
  [[ -x "${built_bin}" ]] || die "编译成功但未找到二进制: ${built_bin}"
  install -o root -g root -m 0755 "${built_bin}" "${BIN_PATH}.new" 2>/dev/null || install -m 0755 "${built_bin}" "${BIN_PATH}.new"
  mv -f "${BIN_PATH}.new" "${BIN_PATH}"
}

install_rose_binary() {
  mkdir -p "${INSTALL_DIR}"
  if [[ "${NO_ROOT}" -eq 0 ]]; then
    chown root:root "${INSTALL_DIR}"
    chmod 0755 "${INSTALL_DIR}"
  fi

  if [[ "${FROM_SOURCE}" -eq 1 ]]; then
    install_from_source
  else
    need_cmd tar || die "需要 tar 解压安装包。"
    local archive_path=""
    if [[ -n "${LOCAL_FILE}" ]]; then
      [[ -f "${LOCAL_FILE}" ]] || die "本地安装包不存在: ${LOCAL_FILE}"
      archive_path="${LOCAL_FILE}"
      info "使用本地安装包: ${archive_path}"
    else
      resolve_latest_version
      download_rose_release
      archive_path="${DOWNLOADED_ARCHIVE}"
    fi

    local extract_dir="${TMP_DIR}/extract"
    mkdir -p "${extract_dir}"
    tar -xzf "${archive_path}" -C "${extract_dir}"
    local found_bin
    found_bin="$(find "${extract_dir}" -maxdepth 3 -type f -name "rose" | head -n 1 || true)"
    [[ -n "${found_bin}" ]] || die "压缩包内未找到 rose 可执行文件。"

    if [[ "${NO_ROOT}" -eq 0 ]]; then
      install -o root -g root -m 0755 "${found_bin}" "${BIN_PATH}.new"
    else
      install -m 0755 "${found_bin}" "${BIN_PATH}.new"
    fi
    mv -f "${BIN_PATH}.new" "${BIN_PATH}"
  fi

  if [[ "${NO_ROOT}" -eq 0 && "${BIN_PATH}" != "${SYMLINK_PATH}" ]]; then
    mkdir -p "$(dirname "${SYMLINK_PATH}")"
    ln -sfn "${BIN_PATH}" "${SYMLINK_PATH}"
  fi

  ok "已安装 rose 二进制: ${BIN_PATH} ($("${BIN_PATH}" --version 2>/dev/null || echo 'ok'))"
}

detect_run_account() {
  if [[ -z "${RUN_USER}" ]]; then
    if [[ "${NO_ROOT}" -eq 1 ]]; then
      RUN_USER="$(id -un)"
    elif id nobody >/dev/null 2>&1; then
      RUN_USER="nobody"
    elif [[ -n "${SUDO_USER:-}" ]] && id "${SUDO_USER}" >/dev/null 2>&1; then
      RUN_USER="${SUDO_USER}"
    else
      RUN_USER="$(id -un)"
    fi
  fi
  id "${RUN_USER}" >/dev/null 2>&1 || die "系统用户 '${RUN_USER}' 不存在。"

  if [[ -z "${RUN_GROUP}" ]]; then
    if [[ "${RUN_USER}" == "nobody" ]]; then
      if need_cmd getent && getent group nogroup >/dev/null 2>&1; then
        RUN_GROUP="nogroup"
      elif need_cmd getent && getent group nobody >/dev/null 2>&1; then
        RUN_GROUP="nobody"
      else
        RUN_GROUP="$(id -gn "${RUN_USER}")"
      fi
    else
      RUN_GROUP="$(id -gn "${RUN_USER}")"
    fi
  fi
}

validate_install_options() {
  case "${APPEARANCE}" in
    stealth|h3) ;;
    *) die "无效的 --appearance '${APPEARANCE}'，仅支持 stealth 或 h3" ;;
  esac

  is_valid_port "${PORT}" || die "无效的 --port '${PORT}'（范围 1..65535）"

  case "${CONGESTION}" in
    auto|bbr|cubic|brutal) ;;
    *) die "无效的 --cc '${CONGESTION}'，仅支持 auto、bbr、cubic 或 brutal" ;;
  esac

  case "${QUIC_POLICY}" in
    auto|block|tunnel) ;;
    *) die "无效的 --quic '${QUIC_POLICY}'，仅支持 auto、block 或 tunnel" ;;
  esac

  if [[ -n "${CLIENT_CIPHER}" ]]; then
    case "${CLIENT_CIPHER}" in
      aes|chacha) ;;
      *) die "无效的 --cipher '${CLIENT_CIPHER}'，仅支持 aes 或 chacha" ;;
    esac
  fi

  if [[ "${CONGESTION}" == "brutal" ]]; then
    UP_MBPS="${UP_MBPS:-50}"
    DOWN_MBPS="${DOWN_MBPS:-100}"
  elif [[ "${CONGESTION}" == "auto" ]]; then
    # auto: no caps on either side; the client learns and declares its receive rate.
    UP_MBPS=""
    DOWN_MBPS=""
  fi
  if [[ -n "${UP_MBPS}" ]]; then
    is_valid_mbps "${UP_MBPS}" || die "--up-mbps 必须 >= 0.525（当前: ${UP_MBPS}）"
  fi
  if [[ -n "${DOWN_MBPS}" ]]; then
    is_valid_mbps "${DOWN_MBPS}" || die "--down-mbps 必须 >= 0.525（当前: ${DOWN_MBPS}）"
  fi

  if [[ "${APPEARANCE}" == "stealth" ]]; then
    case "${HOP_PORTS,,}" in
      ""|"off"|"none") HOP_PORTS="" ;;
    esac
  else
    HOP_PORTS=""
  fi

  if [[ -z "${PUBLIC_HOST}" ]]; then
    PUBLIC_HOST="$(detect_public_ip || true)"
    [[ -n "${PUBLIC_HOST}" ]] || die "无法自动探测公网 IP，请使用 --host <公网IP或域名> 显式指定。"
    info "自动探测到服务器公网地址: ${PUBLIC_HOST}"
  fi
  PUBLIC_HOST="$(strip_brackets "${PUBLIC_HOST}")"

  if [[ -z "${LISTEN_IP}" ]]; then
    if is_ipv6 "${PUBLIC_HOST}"; then
      LISTEN_IP="::"
    else
      LISTEN_IP="0.0.0.0"
    fi
  fi

  if [[ -z "${NODE_NAME}" ]]; then
    NODE_NAME="bud-${PUBLIC_HOST}"
  fi
}

random_hex() {
  local bytes="${1:-8}"
  if need_cmd openssl; then
    openssl rand -hex "${bytes}"
  else
    od -An -N "${bytes}" -tx1 /dev/urandom | tr -d ' \n'
  fi
}

prepare_h3_assets() {
  [[ "${APPEARANCE}" == "h3" ]] || return 0

  if [[ -z "${AUTH_PATH}" ]]; then
    AUTH_PATH="/api/v2/$(random_hex 8)"
  fi
  [[ "${AUTH_PATH}" == /* ]] || AUTH_PATH="/${AUTH_PATH}"

  if [[ -z "${SITE_DIR}" ]]; then
    SITE_DIR="${DEFAULT_SITE_DIR}"
  fi
  mkdir -p "${SITE_DIR}"
  if [[ ! -f "${SITE_DIR}/index.html" ]]; then
    cat > "${SITE_DIR}/index.html" <<'HTML'
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <title>Welcome</title>
  <style>
    body { font-family: system-ui, -apple-system, sans-serif; max-width: 40rem; margin: 12vh auto; padding: 0 1.25rem; color: #222; }
    h1 { font-weight: 600; font-size: 1.5rem; }
    p { color: #555; line-height: 1.6; }
  </style>
</head>
<body>
  <h1>Service Online</h1>
  <p>The edge endpoint is operating normally.</p>
</body>
</html>
HTML
    chmod 0644 "${SITE_DIR}/index.html"
    if [[ "${NO_ROOT}" -eq 0 ]]; then
      chown -R root:"${RUN_GROUP}" "${SITE_DIR}"
      chmod 0755 "${SITE_DIR}"
    fi
  fi

  if [[ -z "${CERT_PATH}" && -z "${CERT_KEY_PATH}" ]]; then
    SELF_SIGNED=1
  elif [[ -n "${CERT_PATH}" && -z "${CERT_KEY_PATH}" ]] || [[ -z "${CERT_PATH}" && -n "${CERT_KEY_PATH}" ]]; then
    die "h3 模式下 --cert 和 --cert-key 必须成对提供，或使用 --self-signed 自动生成自签证书。"
  fi

  if [[ "${SELF_SIGNED}" -eq 1 ]]; then
    need_cmd openssl || die "生成自签证书需要 openssl，请先安装 openssl 或手动指定 --cert / --cert-key。"
    mkdir -p "${DEFAULT_CERT_DIR}"
    CERT_PATH="${DEFAULT_CERT_DIR}/bud-h3.crt"
    CERT_KEY_PATH="${DEFAULT_CERT_DIR}/bud-h3.key"
    if [[ -z "${SNI}" ]]; then
      if [[ "${PUBLIC_HOST}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || is_ipv6 "${PUBLIC_HOST}"; then
        SNI="cdn.example.com"
      else
        SNI="${PUBLIC_HOST}"
      fi
    fi

    local san_ext="subjectAltName=DNS:${SNI}"
    if [[ "${PUBLIC_HOST}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || is_ipv6 "${PUBLIC_HOST}"; then
      san_ext="${san_ext},IP:${PUBLIC_HOST}"
    elif [[ "${PUBLIC_HOST}" != "${SNI}" ]]; then
      san_ext="${san_ext},DNS:${PUBLIC_HOST}"
    fi

    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
      -nodes -days 3650 \
      -keyout "${CERT_KEY_PATH}" -out "${CERT_PATH}" \
      -subj "/CN=${SNI}" \
      -addext "${san_ext}" >/dev/null 2>&1

    chmod 0640 "${CERT_KEY_PATH}" "${CERT_PATH}"
    if [[ "${NO_ROOT}" -eq 0 ]]; then
      chown root:"${RUN_GROUP}" "${DEFAULT_CERT_DIR}" "${CERT_KEY_PATH}" "${CERT_PATH}"
      chmod 0750 "${DEFAULT_CERT_DIR}"
    fi
    ok "已生成自签 ECDSA TLS 证书: ${CERT_PATH}"
  else
    [[ -f "${CERT_PATH}" ]] || die "找不到证书文件: ${CERT_PATH}"
    [[ -f "${CERT_KEY_PATH}" ]] || die "找不到私钥文件: ${CERT_KEY_PATH}"
  fi

  if [[ "${SELF_SIGNED}" -eq 1 ]] && need_cmd openssl; then
    CERT_PIN="$(openssl x509 -in "${CERT_PATH}" -noout -fingerprint -sha256 | sed -E 's/.*=//' | tr -d ':' | tr '[:upper:]' '[:lower:]')"
    info "已提取 H3 证书 SHA-256 指纹 pin: ${CERT_PIN}"
  fi
}

parse_keygen_output() {
  local keygen_out="$1"
  SERVER_PRIV_KEY="$(printf '%s\n' "${keygen_out}" | awk -F': ' '/^server-private-key:/{gsub(/[[:space:]]/, "", $2); print $2}')"
  SERVER_PUB_KEY="$(printf '%s\n' "${keygen_out}" | awk -F': ' '/^server-public-key:/{gsub(/[[:space:]]/, "", $2); print $2}')"
  USER_KEY="$(printf '%s\n' "${keygen_out}" | awk -F': ' '/^user-key:/{gsub(/[[:space:]]/, "", $2); print $2}')"
  [[ -n "${SERVER_PRIV_KEY}" && -n "${SERVER_PUB_KEY}" && -n "${USER_KEY}" ]] || die "rose bud keygen 输出异常: ${keygen_out}"
}

# The controller a client sends with for a server mode: auto is server-side Brutal at the
# rate a client declares once it sees its downlink lose packets; the client sends with BBR.
client_cc() {
  case "$1" in
    auto|"") printf 'bbr' ;;
    *) printf '%s' "$1" ;;
  esac
}

# The controller the server runs: auto is Brutal without caps (clients that declare no rate
# still get BBR from it).
server_cc() {
  case "$1" in
    auto) printf 'brutal' ;;
    *) printf '%s' "$1" ;;
  esac
}

build_bud_share_link() {
  local host_url="$1" port="$2" hop_ports="$3" server_pub="$4" user_key="$5"
  local appearance="$6" cc="$7" up_mbps="$8" down_mbps="$9" quic="${10}"
  local cipher="${11}" auth_path="${12}" sni="${13}" cert_pin="${14}" node_name="${15}"

  local authority_ports="${port}"
  if [[ "${appearance}" == "stealth" && -n "${hop_ports}" ]]; then
    authority_ports="${port},${hop_ports}"
  fi

  local params="key=$(url_encode "${server_pub}")"
  if [[ "${appearance}" == "h3" ]]; then
    params+="&appearance=h3"
    params+="&path=$(url_encode "${auth_path}")"
    [[ -n "${sni}" ]] && params+="&sni=$(url_encode "${sni}")"
    [[ -n "${cert_pin}" ]] && params+="&pin=${cert_pin}"
  else
    params+="&zero-rtt=1"
  fi

  params+="&cc=$(client_cc "${cc}")"
  if [[ -n "${up_mbps}" ]]; then
    params+="&up=$(url_encode "${up_mbps}Mbps")"
  fi
  if [[ -n "${down_mbps}" ]]; then
    params+="&down=$(url_encode "${down_mbps}Mbps")"
  fi
  [[ -n "${cipher}" ]] && params+="&cipher=${cipher}"
  params+="&quic=${quic}&udp=1"

  printf 'bud://%s@%s:%s?%s#%s' \
    "$(url_encode "${user_key}")" \
    "${host_url}" \
    "${authority_ports}" \
    "${params}" \
    "$(url_encode "${node_name}")"
}

write_rose_server_config() {
  local dest="$1"
  local listen_esc priv_esc uname_esc ukey_esc
  listen_esc="$(json_escape "${LISTEN_IP}")"
  priv_esc="$(json_escape "${SERVER_PRIV_KEY}")"
  uname_esc="$(json_escape "${USER_NAME}")"
  ukey_esc="$(json_escape "${USER_KEY}")"

  local extra_json=""
  if [[ "${CONGESTION}" == "brutal" ]]; then
    extra_json+=$'\n'"      \"max_send_mbps\": ${DOWN_MBPS},"
    extra_json+=$'\n'"      \"recv_mbps\": ${UP_MBPS},"
  fi

  if [[ "${APPEARANCE}" == "h3" ]]; then
    local cert_esc key_esc site_esc ap_esc fb_bool="true"
    cert_esc="$(json_escape "${CERT_PATH}")"
    key_esc="$(json_escape "${CERT_KEY_PATH}")"
    site_esc="$(json_escape "${SITE_DIR}")"
    ap_esc="$(json_escape "${AUTH_PATH}")"
    [[ "${TCP_FALLBACK}" -eq 0 ]] && fb_bool="false"
    extra_json+=$'\n'"      \"appearance\": \"h3\","
    extra_json+=$'\n'"      \"tls\": { \"cert_path\": \"${cert_esc}\", \"key_path\": \"${key_esc}\" },"
    extra_json+=$'\n'"      \"site_dir\": \"${site_esc}\","
    extra_json+=$'\n'"      \"auth_path\": \"${ap_esc}\","
    extra_json+=$'\n'"      \"tcp_fallback\": ${fb_bool},"
  else
    extra_json+=$'\n'"      \"zero_rtt\": true,"
    if [[ -n "${HOP_PORTS}" ]]; then
      local hop_esc
      hop_esc="$(json_escape "${HOP_PORTS}")"
      extra_json+=$'\n'"      \"hop_ports\": \"${hop_esc}\","
    fi
  fi

  cat > "${dest}" <<EOF
{
  "routing": {
    "connect_timeout_secs": 15,
    "domain_strategy": "ip_if_non_match",
    "rules": [
      { "cidr": "0.0.0.0/8", "action": "reject" },
      { "cidr": "10.0.0.0/8", "action": "reject" },
      { "cidr": "100.64.0.0/10", "action": "reject" },
      { "cidr": "127.0.0.0/8", "action": "reject" },
      { "cidr": "169.254.0.0/16", "action": "reject" },
      { "cidr": "172.16.0.0/12", "action": "reject" },
      { "cidr": "192.168.0.0/16", "action": "reject" },
      { "cidr": "198.18.0.0/15", "action": "reject" },
      { "cidr": "224.0.0.0/4", "action": "reject" },
      { "cidr": "240.0.0.0/4", "action": "reject" },
      { "cidr": "::/128", "action": "reject" },
      { "cidr": "::1/128", "action": "reject" },
      { "cidr": "fc00::/7", "action": "reject" },
      { "cidr": "fe80::/10", "action": "reject" },
      { "cidr": "ff00::/8", "action": "reject" },
      { "port": 25, "action": "reject" }
    ]
  },
  "inbounds": [
    {
      "tag": "bud-in",
      "type": "bud",
      "listen": "${listen_esc}",
      "port": ${PORT},
      "private_key": "${priv_esc}",
      "users": [
        { "name": "${uname_esc}", "key": "${ukey_esc}" }
      ],
      "congestion": "$(server_cc "${CONGESTION}")",${extra_json}
      "idle_timeout_secs": 180,
      "udp": true,
      "quic": "${QUIC_POLICY}"
    }
  ]
}
EOF
}

write_flclash_profile() {
  local dest="$1"
  local n_esc h_esc sk_esc uk_esc
  n_esc="$(json_escape "${NODE_NAME}")"
  h_esc="$(json_escape "${PUBLIC_HOST}")"
  sk_esc="$(json_escape "${SERVER_PUB_KEY}")"
  uk_esc="$(json_escape "${USER_KEY}")"

  {
    cat <<EOF
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: true

proxies:
  - name: "${n_esc}"
    type: bud
    server: "${h_esc}"
    port: ${PORT}
EOF
    if [[ "${APPEARANCE}" == "stealth" && -n "${HOP_PORTS}" ]]; then
      printf '    ports: "%s,%s"\n' "${PORT}" "$(json_escape "${HOP_PORTS}")"
    fi
    cat <<EOF
    server-key: "${sk_esc}"
    user-key: "${uk_esc}"
    appearance: ${APPEARANCE}
EOF
    if [[ "${APPEARANCE}" == "h3" ]]; then
      printf '    auth-path: "%s"\n' "$(json_escape "${AUTH_PATH}")"
      [[ -n "${SNI}" ]] && printf '    sni: "%s"\n' "$(json_escape "${SNI}")"
      [[ -n "${CERT_PIN}" ]] && printf '    fingerprint: "%s"\n' "${CERT_PIN}"
    else
      printf '    zero-rtt: true\n'
    fi
    printf '    congestion-controller: %s\n' "$(client_cc "${CONGESTION}")"
    [[ -n "${UP_MBPS}" ]] && printf '    up: "%sMbps"\n' "${UP_MBPS}"
    [[ -n "${DOWN_MBPS}" ]] && printf '    down: "%sMbps"\n' "${DOWN_MBPS}"
    [[ -n "${CLIENT_CIPHER}" ]] && printf '    cipher: %s\n' "${CLIENT_CIPHER}"
    cat <<EOF
    quic: ${QUIC_POLICY}
    udp: true

proxy-groups:
  - name: PROXY
    type: select
    proxies:
      - "${n_esc}"
      - DIRECT

rules:
  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve
  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve
  - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve
  - IP-CIDR,169.254.0.0/16,DIRECT,no-resolve
  - IP-CIDR6,::1/128,DIRECT,no-resolve
  - IP-CIDR6,fc00::/7,DIRECT,no-resolve
  - IP-CIDR6,fe80::/10,DIRECT,no-resolve
  - MATCH,PROXY
EOF
  } > "${dest}"
}

write_client_info() {
  local share_link="$1"
  cat > "${CLIENT_INFO_FILE}" <<EOF
# Rose Bud Client Connection Info (generated at $(date -u +%Y-%m-%dT%H:%M:%SZ))
HOST=${PUBLIC_HOST}
PORT=${PORT}
APPEARANCE=${APPEARANCE}
HOP_PORTS=${HOP_PORTS}
CONGESTION=${CONGESTION}
UP_MBPS=${UP_MBPS}
DOWN_MBPS=${DOWN_MBPS}
QUIC=${QUIC_POLICY}
CIPHER=${CLIENT_CIPHER}
SERVER_PUBLIC_KEY=${SERVER_PUB_KEY}
AUTH_PATH=${AUTH_PATH}
SNI=${SNI}
CERT_PIN=${CERT_PIN}
NODE_NAME=${NODE_NAME}

# FlClash Profile YAML: ${FLCLASH_YAML}
# Share Link (${USER_NAME}):
SHARE_LINK=${share_link}
EOF
  chmod 0600 "${CLIENT_INFO_FILE}"
}

tune_udp_sysctl() {
  if [[ "${NO_SYSCTL}" -eq 1 || "${NO_ROOT}" -eq 1 ]]; then
    return
  fi
  if [[ ! -w /proc/sys/net/core/rmem_max ]]; then
    warn "当前内核/容器环境不可写 /proc/sys/net/core/rmem_max，已跳过 UDP 缓冲区优化。"
    return
  fi
  if mkdir -p "$(dirname "${SYSCTL_FILE}")" 2>/dev/null; then
    cat > "${SYSCTL_FILE}" <<'EOF'
# Rose Bud high-throughput QUIC/UDP socket buffers (16 MiB)
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.core.rmem_default = 2097152
net.core.wmem_default = 2097152
EOF
    if need_cmd sysctl; then
      sysctl -p "${SYSCTL_FILE}" >/dev/null 2>&1 || true
      ok "已写入并应用 UDP 缓冲调优: ${SYSCTL_FILE}"
    fi
  fi
}

check_clock_sync() {
  if need_cmd timedatectl; then
    local synced
    synced="$(timedatectl show -p NTPSynchronized --value 2>/dev/null || true)"
    if [[ "${synced}" == "no" ]]; then
      warn "系统 NTP 时间同步尚未启用 (NTPSynchronized=no)。Bud 校验客户端与服务端时间差须在 120 秒内，请确保服务器与客户端时间准确！"
    fi
  fi
}

open_firewall_ports() {
  if [[ "${NO_FIREWALL}" -eq 1 || "${NO_ROOT}" -eq 1 ]]; then
    return
  fi
  local ports_desc="UDP ${PORT}"
  if [[ "${APPEARANCE}" == "h3" && "${TCP_FALLBACK}" -eq 1 ]]; then
    ports_desc+=", TCP ${PORT}"
  elif [[ -n "${HOP_PORTS}" ]]; then
    ports_desc+=", UDP ${HOP_PORTS}"
  fi

  if need_cmd ufw && ufw status 2>/dev/null | grep -qi "Status: active"; then
    ufw allow "${PORT}/udp" >/dev/null 2>&1 || true
    if [[ "${APPEARANCE}" == "h3" && "${TCP_FALLBACK}" -eq 1 ]]; then
      ufw allow "${PORT}/tcp" >/dev/null 2>&1 || true
    elif [[ -n "${HOP_PORTS}" ]]; then
      IFS=',' read -ra hop_parts <<< "${HOP_PORTS}"
      for part in "${hop_parts[@]}"; do
        part="${part// /}"
        if [[ "${part}" == *-* ]]; then
          ufw allow "${part/-/:}/udp" >/dev/null 2>&1 || true
        elif [[ -n "${part}" ]]; then
          ufw allow "${part}/udp" >/dev/null 2>&1 || true
        fi
      done
    fi
    ok "已在 ufw 防火墙放行端口: ${ports_desc}"
  elif need_cmd firewall-cmd && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${PORT}/udp" >/dev/null 2>&1 || true
    if [[ "${APPEARANCE}" == "h3" && "${TCP_FALLBACK}" -eq 1 ]]; then
      firewall-cmd --permanent --add-port="${PORT}/tcp" >/dev/null 2>&1 || true
    elif [[ -n "${HOP_PORTS}" ]]; then
      IFS=',' read -ra hop_parts <<< "${HOP_PORTS}"
      for part in "${hop_parts[@]}"; do
        part="${part// /}"
        [[ -n "${part}" ]] && firewall-cmd --permanent --add-port="${part}/udp" >/dev/null 2>&1 || true
      done
    fi
    firewall-cmd --reload >/dev/null 2>&1 || true
    ok "已在 firewalld 防火墙放行端口: ${ports_desc}"
  else
    info "未检测到开启状态的 ufw / firewalld，请确保云厂商安全组已放行: ${ports_desc}"
  fi
}

has_systemd() {
  need_cmd systemctl && [[ -d /run/systemd/system ]]
}

setup_systemd_service() {
  if [[ "${NO_SYSTEMD}" -eq 1 || "${NO_ROOT}" -eq 1 ]]; then
    warn "已跳过 systemd 服务安装（可用手动命令启动: ${BIN_PATH} run -m standalone -c ${CONFIG_FILE}）。"
    return
  fi
  if ! has_systemd; then
    warn "当前宿主机未运行 systemd；请使用以下命令前台/后台手动运行: ${BIN_PATH} run -m standalone -c ${CONFIG_FILE}"
    return
  fi

  local cap_block="NoNewPrivileges=true"
  if [[ "${RUN_USER}" != "root" ]]; then
    cap_block=$'AmbientCapabilities=CAP_NET_BIND_SERVICE\nCapabilityBoundingSet=CAP_NET_BIND_SERVICE\nNoNewPrivileges=true'
  fi

  cat > "${SERVICE_FILE}" <<EOF
[Unit]
Description=Rose Pure-Rust Proxy Server (Bud)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${RUN_USER}
Group=${RUN_GROUP}
WorkingDirectory=${INSTALL_DIR}
${cap_block}
LimitNOFILE=1048576
ExecStartPre=${BIN_PATH} check -m standalone -c ${CONFIG_FILE}
ExecStart=${BIN_PATH} run -m standalone -c ${CONFIG_FILE}
Restart=on-failure
RestartSec=3s

[Install]
WantedBy=multi-user.target
EOF
  chmod 0644 "${SERVICE_FILE}"
  systemctl daemon-reload
  systemctl enable "${SERVICE_NAME}" >/dev/null 2>&1
  if [[ "${NO_START}" -eq 1 ]]; then
    info "已生成并启用 ${SERVICE_FILE}，按要求跳过启动（--no-start）。"
    return
  fi

  if ! systemctl restart "${SERVICE_NAME}"; then
    journalctl -u "${SERVICE_NAME}" -n 30 --no-pager >&2 || true
    die "systemd 启动 ${SERVICE_NAME} 失败，请检查上述日志。"
  fi
  sleep 1
  if systemctl is-active --quiet "${SERVICE_NAME}"; then
    ok "systemd 服务 ${SERVICE_NAME} 已运行。"
  else
    journalctl -u "${SERVICE_NAME}" -n 30 --no-pager >&2 || true
    die "systemd 服务 ${SERVICE_NAME} 启动后未能保持运行。"
  fi
}

install_self_helper() {
  mkdir -p "${INSTALL_DIR}"
  if [[ "${NO_ROOT}" -eq 0 ]]; then
    chown root:root "${INSTALL_DIR}" 2>/dev/null || true
    chmod 0755 "${INSTALL_DIR}" 2>/dev/null || true
  fi

  local self_base
  self_base="$(basename -- "${0:-}")"
  if [[ -f "${0:-}" && "${self_base}" != "bash" && "${self_base}" != "sh" && "${self_base}" != "-bash" ]]; then
    if [[ "$(realpath -m "$0" 2>/dev/null || echo "$0")" != "$(realpath -m "${HELPER_PATH}" 2>/dev/null || echo "${HELPER_PATH}")" ]]; then
      cp -f "$0" "${HELPER_PATH}.new" && chmod 0755 "${HELPER_PATH}.new" && mv -f "${HELPER_PATH}.new" "${HELPER_PATH}" || true
    fi
  else
    local tmp_helper="${HELPER_PATH}.new"
    if http_get "${SELF_URL}" "${tmp_helper}" 2>/dev/null && grep -q '^#!/usr/bin/env bash' "${tmp_helper}" 2>/dev/null; then
      chmod 0755 "${tmp_helper}" && mv -f "${tmp_helper}" "${HELPER_PATH}"
    else
      rm -f "${tmp_helper}"
      if ! [[ -x "${HELPER_PATH}" ]]; then
        warn "未能从 ${SELF_URL} 缓存本地管理脚本，仍可使用 curl 方式继续管理。"
      fi
    fi
  fi

  if [[ -x "${HELPER_PATH}" ]]; then
    if [[ "${NO_ROOT}" -eq 0 ]]; then
      chown root:root "${HELPER_PATH}" 2>/dev/null || true
    fi
    if [[ "${NO_ROOT}" -eq 0 || -n "${ROSE_BUD_SYMLINK_PATH:-}" ]]; then
      mkdir -p "$(dirname "${HELPER_SYMLINK}")"
      ln -sfn "${HELPER_PATH}" "${HELPER_SYMLINK}"
    fi
    if [[ "${NO_ROOT}" -eq 0 || -n "${BUD_SYMLINK_PATH:-}" ]]; then
      if [[ -e "${BUD_SYMLINK}" && ! -L "${BUD_SYMLINK}" ]] && ! grep -q 'Rose Bud' "${BUD_SYMLINK}" 2>/dev/null; then
        warn "检测到已存在非本脚本的 ${BUD_SYMLINK}，未覆盖。仍可使用 ${HELPER_SYMLINK} 管理。"
      else
        mkdir -p "$(dirname "${BUD_SYMLINK}")"
        ln -sfn "${HELPER_PATH}" "${BUD_SYMLINK}"
        ok "已注册快捷管理命令: bud（及别名 rose-bud）—— 直接输入 bud 即可进入管理面板"
      fi
    fi
  fi
}

print_connection_summary() {
  local share_link="$1"
  local fw_hint="UDP ${PORT}"
  [[ "${APPEARANCE}" == "stealth" && -n "${HOP_PORTS}" ]] && fw_hint+=", UDP ${HOP_PORTS}"
  [[ "${APPEARANCE}" == "h3" && "${TCP_FALLBACK}" -eq 1 ]] && fw_hint+=", TCP ${PORT}"

  printf "\n%b====================================================================%b\n" "${C_GREEN}" "${C_RESET}"
  printf "%b  Rose Bud 服务端部署完成！%b\n" "${C_BOLD}${C_GREEN}" "${C_RESET}"
  printf "%b====================================================================%b\n" "${C_GREEN}" "${C_RESET}"
  printf "  服务端配置   : %s\n" "${CONFIG_FILE}"
  printf "  客户端 YAML  : %s\n" "${FLCLASH_YAML}"
  printf "  连接信息记录 : %s\n" "${CLIENT_INFO_FILE}"
  printf "  需要放行端口 : %s\n" "${fw_hint}"
  printf "  外观模式     : %s\n" "${APPEARANCE}"
  printf "  拥塞控制     : %s\n" "${CONGESTION}"
  printf "  服务器公钥   : %s\n" "${SERVER_PUB_KEY}"
  [[ -n "${CERT_PIN}" ]] && printf "  H3 证书指纹  : %s\n" "${CERT_PIN}"
  printf "\n%b[FlClash 分享链接（可直接复制到剪贴板 -> FlClash 导入）]%b\n\n" "${C_CYAN}${C_BOLD}" "${C_RESET}"
  printf "%s\n\n" "${share_link}"

  if need_cmd qrencode; then
    printf "%b[二维码扫描导入]%b\n" "${C_CYAN}" "${C_RESET}"
    qrencode -t ANSIUTF8 "${share_link}" || true
    printf "\n"
  fi

  printf "%b[后续常用管理命令]%b\n" "${C_YELLOW}" "${C_RESET}"
  if [[ "${NO_ROOT}" -eq 0 && ( -x "${BUD_SYMLINK}" || -x "${HELPER_SYMLINK}" ) && "${INSTALL_DIR}" == "${DEFAULT_INSTALL_DIR}" ]]; then
    printf "  进入交互管理面板   : bud\n"
    printf "  查看链接与节点信息 : bud show | bud users\n"
    printf "  新增 / 删除用户    : bud add-user alice | bud del-user alice\n"
    printf "  重新配置 / 更新    : bud reconfig | bud update\n"
    printf "  查看状态 / 日志    : bud status | bud logs\n"
    printf "  清空配置 / 彻底卸载: bud del-config | bud purge\n"
  else
    local script_ref="${HELPER_PATH}"
    [[ -x "${script_ref}" ]] || script_ref="deploy-bud.sh"
    printf "  进入交互管理面板   : bash %s menu -d %s\n" "${script_ref}" "${INSTALL_DIR}"
    printf "  查看链接与节点信息 : bash %s show -d %s | bash %s users -d %s\n" "${script_ref}" "${INSTALL_DIR}" "${script_ref}" "${INSTALL_DIR}"
    printf "  新增 / 删除用户    : bash %s add-user alice -d %s | bash %s del-user alice -d %s\n" "${script_ref}" "${INSTALL_DIR}" "${script_ref}" "${INSTALL_DIR}"
    printf "  清空配置 / 彻底卸载: bash %s del-config -d %s | bash %s purge -d %s\n" "${script_ref}" "${INSTALL_DIR}" "${script_ref}" "${INSTALL_DIR}"
    printf "  查看服务状态/日志  : sudo systemctl status %s | sudo journalctl -u %s -f\n" "${SERVICE_NAME}" "${SERVICE_NAME}"
  fi
  printf "%b====================================================================%b\n\n" "${C_GREEN}" "${C_RESET}"
}

do_install() {
  require_root_if_needed

  local need_new_config=1
  if [[ -f "${CONFIG_FILE}" && "${FORCE_CONFIG}" -eq 0 ]]; then
    need_new_config=0
  fi

  if [[ "${need_new_config}" -eq 1 ]]; then
    if [[ "${YES_MODE}" -eq 0 && ( "${HAS_CLI_OPTIONS}" -eq 0 || ( "${ACTION}" == "reconfig" && "${HAS_DEPLOY_FLAGS}" -eq 0 ) ) ]] && has_interactive_tty; then
      run_interactive_wizard
    fi
    validate_install_options
  else
    local ci_port ci_app ci_hop
    ci_port="$(read_client_kv PORT || true)"
    ci_app="$(read_client_kv APPEARANCE || true)"
    ci_hop="$(read_client_kv HOP_PORTS || true)"
    [[ -n "${ci_port}" ]] && PORT="${ci_port}"
    [[ -n "${ci_app}" ]] && APPEARANCE="${ci_app}"
    if grep -q '^HOP_PORTS=' "${CLIENT_INFO_FILE}" 2>/dev/null; then
      HOP_PORTS="${ci_hop}"
    fi
  fi

  if [[ "${SKIP_BINARY_INSTALL}" -eq 1 && -x "${BIN_PATH}" ]]; then
    detect_run_account
    TMP_DIR="$(mktemp -d)"
    install_self_helper
    info "复用已有 rose 二进制: ${BIN_PATH}"
  else
    detect_os_and_arch
    check_glibc_or_fallback_source
    detect_run_account

    TMP_DIR="$(mktemp -d)"
    install_rose_binary
    install_self_helper
  fi

  local share_link=""
  if [[ "${need_new_config}" -eq 0 ]]; then
    info "检测到已有配置文件 ${CONFIG_FILE}，跳过重新生成配置（如需重建可传 --force-config 或运行 bud reconfig）。"
    "${BIN_PATH}" check -m standalone -c "${CONFIG_FILE}"
  else
    local keygen_out
    keygen_out="$("${BIN_PATH}" bud keygen)"
    parse_keygen_output "${keygen_out}"

    prepare_h3_assets

    local staged_cfg="${TMP_DIR}/config.json.new"
    write_rose_server_config "${staged_cfg}"
    "${BIN_PATH}" check -m standalone -c "${staged_cfg}"
    ok "rose check 配置校验通过。"

    install -m 0640 "${staged_cfg}" "${CONFIG_FILE}.new"
    if [[ "${NO_ROOT}" -eq 0 ]]; then
      chown root:"${RUN_GROUP}" "${CONFIG_FILE}.new"
    fi
    mv -f "${CONFIG_FILE}.new" "${CONFIG_FILE}"

    write_flclash_profile "${FLCLASH_YAML}"
    chmod 0600 "${FLCLASH_YAML}"

    share_link="$(build_bud_share_link \
      "$(format_host_for_url "${PUBLIC_HOST}")" \
      "${PORT}" "${HOP_PORTS}" "${SERVER_PUB_KEY}" "${USER_KEY}" \
      "${APPEARANCE}" "${CONGESTION}" "${UP_MBPS}" "${DOWN_MBPS}" \
      "${QUIC_POLICY}" "${CLIENT_CIPHER}" "${AUTH_PATH}" "${SNI}" \
      "${CERT_PIN}" "${NODE_NAME}")"
    write_client_info "${share_link}"
  fi

  tune_udp_sysctl
  check_clock_sync
  open_firewall_ports
  setup_systemd_service

  if [[ -n "${share_link}" ]]; then
    print_connection_summary "${share_link}"
  elif [[ -f "${CLIENT_INFO_FILE}" ]]; then
    do_show
  fi
}

do_reconfig() {
  require_root_if_needed
  if [[ -f "${CONFIG_FILE}" && "${YES_MODE}" -eq 0 && "${FORCE_CONFIG}" -eq 0 ]] && has_interactive_tty; then
    local ans
    ans="$(prompt_default "重新配置将生成新密钥并覆盖现有 ${CONFIG_FILE}（旧分享链接将失效），确认继续? (y/n)" "n")"
    if [[ "${ans,,}" != y* ]]; then
      info "已取消重新配置。"
      return 0
    fi
  fi
  ACTION="reconfig"
  FORCE_CONFIG=1
  if [[ -x "${BIN_PATH}" && -z "${LOCAL_FILE}" && -z "${VERSION}" && "${FROM_SOURCE}" -eq 0 ]]; then
    SKIP_BINARY_INSTALL=1
  fi
  do_install
}

do_set_cc() {
  require_root_if_needed
  [[ -f "${CONFIG_FILE}" ]] || die "未找到 ${CONFIG_FILE}，请先运行 bud install。"
  local mode="${SET_CC_MODE:-${CONGESTION}}"
  case "${mode}" in
    auto|bbr|cubic) ;;
    brutal) die "brutal 需要固定速率，请用: bud reconfig --cc brutal --up-mbps N --down-mbps N" ;;
    *) die "无效的模式 '${mode}'，仅支持 auto、bbr 或 cubic" ;;
  esac
  local srv tmp
  srv="$(server_cc "${mode}")"
  tmp="$(mktemp)"
  # The bud inbound's controller, and no rate caps (auto/bbr/cubic have none).
  sed -E -e "s/(\"congestion\"[[:space:]]*:[[:space:]]*\")[a-z]+(\")/\1${srv}\2/" \
    -e '/"max_send_mbps"[[:space:]]*:/d' -e '/"recv_mbps"[[:space:]]*:/d' \
    "${CONFIG_FILE}" > "${tmp}"
  if [[ -x "${BIN_PATH}" ]] && ! "${BIN_PATH}" check -m standalone -c "${tmp}" >/dev/null 2>&1; then
    rm -f "${tmp}"
    die "生成的配置未通过 rose check，未做任何修改。"
  fi
  cat "${tmp}" > "${CONFIG_FILE}"
  rm -f "${tmp}"
  if [[ -f "${CLIENT_INFO_FILE}" ]]; then
    sed -i -E -e "s/^CONGESTION=.*/CONGESTION=${mode}/" -e 's/^UP_MBPS=.*/UP_MBPS=/' \
      -e 's/^DOWN_MBPS=.*/DOWN_MBPS=/' "${CLIENT_INFO_FILE}"
  fi
  if has_systemd && systemctl is-enabled "${SERVICE_NAME}" >/dev/null 2>&1; then
    systemctl restart "${SERVICE_NAME}"
  fi
  info "拥塞控制已切换为 ${mode}（服务端: ${srv}），密钥与分享链接不变，客户端无需重新导入。"
  if [[ "${mode}" == "auto" ]]; then
    info "auto 需要 FlClash v0.9.7-pre.3 及以上：网络干净时仍为 bbr 不限速；客户端测到下行丢包时声明速率，服务端按此发送、不因丢包降速。"
  fi
}

do_update() {
  require_root_if_needed
  if [[ "${FORCE_CONFIG}" -eq 1 ]]; then
    do_install
    return
  fi

  TMP_DIR="$(mktemp -d)"
  local updated_helper="${TMP_DIR}/deploy-bud.sh.update"
  if http_get "${SELF_URL}" "${updated_helper}" 2>/dev/null && grep -q '^#!/usr/bin/env bash' "${updated_helper}" 2>/dev/null && bash -n "${updated_helper}" 2>/dev/null; then
    mkdir -p "${INSTALL_DIR}"
    chmod 0755 "${updated_helper}"
    if [[ "${NO_ROOT}" -eq 0 ]]; then
      chown root:root "${updated_helper}" 2>/dev/null || true
    fi
    mv -f "${updated_helper}" "${HELPER_PATH}"
    ok "已更新本地管理脚本: ${HELPER_PATH}"
  else
    warn "未能从 ${SELF_URL} 拉取最新管理脚本，保留当前脚本继续更新核心。"
  fi

  detect_os_and_arch
  check_glibc_or_fallback_source
  detect_run_account
  install_rose_binary
  install_self_helper

  if [[ -f "${CONFIG_FILE}" ]]; then
    "${BIN_PATH}" check -m standalone -c "${CONFIG_FILE}"
    ok "现有配置校验通过: ${CONFIG_FILE}"
    if [[ "${NO_SYSTEMD}" -eq 0 && "${NO_ROOT}" -eq 0 ]] && has_systemd && systemctl is-active --quiet "${SERVICE_NAME}" 2>/dev/null; then
      systemctl restart "${SERVICE_NAME}"
      ok "已重启 ${SERVICE_NAME} 服务使新版核心生效。"
    fi
  fi
}

do_show() {
  require_root_if_needed
  [[ -f "${CLIENT_INFO_FILE}" ]] || die "未找到连接信息文件: ${CLIENT_INFO_FILE}（是否使用了非默认 -d 目录，或尚未部署配置？）"
  cat "${CLIENT_INFO_FILE}"
  local link_line
  link_line="$(grep -m1 '^SHARE_LINK=' "${CLIENT_INFO_FILE}" | cut -d'=' -f2- || true)"
  if [[ -n "${link_line}" ]] && need_cmd qrencode; then
    printf "\n"
    qrencode -t ANSIUTF8 "${link_line}" || true
  fi
}

read_client_kv() {
  local key="$1"
  [[ -f "${CLIENT_INFO_FILE}" ]] || return 0
  awk -F'=' -v k="${key}" '$1 == k { sub(/^[^=]*=/, ""); print; exit }' "${CLIENT_INFO_FILE}"
}

extract_privkey_from_config() {
  awk -F'"' '/"type"[[:space:]]*:[[:space:]]*"bud"/{in_bud=1} in_bud && /"private_key"[[:space:]]*:/{print $4; exit}' "${CONFIG_FILE}"
}

list_bud_users_tsv() {
  [[ -f "${CONFIG_FILE}" ]] || return 0
  awk '
    function extract_field(obj, key,   pat, s, i, n, ch, nxt, out) {
      pat = "\"" key "\"[[:space:]]*:[[:space:]]*\""
      if (!match(obj, pat)) return ""
      s = substr(obj, RSTART + RLENGTH)
      out = ""
      n = length(s)
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch == "\\") {
          nxt = substr(s, i + 1, 1)
          if (nxt == "n") out = out "\n"
          else if (nxt == "t") out = out "\t"
          else if (nxt == "r") out = out "\r"
          else out = out nxt
          i++
        } else if (ch == "\"") {
          return out
        } else {
          out = out ch
        }
      }
      return ""
    }
    BEGIN { in_bud = 0; in_users = 0; obj = ""; in_obj = 0 }
    /"type"[[:space:]]*:[[:space:]]*"bud"/ { in_bud = 1 }
    {
      if (in_bud && !in_users && $0 ~ /"users"[[:space:]]*:[[:space:]]*\[/) {
        in_users = 1
        line = $0
        sub(/^.*"users"[[:space:]]*:[[:space:]]*\[/, "", line)
        if (line ~ /\][[:space:]]*,?[[:space:]]*$/) {
          sub(/\][[:space:]]*,?[[:space:]]*$/, "", line)
          if (line ~ /\{/) {
            n = split(line, parts, /\}/)
            for (j = 1; j <= n; j++) {
              if (parts[j] ~ /\{/) {
                u = extract_field(parts[j] "}", "name")
                k = extract_field(parts[j] "}", "key")
                if (u != "" || k != "") printf "%s\t%s\n", u, k
              }
            }
          }
          in_users = 0
          in_bud = 0
          next
        }
        next
      }
      if (in_users) {
        if ($0 ~ /^[[:space:]]*\][[:space:]]*,?[[:space:]]*$/) {
          if (in_obj) {
            u = extract_field(obj, "name")
            k = extract_field(obj, "key")
            if (u != "" || k != "") printf "%s\t%s\n", u, k
            obj = ""
            in_obj = 0
          }
          in_users = 0
          in_bud = 0
          next
        }
        if ($0 ~ /\{/) {
          if (in_obj && obj ~ /\}/) {
            u = extract_field(obj, "name")
            k = extract_field(obj, "key")
            if (u != "" || k != "") printf "%s\t%s\n", u, k
            obj = ""
          }
          in_obj = 1
        }
        if (in_obj) {
          obj = obj " " $0
          if ($0 ~ /\}/) {
            u = extract_field(obj, "name")
            k = extract_field(obj, "key")
            if (u != "" || k != "") printf "%s\t%s\n", u, k
            obj = ""
            in_obj = 0
          }
        }
        next
      }
    }
  ' "${CONFIG_FILE}"
}

do_users() {
  require_root_if_needed
  [[ -f "${CONFIG_FILE}" ]] || die "找不到配置文件: ${CONFIG_FILE}"

  local host port hop_ports appearance cc up_m down_m quic cipher auth_path sni pin base_name pub_key priv_key
  host="$(read_client_kv HOST || true)"
  port="$(read_client_kv PORT || true)"
  hop_ports="$(read_client_kv HOP_PORTS || true)"
  appearance="$(read_client_kv APPEARANCE || true)"
  cc="$(read_client_kv CONGESTION || true)"
  up_m="$(read_client_kv UP_MBPS || true)"
  down_m="$(read_client_kv DOWN_MBPS || true)"
  quic="$(read_client_kv QUIC || true)"
  cipher="$(read_client_kv CIPHER || true)"
  auth_path="$(read_client_kv AUTH_PATH || true)"
  sni="$(read_client_kv SNI || true)"
  pin="$(read_client_kv CERT_PIN || true)"
  base_name="$(read_client_kv NODE_NAME || true)"
  pub_key="$(read_client_kv SERVER_PUBLIC_KEY || true)"

  if [[ -z "${port}" ]]; then
    port="$(awk '/"type"[[:space:]]*:[[:space:]]*"bud"/{in_bud=1} in_bud && /"port"[[:space:]]*:/{gsub(/[^0-9]/, "", $2); print $2; exit}' FS=':' "${CONFIG_FILE}" || true)"
  fi
  if [[ -z "${pub_key}" && -x "${BIN_PATH}" ]]; then
    priv_key="$(extract_privkey_from_config || true)"
    [[ -n "${priv_key}" ]] && pub_key="$("${BIN_PATH}" bud pubkey "${priv_key}" | tr -d '[:space:]' || true)"
  fi

  local count=0 u_name u_key node_label link
  printf "\n%b[当前 Bud 用户列表]%b (%s)\n" "${C_CYAN}${C_BOLD}" "${C_RESET}" "${CONFIG_FILE}"
  while IFS=$'\t' read -r u_name u_key; do
    [[ -n "${u_name}" ]] || continue
    count=$((count + 1))
    printf "  %d) %s\n" "${count}" "${u_name}"
    if [[ -n "${host}" && -n "${port}" && -n "${pub_key}" && -n "${u_key}" ]]; then
      if [[ "${count}" -eq 1 ]]; then
        node_label="${base_name:-bud-${host}}"
      else
        node_label="${base_name:-bud}-${u_name}"
      fi
      link="$(build_bud_share_link \
        "$(format_host_for_url "${host}")" \
        "${port}" "${hop_ports}" "${pub_key}" "${u_key}" \
        "${appearance:-stealth}" "${cc:-bbr}" "${up_m}" "${down_m}" \
        "${quic:-auto}" "${cipher}" "${auth_path}" "${sni}" "${pin}" \
        "${node_label}")"
      printf "     %s\n" "${link}"
    elif [[ -n "${u_key}" ]]; then
      printf "     key: %s\n" "${u_key}"
    fi
  done < <(list_bud_users_tsv || true)

  if [[ "${count}" -eq 0 ]]; then
    warn "未在 ${CONFIG_FILE} 中找到任何 Bud 用户。"
  else
    printf "\n共 %d 位用户。\n\n" "${count}"
  fi
}

do_add_user() {
  require_root_if_needed
  [[ -x "${BIN_PATH}" ]] || die "找不到 rose 二进制: ${BIN_PATH}"
  [[ -f "${CONFIG_FILE}" ]] || die "找不到配置文件: ${CONFIG_FILE}"

  if [[ -z "${ADD_USER_NAME}" ]] && has_interactive_tty; then
    ADD_USER_NAME="$(prompt_default "请输入要新增的用户名（直接回车取消）" "")"
    if [[ -z "${ADD_USER_NAME}" ]]; then
      info "已取消新增用户。"
      return 0
    fi
  fi
  [[ -n "${ADD_USER_NAME}" ]] || die "请指定用户名，例如: sudo bud add-user alice"

  if grep -Eq "\"name\"[[:space:]]*:[[:space:]]*\"$(json_escape "${ADD_USER_NAME}")\"" "${CONFIG_FILE}"; then
    die "用户 '${ADD_USER_NAME}' 已存在于 ${CONFIG_FILE}"
  fi

  local send_limit_json=""
  if [[ -n "${ADD_USER_SEND_MBPS}" ]]; then
    is_valid_mbps "${ADD_USER_SEND_MBPS}" || die "--send-mbps 必须 >= 0.525"
    send_limit_json=", \"send_mbps\": ${ADD_USER_SEND_MBPS}"
  fi

  local keygen_out new_user_key priv_key server_pub_key
  keygen_out="$("${BIN_PATH}" bud keygen)"
  new_user_key="$(printf '%s\n' "${keygen_out}" | awk -F': ' '/^user-key:/{gsub(/[[:space:]]/, "", $2); print $2}')"
  [[ -n "${new_user_key}" ]] || die "生成用户密钥失败"

  priv_key="$(extract_privkey_from_config)"
  [[ -n "${priv_key}" ]] || die "无法从 ${CONFIG_FILE} 读取 bud inbound 的 private_key"
  server_pub_key="$("${BIN_PATH}" bud pubkey "${priv_key}" | tr -d '[:space:]')"

  TMP_DIR="$(mktemp -d)"
  local new_cfg="${TMP_DIR}/config.json.adduser"
  local uname_esc ukey_esc new_entry
  uname_esc="$(json_escape "${ADD_USER_NAME}")"
  ukey_esc="$(json_escape "${new_user_key}")"
  new_entry="        { \"name\": \"${uname_esc}\", \"key\": \"${ukey_esc}\"${send_limit_json} }"

  awk -v entry="${new_entry}" '
    BEGIN { in_bud = 0; in_users = 0; buf = ""; has_buf = 0; added = 0 }
    /"type"[[:space:]]*:[[:space:]]*"bud"/ { in_bud = 1 }
    {
      if (in_bud && !in_users && $0 ~ /"users"[[:space:]]*:[[:space:]]*\[/) {
        # Handle single-line empty or single-line populated array too
        if ($0 ~ /\][[:space:]]*,?[[:space:]]*$/) {
          sub(/\][[:space:]]*,?[[:space:]]*$/, "")
          line = $0
          if (line ~ /\[[[:space:]]*$/) {
            print line "\n" entry "\n      ],"
          } else {
            print line ",\n" entry "\n      ],"
          }
          added = 1
          in_bud = 0
          next
        }
        in_users = 1
        print
        next
      }
      if (in_users) {
        if ($0 ~ /^[[:space:]]*\][[:space:]]*,?[[:space:]]*$/) {
          if (has_buf) {
            sub(/[[:space:]]+$/, "", buf)
            if (buf !~ /,$/) buf = buf ","
            print buf
          }
          print entry
          print
          has_buf = 0
          in_users = 0
          in_bud = 0
          added = 1
          next
        }
        if (has_buf) print buf
        buf = $0
        has_buf = 1
        next
      }
      print
    }
    END {
      if (has_buf) print buf
      if (!added) exit 42
    }
  ' "${CONFIG_FILE}" > "${new_cfg}" || die "无法在 ${CONFIG_FILE} 的 bud users 数组中插入用户。"

  "${BIN_PATH}" check -m standalone -c "${new_cfg}"
  detect_run_account
  install -m 0640 "${new_cfg}" "${CONFIG_FILE}.new"
  if [[ "${NO_ROOT}" -eq 0 ]]; then
    chown root:"${RUN_GROUP}" "${CONFIG_FILE}.new"
  fi
  mv -f "${CONFIG_FILE}.new" "${CONFIG_FILE}"
  ok "已向 ${CONFIG_FILE} 添加用户 '${ADD_USER_NAME}' 并通过 rose check。"

  if [[ "${NO_SYSTEMD}" -eq 0 && "${NO_ROOT}" -eq 0 ]] && has_systemd && systemctl is-active --quiet "${SERVICE_NAME}" 2>/dev/null; then
    systemctl restart "${SERVICE_NAME}"
    ok "已重启 ${SERVICE_NAME} 使新用户生效。"
  fi

  local host port hop_ports appearance cc up_m down_m quic cipher auth_path sni pin base_name new_link
  host="$(read_client_kv HOST)"
  port="$(read_client_kv PORT)"
  hop_ports="$(read_client_kv HOP_PORTS)"
  appearance="$(read_client_kv APPEARANCE)"
  cc="$(read_client_kv CONGESTION)"
  up_m="$(read_client_kv UP_MBPS)"
  down_m="$(read_client_kv DOWN_MBPS)"
  quic="$(read_client_kv QUIC)"
  cipher="$(read_client_kv CIPHER)"
  auth_path="$(read_client_kv AUTH_PATH)"
  sni="$(read_client_kv SNI)"
  pin="$(read_client_kv CERT_PIN)"
  base_name="$(read_client_kv NODE_NAME)"
  if [[ -n "${host}" && -n "${port}" ]]; then
    new_link="$(build_bud_share_link \
      "$(format_host_for_url "${host}")" \
      "${port}" "${hop_ports}" "${server_pub_key}" "${new_user_key}" \
      "${appearance:-stealth}" "${cc:-bbr}" "${up_m}" "${down_m}" \
      "${quic:-auto}" "${cipher}" "${auth_path}" "${sni}" "${pin}" \
      "${base_name:-bud}-${ADD_USER_NAME}")"
    if [[ -f "${CLIENT_INFO_FILE}" ]]; then
      printf '\n# Added user: %s\nSHARE_LINK_%s=%s\n' "${ADD_USER_NAME}" "${ADD_USER_NAME}" "${new_link}" >> "${CLIENT_INFO_FILE}"
    fi
    printf "\n%b[新增用户 %s 的 FlClash 分享链接]%b\n%s\n\n" "${C_CYAN}${C_BOLD}" "${ADD_USER_NAME}" "${C_RESET}" "${new_link}"
  else
    printf "User key (%s): %s\nServer public key: %s\n" "${ADD_USER_NAME}" "${new_user_key}" "${server_pub_key}"
  fi
}

do_del_user() {
  require_root_if_needed
  local helper_hint="sudo bud"
  [[ "${NO_ROOT}" -eq 1 ]] && helper_hint="bash ${HELPER_PATH}"
  [[ -x "${BIN_PATH}" ]] || die "找不到 rose 二进制: ${BIN_PATH}"
  [[ -f "${CONFIG_FILE}" ]] || die "找不到配置文件: ${CONFIG_FILE}"

  if [[ -z "${DEL_USER_NAME}" ]] && has_interactive_tty; then
    local -a user_names=()
    local u_name _u_key idx=0 sel=""
    while IFS=$'\t' read -r u_name _u_key; do
      [[ -n "${u_name}" ]] && user_names+=("${u_name}")
    done < <(list_bud_users_tsv || true)

    if [[ "${#user_names[@]}" -le 1 ]]; then
      die "至少需保留 1 位用户（${CONFIG_FILE} 当前仅剩 '${user_names[0]:-none}'）。如需清空所有配置请运行 ${helper_hint} del-config，彻底卸载删除请运行 ${helper_hint} purge。"
    fi

    printf "\n当前已配置的用户:\n"
    for (( idx = 0; idx < ${#user_names[@]}; idx++ )); do
      printf "  %d) %s\n" "$((idx + 1))" "${user_names[idx]}"
    done
    sel="$(prompt_default "请输入要删除的用户编号或用户名（直接回车取消）" "")"
    if [[ -z "${sel}" ]]; then
      info "已取消删除用户。"
      return 0
    fi
    if [[ "${sel}" =~ ^[0-9]+$ ]] && (( 10#${sel} >= 1 && 10#${sel} <= ${#user_names[@]} )); then
      DEL_USER_NAME="${user_names[$((10#${sel} - 1))]}"
    else
      DEL_USER_NAME="${sel}"
    fi
  fi
  [[ -n "${DEL_USER_NAME}" ]] || die "请指定要删除的用户名，例如: ${helper_hint} del-user alice"

  TMP_DIR="$(mktemp -d)"
  local new_cfg="${TMP_DIR}/config.json.deluser"
  local target_esc rc=0
  target_esc="$(json_escape "${DEL_USER_NAME}")"

  awk -v target="${target_esc}" '
    function extract_name(line,   s, i, n, ch, out) {
      if (!match(line, /"name"[[:space:]]*:[[:space:]]*"/)) return ""
      s = substr(line, RSTART + RLENGTH)
      out = ""
      n = length(s)
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch == "\\") {
          out = out ch substr(s, i + 1, 1)
          i++
        } else if (ch == "\"") {
          return out
        } else {
          out = out ch
        }
      }
      return ""
    }
    BEGIN { in_bud = 0; in_users = 0; k = 0; found = 0; done = 0; err_code = 0 }
    /"type"[[:space:]]*:[[:space:]]*"bud"/ { in_bud = 1 }
    {
      if (in_bud && !in_users && $0 ~ /"users"[[:space:]]*:[[:space:]]*\[/) {
        in_users = 1
        print
        next
      }
      if (in_users) {
        if ($0 ~ /^[[:space:]]*\][[:space:]]*,?[[:space:]]*$/) {
          if (!found) { err_code = 41; exit 41 }
          if (k == 0) { err_code = 43; exit 43 }
          for (i = 1; i <= k; i++) {
            line = kept[i]
            sub(/[[:space:]]*,?[[:space:]]*$/, "", line)
            if (i < k) line = line ","
            print line
          }
          print
          in_users = 0
          in_bud = 0
          done = 1
          next
        }
        if ($0 ~ /^[[:space:]]*$/) next
        if (extract_name($0) == target) {
          found = 1
        } else {
          kept[++k] = $0
        }
        next
      }
      print
    }
    END {
      if (!done) exit (err_code ? err_code : 42)
    }
  ' "${CONFIG_FILE}" > "${new_cfg}" || rc=$?

  if [[ "${rc}" -eq 41 ]]; then
    die "用户 '${DEL_USER_NAME}' 不存在于 ${CONFIG_FILE}"
  elif [[ "${rc}" -eq 43 ]]; then
    die "至少需保留 1 位用户（${CONFIG_FILE} 当前仅剩 '${DEL_USER_NAME}'）。如需清空所有配置请运行 ${helper_hint} del-config，彻底卸载删除请运行 ${helper_hint} purge。"
  elif [[ "${rc}" -ne 0 ]]; then
    die "从 ${CONFIG_FILE} 删除用户 '${DEL_USER_NAME}' 失败。"
  fi

  "${BIN_PATH}" check -m standalone -c "${new_cfg}"
  detect_run_account
  install -m 0640 "${new_cfg}" "${CONFIG_FILE}.new"
  if [[ "${NO_ROOT}" -eq 0 ]]; then
    chown root:"${RUN_GROUP}" "${CONFIG_FILE}.new"
  fi
  mv -f "${CONFIG_FILE}.new" "${CONFIG_FILE}"
  ok "已从 ${CONFIG_FILE} 删除用户 '${DEL_USER_NAME}' 并通过 rose check。"

  if [[ -f "${CLIENT_INFO_FILE}" ]]; then
    local info_tmp="${TMP_DIR}/client-info.tmp"
    awk -v u="${DEL_USER_NAME}" '
      $0 == ("# Added user: " u) { skip_next = 1; next }
      $0 == ("# Share Link (" u "):") { skip_primary = 1; next }
      skip_next && index($0, "SHARE_LINK_" u "=") == 1 { skip_next = 0; next }
      skip_primary && index($0, "SHARE_LINK=") == 1 { skip_primary = 0; next }
      { skip_next = 0; skip_primary = 0; print }
    ' "${CLIENT_INFO_FILE}" > "${info_tmp}"
    mv -f "${info_tmp}" "${CLIENT_INFO_FILE}"
    chmod 0600 "${CLIENT_INFO_FILE}"
  fi

  if [[ "${NO_SYSTEMD}" -eq 0 && "${NO_ROOT}" -eq 0 ]] && has_systemd && systemctl is-active --quiet "${SERVICE_NAME}" 2>/dev/null; then
    systemctl restart "${SERVICE_NAME}"
    ok "已重启 ${SERVICE_NAME} 使配置生效。"
  fi
}

do_del_config() {
  require_root_if_needed
  if [[ ! -f "${CONFIG_FILE}" && ! -f "${FLCLASH_YAML}" && ! -f "${CLIENT_INFO_FILE}" && ! -d "${DEFAULT_CERT_DIR}" && ! -d "${DEFAULT_SITE_DIR}" ]]; then
    info "未发现可删除的配置文件或证书（${INSTALL_DIR}）。"
    return 0
  fi

  if [[ "${YES_MODE}" -eq 0 ]] && has_interactive_tty; then
    local ans
    ans="$(prompt_default "确认删除 ${INSTALL_DIR} 下的服务端配置、客户端 YAML、分享链接与证书（保留 rose 程序）? (y/n)" "n")"
    if [[ "${ans,,}" != y* ]]; then
      info "已取消删除配置。"
      return 0
    fi
  fi

  if [[ "${NO_SYSTEMD}" -eq 0 && "${NO_ROOT}" -eq 0 ]] && has_systemd; then
    if systemctl is-active --quiet "${SERVICE_NAME}" 2>/dev/null; then
      systemctl stop "${SERVICE_NAME}" || true
      info "已停止 ${SERVICE_NAME} 服务。"
    fi
  fi

  rm -f "${CONFIG_FILE}" "${CONFIG_FILE}.new" "${FLCLASH_YAML}" "${CLIENT_INFO_FILE}"
  rm -rf "${DEFAULT_CERT_DIR}" "${DEFAULT_SITE_DIR}"
  ok "已清除 ${INSTALL_DIR} 下的所有配置文件、客户端配置与自签证书（rose 二进制与 bud 命令已保留）。"
  info "如需重新部署配置，运行: bud reconfig（或直接输入 bud 进入管理面板）"
}

do_check() {
  require_root_if_needed
  [[ -x "${BIN_PATH}" ]] || die "找不到 rose 二进制: ${BIN_PATH}"
  [[ -f "${CONFIG_FILE}" ]] || die "找不到配置文件: ${CONFIG_FILE}"
  "${BIN_PATH}" check -m standalone -c "${CONFIG_FILE}"
}

do_status() {
  require_root_if_needed
  has_systemd || die "systemd 未运行。"
  systemctl status "${SERVICE_NAME}" --no-pager
}

do_logs() {
  require_root_if_needed
  has_systemd || die "systemd 未运行。"
  journalctl -u "${SERVICE_NAME}" -n 100 -f || true
}

do_start() {
  require_root_if_needed
  [[ -x "${BIN_PATH}" ]] || die "找不到 rose 二进制: ${BIN_PATH}"
  [[ -f "${CONFIG_FILE}" ]] || die "找不到配置文件: ${CONFIG_FILE}"
  "${BIN_PATH}" check -m standalone -c "${CONFIG_FILE}"
  has_systemd || die "systemd 未运行。"
  if [[ ! -f "${SERVICE_FILE}" ]]; then
    detect_run_account
    setup_systemd_service
  else
    systemctl start "${SERVICE_NAME}"
  fi
  systemctl status "${SERVICE_NAME}" --no-pager -n 10
}

do_stop() {
  require_root_if_needed
  has_systemd || die "systemd 未运行。"
  systemctl stop "${SERVICE_NAME}" >/dev/null 2>&1 || true
  ok "已停止 ${SERVICE_NAME} 服务。"
}

do_restart() {
  require_root_if_needed
  has_systemd || die "systemd 未运行。"
  systemctl restart "${SERVICE_NAME}"
  systemctl status "${SERVICE_NAME}" --no-pager -n 10
}

do_uninstall() {
  require_root_if_needed
  if [[ "${PURGE}" -eq 0 && "${KEEP_CONFIG}" -eq 0 && "${YES_MODE}" -eq 0 ]] && has_interactive_tty; then
    if [[ -d "${INSTALL_DIR}" ]]; then
      local ans
      ans="$(prompt_default "是否同时彻底删除 ${INSTALL_DIR} 下的所有配置文件、客户端配置与证书? (y/n)" "n")"
      [[ "${ans,,}" == y* ]] && PURGE=1
    fi
  fi

  if [[ "${NO_SYSTEMD}" -eq 0 ]] && has_systemd; then
    systemctl stop "${SERVICE_NAME}" >/dev/null 2>&1 || true
    systemctl disable "${SERVICE_NAME}" >/dev/null 2>&1 || true
  fi
  rm -f "${SERVICE_FILE}" "${SYSCTL_FILE}"
  if [[ "${NO_SYSTEMD}" -eq 0 ]] && has_systemd; then
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi
  [[ -L "${SYMLINK_PATH}" ]] && rm -f "${SYMLINK_PATH}"
  [[ -L "${HELPER_SYMLINK}" ]] && rm -f "${HELPER_SYMLINK}"
  if [[ -L "${BUD_SYMLINK}" ]] || { [[ -f "${BUD_SYMLINK}" ]] && grep -q 'Rose Bud' "${BUD_SYMLINK}" 2>/dev/null; }; then
    rm -f "${BUD_SYMLINK}"
  fi
  rm -f "${BIN_PATH}" "${HELPER_PATH}"
  if [[ "${PURGE}" -eq 1 ]]; then
    case "${INSTALL_DIR}" in
      ""|"/"|"/bin"|"/etc"|"/home"|"/root"|"/usr"|"/usr/bin"|"/usr/local"|"/usr/local/bin"|"/var")
        die "拒绝彻底删除敏感系统目录: ${INSTALL_DIR}"
        ;;
    esac
    rm -rf "${INSTALL_DIR}"
    ok "已彻底删除 Rose 与全部配置: ${INSTALL_DIR}"
  else
    ok "已卸载 rose 服务与二进制（配置保留在 ${INSTALL_DIR}，如需删除可运行 rm -rf ${INSTALL_DIR} 或下次使用 purge）。"
  fi
}

menu_read_prompt() {
  local prompt_msg="$1"
  local out_var="$2"
  local input=""
  if [[ -t 0 ]]; then
    if ! IFS= read -r -p "${prompt_msg}" input; then
      return 1
    fi
  else
    if ! IFS= read -r -p "${prompt_msg}" input </dev/tty; then
      return 1
    fi
  fi
  printf -v "${out_var}" '%s' "${input}"
}

LAST_RC=0
run_isolated() {
  set +e
  (
    set -e
    trap cleanup EXIT
    "$@"
  )
  LAST_RC=$?
  set -e
}

do_menu() {
  require_root_if_needed
  has_interactive_tty || die "管理面板需要交互式终端 (TTY)；非交互环境请直接运行子命令（如 bud show、bud status、bud --help）。"

  local choice="" _pause=""
  while true; do
    local core_status svc_status cfg_status users_status

    if [[ -x "${BIN_PATH}" ]]; then
      local ver
      ver="$("${BIN_PATH}" --version 2>/dev/null | head -n 1 || echo "ok")"
      core_status="${C_GREEN}已安装${C_RESET} (${ver})"
    else
      core_status="${C_RED}未安装${C_RESET}"
    fi

    if [[ "${NO_SYSTEMD}" -eq 0 ]] && has_systemd; then
      if systemctl is-active --quiet "${SERVICE_NAME}" 2>/dev/null; then
        svc_status="${C_GREEN}运行中 (active)${C_RESET}"
      elif [[ -f "${SERVICE_FILE}" ]]; then
        svc_status="${C_YELLOW}已停止 (inactive)${C_RESET}"
      else
        svc_status="${C_YELLOW}未创建服务单元${C_RESET}"
      fi
    else
      svc_status="${C_YELLOW}未启用 systemd${C_RESET}"
    fi

    cfg_status="${C_YELLOW}未配置${C_RESET}"
    if [[ -f "${CONFIG_FILE}" ]]; then
      if [[ -f "${CLIENT_INFO_FILE}" ]]; then
        local ci_app ci_host ci_port ci_hop ci_cc
        ci_app="$(read_client_kv APPEARANCE || true)"
        ci_host="$(read_client_kv HOST || true)"
        ci_port="$(read_client_kv PORT || true)"
        ci_hop="$(read_client_kv HOP_PORTS || true)"
        ci_cc="$(read_client_kv CONGESTION || true)"
        cfg_status="${ci_app:-bud} | ${ci_host:-?}:${ci_port:-?}"
        [[ -n "${ci_hop}" ]] && cfg_status+=" (跳跃 ${ci_hop})"
        [[ -n "${ci_cc}" ]] && cfg_status+=" | ${ci_cc}"
      else
        cfg_status="已存在 config.json"
      fi
    fi

    users_status="0 位"
    if [[ -f "${CONFIG_FILE}" ]]; then
      local -a dash_users=()
      local _u _k
      while IFS=$'\t' read -r _u _k; do
        [[ -n "${_u}" ]] && dash_users+=("${_u}")
      done < <(list_bud_users_tsv || true)
      if [[ "${#dash_users[@]}" -gt 0 ]]; then
        local joined
        joined="$(printf '%s, ' "${dash_users[@]}")"
        joined="${joined%, }"
        users_status="${#dash_users[@]} 位 (${joined})"
      fi
    fi

    printf "\n%b====================================================================%b\n" "${C_CYAN}" "${C_RESET}"
    printf "%b  Rose Bud 管理面板%b (%s)\n" "${C_BOLD}${C_CYAN}" "${C_RESET}" "${INSTALL_DIR}"
    printf "%b--------------------------------------------------------------------%b\n" "${C_CYAN}" "${C_RESET}"
    printf "  核心程序 : %b\n" "${core_status}"
    printf "  运行状态 : %b\n" "${svc_status}"
    printf "  节点配置 : %b\n" "${cfg_status}"
    printf "  当前用户 : %s\n" "${users_status}"
    printf "%b--------------------------------------------------------------------%b\n" "${C_CYAN}" "${C_RESET}"
    printf "   1) 查看连接信息 / bud:// 分享链接与二维码\n"
    printf "   2) 查看全部用户与专属分享链接\n"
    printf "   3) 新增用户\n"
    printf "   4) 删除用户\n"
    printf "   5) 启动 / 重启 Bud 服务\n"
    printf "   6) 停止 Bud 服务\n"
    printf "   7) 查看服务状态与校验配置\n"
    printf "   8) 查看实时运行日志 (Ctrl+C 返回菜单)\n"
    printf "   9) 部署 / 重新配置 Bud 节点\n"
    printf "  10) 更新 Rose 核心与 bud 管理脚本\n"
    printf "  11) 删除配置文件与证书 (保留程序)\n"
    printf "  12) 卸载 Rose Bud (可选保留或彻底清除)\n"
    printf "   0) 退出管理面板\n"
    printf "%b====================================================================%b\n" "${C_CYAN}" "${C_RESET}"

    choice=""
    if ! menu_read_prompt "请选择操作 [0-12]: " choice; then
      printf "\n"
      break
    fi
    choice="${choice//[[:space:]]/}"
    [[ -n "${choice}" ]] || continue

    LAST_RC=0
    case "${choice}" in
      0|q|Q|exit)
        break
        ;;
      1)
        run_isolated do_show
        ;;
      2)
        run_isolated do_users
        ;;
      3)
        ADD_USER_NAME=""
        run_isolated do_add_user
        ;;
      4)
        DEL_USER_NAME=""
        run_isolated do_del_user
        ;;
      5)
        if [[ "${NO_SYSTEMD}" -eq 0 ]] && has_systemd && systemctl is-active --quiet "${SERVICE_NAME}" 2>/dev/null; then
          run_isolated do_restart
        else
          run_isolated do_start
        fi
        ;;
      6)
        run_isolated do_stop
        ;;
      7)
        run_isolated do_check
        if [[ "${LAST_RC}" -eq 0 && "${NO_SYSTEMD}" -eq 0 ]] && has_systemd; then
          run_isolated do_status
        fi
        ;;
      8)
        trap ':' INT
        run_isolated do_logs
        trap - INT
        ;;
      9)
        run_isolated do_reconfig
        ;;
      10)
        run_isolated do_update
        ;;
      11)
        run_isolated do_del_config
        ;;
      12)
        local confirm_uninst=""
        confirm_uninst="$(prompt_default "确认要卸载 Rose Bud 服务与程序吗? (y/n)" "n")"
        if [[ "${confirm_uninst,,}" == y* ]]; then
          run_isolated do_uninstall
          if [[ "${LAST_RC}" -eq 0 ]] && ! [[ -x "${BIN_PATH}" ]]; then
            break
          fi
        else
          info "已取消卸载。"
        fi
        ;;
      *)
        warn "无效选项: ${choice}（请输入 0-12）"
        ;;
    esac

    if [[ "${LAST_RC}" -ne 0 ]]; then
      warn "操作未完成（退出码: ${LAST_RC}）。"
    fi
    if ! menu_read_prompt "按回车返回管理菜单..." _pause; then
      printf "\n"
      break
    fi
  done
}

main() {
  ORIG_ARGS=("$@")
  parse_args "$@"
  case "${ACTION}" in
    menu|manage|panel)                 do_menu ;;
    install|upgrade)                   do_install ;;
    update)                            do_update ;;
    reconfig)                          do_reconfig ;;
    set-cc)                            do_set_cc ;;
    show|link)                         do_show ;;
    users|list-users)                  do_users ;;
    add-user)                          do_add_user ;;
    del-user|rm-user)                  do_del_user ;;
    del-config|rm-config|clean-config) do_del_config ;;
    check)                             do_check ;;
    status)                            do_status ;;
    start)                             do_start ;;
    stop)                              do_stop ;;
    logs)                              do_logs ;;
    restart)                           do_restart ;;
    purge)                             PURGE=1; do_uninstall ;;
    uninstall)                         do_uninstall ;;
    *)                                 die "未知动作: ${ACTION}" ;;
  esac
}

main "$@"
exit 0
}
