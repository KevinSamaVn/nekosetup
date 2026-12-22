#!/usr/bin/env bash
set -Eeuo pipefail
trap 'echo "Lỗi ở dòng $LINENO (lệnh: $BASH_COMMAND)" >&2' ERR

VERSION="8.5"

XDIR=${NEKO_XDIR:-/usr/local/etc/xray}
CONF=$XDIR/config.json
ENVF=${NEKO_ENVF:-/root/neko-secrets.env}
SAVED=${NEKO_SAVED:-/root/neko-setup.conf}
LINKS=${NEKO_LINKS:-/root/neko-links.txt}
LINKS_TSV=${LINKS%.txt}.tsv
DECOY=/var/www/decoy
LOG=${NEKO_LOG:-/var/log/neko-setup.log}
CERT_FILE=${NEKO_CERT_FILE:-/etc/ssl/cloudflare/origin.pem}
KEY_FILE=${NEKO_KEY_FILE:-/etc/ssl/cloudflare/origin.key}
VLESS_ENC=${NEKO_VLESS_ENC:-1}
CONN_IDLE=${NEKO_CONN_IDLE:-1800}
XPAD="100-1000"
POST_MS="10-20"
STAMP=$(date +%Y%m%d-%H%M%S)

PORT_XA=10001; PORT_XQ=10005; PORT_WS_BASE=10100
WS_ED=${NEKO_WS_ED:-2048}
VLESS_PAD=${NEKO_VLESS_PAD:-100-111-555}
XA443=none
CF_IPS_BUILTIN="173.245.48.0/20
103.21.244.0/22
103.22.200.0/22
103.31.4.0/22
141.101.64.0/18
108.162.192.0/18
190.93.240.0/20
188.114.96.0/20
197.234.240.0/22
198.41.128.0/17
162.158.0.0/15
104.16.0.0/13
104.24.0.0/14
172.64.0.0/13
131.0.72.0/22
2400:cb00::/32
2606:4700::/32
2803:f800::/32
2405:b500::/32
2405:8100::/32
2a06:98c0::/29
2c0f:f248::/32"
BLOCK_QUIC=${NEKO_BLOCK_QUIC:-1}
CF_HTTPS_PORTS=" 443 2053 2083 2087 2096 8443 "

# ---- Neko Panel, agent, tự chữa, tối ưu mạng (v8) ----
PANEL_DEFAULT="https://panel.nekovpn.org"
SELF_URL=${NEKO_SELF_URL:-https://raw.githubusercontent.com/KevinSamaVn/nekosetup/main/neko-setup.sh}
AGENT_VERSION="2.7"
AGENT_SHA256="d0ded38475999c20a68f8a0cc99babf3399961a762ee965e90ae2e8461161ee3"
AGENT_ENV=${NEKO_AGENT_ENV:-/etc/neko-agent.env}
AGENT_DIR=${NEKO_AGENT_DIR:-/opt/neko-agent}
AGENT_PY=$AGENT_DIR/agent.py
AGENT_STATE=${NEKO_AGENT_STATE:-/var/lib/neko-agent}
UNIT_DIR=${NEKO_UNIT_DIR:-/etc/systemd/system}
XLOG_DIR=${NEKO_XLOG_DIR:-/var/log/xray}
XRAY_SERVICE=${XRAY_SERVICE:-xray}
API_PORT_DEF=10085
TRUSTED_HDRS='["X-Real-IP", "CF-Connecting-IP", "X-Forwarded-For"]'
HEAL_CONF=${NEKO_HEAL_CONF:-/etc/neko-heal.conf}
HEAL_LOG=${NEKO_HEAL_LOG:-/var/log/neko-heal.log}
HEAL_STATE=$AGENT_STATE/heal.json
NET_CONF=${NEKO_NET_CONF:-/etc/neko-net.conf}
SYSCTL_FILE=${NEKO_SYSCTL_FILE:-/etc/sysctl.d/99-neko.conf}

KEYSPEC=(
  EN_CF80:flag EN_CF443:flag EN_WS:flag EN_XQ:flag EN_XA:flag EN_RE:flag EN_TCP:flag
  CF_ORIGIN:host
  CF80_ADDR:addr  CF80_PORT:port  CF80_HOST:host  CF80_PATH:path  CF80_NAME:name
  CF443_ADDR:addr CF443_PORT:port CF443_HOST:host CF443_PATH:path CF443_SNI:host CF443_NAME:name
  WS_ADDR:addr    WS_PORT:wsport  WS_HOST:host    WS_PATH:path    WS_SNI:host    WS_NAME:name
  XQ_ADDR:addr    XQ_PORT:wsport  XQ_HOST:host    XQ_PATH:path    XQ_SNI:host    XQ_NAME:name
  XA_ADDR:addr    XA_PORT:lport   XA_HOST:host    XA_PATH:path    XA_SNI:host    XA_NAME:name
  RE_ADDR:addr    RE_PORT:lport   RE_HOST:host    RE_PATH:path    RE_SNI:host    RE_TARGET:target RE_NAME:name
  TCP_ADDR:addr   TCP_PORT:lport  TCP_HOST:host   TCP_PATH:tpath  TCP_NAME:name
)
for _s in "${KEYSPEC[@]}"; do printf -v "${_s%%:*}" '%s' ""; done

CFG_IDS=(cf80 cf443 ws xq xa re tcp)
default_name() {
  local e=" ENCRYPTION"; [ "$VLESS_ENC" = 1 ] || e=""
  case $1 in
    cf80)  echo "VLESS WS ${CF80_PORT:-80}$e CLOUDFRONT" ;;
    cf443) echo "VLESS WS ${CF443_PORT:-443}$e TLS CLOUDFRONT" ;;
    ws)    echo "VLESS WS ${WS_PORT:-443}$e TLS CLOUDFLARE PROXY" ;;
    xq)    echo "VLESS XHTTP ${XQ_PORT:-443}$e QUIC TLS PACKET-UP CLOUDFLARE PROXY" ;;
    xa)    echo "VLESS XHTTP ${XA_PORT:-8443}$e TLS CLOUDFLARE PROXY" ;;
    re)    echo "VLESS XHTTP ${RE_PORT:-2443}$e REALITY" ;;
    tcp)   echo "VLESS TCP ${TCP_PORT:-2053}$e" ;;
  esac
}
cfg_name() { local v="${1^^}_NAME"; if [ -n "${!v:-}" ]; then echo "${!v}"; else default_name "$1"; fi; }
cfg_spec() { case $1 in
  cf80)  echo "CF_ORIGIN:host CF80_ADDR:addr CF80_PORT:port CF80_HOST:host CF80_PATH:path CF80_NAME:name" ;;
  cf443) echo "CF_ORIGIN:host CF443_ADDR:addr CF443_PORT:port CF443_HOST:host CF443_PATH:path CF443_SNI:host CF443_NAME:name" ;;
  ws)    echo "WS_ADDR:addr WS_PORT:wsport WS_HOST:host WS_PATH:path WS_SNI:host WS_NAME:name" ;;
  xq)    echo "XQ_ADDR:addr XQ_PORT:wsport XQ_HOST:host XQ_PATH:path XQ_SNI:host XQ_NAME:name" ;;
  xa)    echo "XA_ADDR:addr XA_PORT:lport XA_HOST:host XA_PATH:path XA_SNI:host XA_NAME:name" ;;
  re)    echo "RE_ADDR:addr RE_PORT:lport RE_HOST:host RE_PATH:path RE_SNI:host RE_TARGET:target RE_NAME:name" ;;
  tcp)   echo "TCP_ADDR:addr TCP_PORT:lport TCP_HOST:host TCP_PATH:tpath TCP_NAME:name" ;;
esac; }
enabled() { local v="EN_${1^^}"; [ "${!v:-0}" = 1 ]; }
has_cf()    { enabled cf80 || enabled cf443; }
has_nginx() { has_cf || enabled ws || enabled xq || enabled xa; }
kind_of()   { local s; for s in "${KEYSPEC[@]}"; do [ "${s%%:*}" = "$1" ] && { echo "${s##*:}"; return; }; done; return 0; }

ASSUME_YES=0; CONFIG_FILE=""; TTY_OK=0; QUICK=1; PUBLIC_IP=""; MODE="install"; ARG_UUID=""; HEAL_MODE=""; NET_ARGS=(); IPCHECK_SEC=""
STATE=${NEKO_STATE:-/etc/neko-setup.state}
SHARE=${NEKO_SHARE:-/usr/local/share/neko}
IS_TTY=0; [ -t 1 ] && IS_TTY=1
WARN_FILE=""
NEKO_TMP=(); ECHO_OFF=0; CERT_PASTED=0; DIAG_BAK=""
on_exit() {
  [ "$BASHPID" = "$$" ] || return 0
  if [ "$ECHO_OFF" = 1 ]; then stty echo </dev/tty 2>/dev/null || true; fi
  if [ -n "$DIAG_BAK" ] && [ -f "$DIAG_BAK" ]; then
    mv -f "$DIAG_BAK" "$CONF"; systemctl restart xray 2>/dev/null || true
    if grep -qs 'default 1' /etc/nginx/conf.d/neko-diag.conf; then printf 'map $host $neko_diag { default 0; }\n' > /etc/nginx/conf.d/neko-diag.conf; systemctl reload nginx 2>/dev/null || true; fi
  fi
  local f; for f in "${NEKO_TMP[@]:-}" "$WARN_FILE"; do [ -z "$f" ] || rm -f "$f"; done
  return 0
}
trap on_exit EXIT

if [ "$IS_TTY" = 1 ]; then C_B=$'\e[1m'; C_G=$'\e[32m'; C_R=$'\e[31m'; C_Y=$'\e[33m'; C_D=$'\e[2m'; C_C=$'\e[36m'; C_0=$'\e[0m'
else C_B=""; C_G=""; C_R=""; C_Y=""; C_D=""; C_C=""; C_0=""; fi
die()     { echo "${C_R}LỖI:${C_0} $*" >&2; exit 1; }
warn()    { echo "${C_Y}CẢNH BÁO:${C_0} $*" >&2; [ -z "$WARN_FILE" ] || echo "$*" >> "$WARN_FILE"; return 0; }
section() { printf '\n%s== %s ==%s\n' "$C_B" "$1" "$C_0"; }
hint()    { printf '      %s%s%s\n' "$C_D" "$1" "$C_0"; }
usage() {
  cat << USAGE
neko-setup v$VERSION — cài node Xray đa giao thức (7 cấu hình VLESS) trên VPS Ubuntu/Debian

  1) VLESS WS 80 ENCRYPTION CLOUDFRONT
  2) VLESS WS 443 ENCRYPTION TLS CLOUDFRONT
  3) VLESS WS 443 ENCRYPTION TLS CLOUDFLARE PROXY
  4) VLESS XHTTP 443 ENCRYPTION QUIC TLS PACKET-UP CLOUDFLARE PROXY
  5) VLESS XHTTP 8443 ENCRYPTION TLS CLOUDFLARE PROXY
  6) VLESS XHTTP 2443 ENCRYPTION REALITY
  7) VLESS TCP 2053 ENCRYPTION

Cách dùng:
  sudo bash neko-setup.sh                     cài đặt (nhập Origin Certificate, chọn cấu hình, xem lại rồi mới cài)
  sudo bash neko-setup.sh -c file.conf        nạp giá trị từ file làm gợi ý
  sudo bash neko-setup.sh -c file.conf -y     không hỏi, cài luôn
  sudo bash neko-setup.sh --cert              nhập lại Origin Certificate (ví dụ khi đổi tên miền)
  sudo bash neko-setup.sh --new-uuid [UUID]   đổi UUID của tất cả link, in link mới ngay
  sudo bash neko-setup.sh --uninstall [-y]    gỡ toàn bộ những gì script đã cài
  sudo bash neko-setup.sh --menu              mở menu lệnh (cài luôn lệnh nekomenu)
  sudo bash neko-setup.sh --join              đưa VPS lên Neko Panel bằng mật khẩu tạo trên panel
                                              (VPS trắng: cài 7 cấu hình trước rồi tự đưa lên panel)
  sudo bash neko-setup.sh --heal              chữa ngay: vá lại API/thống kê Xray nếu bị ghi đè
  sudo bash neko-setup.sh --net               menu tối ưu mạng: giảm ping, giảm lag, phản hồi nhanh, chống ngắt, swap
  sudo bash neko-setup.sh --net all           bật tất cả (xem thêm: neko-net help)
  sudo bash neko-setup.sh --update            cập nhật neko-setup (và agent) từ GitHub
  sudo bash neko-setup.sh --clean             dọn dung lượng ổ đĩa (nhật ký cũ, gói apt đã tải)
  sudo bash neko-setup.sh --ip-check [giây]   kiểm tra panel có nhận đúng IP thiết bị kết nối không
  bash neko-setup.sh -h                       xem trợ giúp

Biến môi trường cho --join: PANEL_URL, NEKO_NODE (tên hoặc auto), NEKO_PASSWORD, NEKO_TOKEN (cách cũ)
Sau khi cài có sẵn lệnh: nekomenu, neko-check, neko-diag, neko-cert, neko-uuid, neko-join, neko-heal, neko-net, neko-uninstall
USAGE
  exit 0
}

RE_DOMAIN='^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$'
RE_IPV4='^([0-9]{1,3}\.){3}[0-9]{1,3}$'

trim() { local v=$1; v=${v#"${v%%[![:space:]]*}"}; v=${v%"${v##*[![:space:]]}"}; printf '%s' "$v"; }

is_ipv4() {
  [[ $1 =~ $RE_IPV4 ]] || return 1
  local o x; IFS=. read -ra o <<< "$1"
  for x in "${o[@]}"; do [ "$((10#$x))" -le 255 ] || return 1; done
}

normalize() {
  case $1 in
    host|addr|target) printf '%s' "${2,,}" ;;
    path|tpath) local p=$2; while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do p=${p%/}; done; printf '%s' "$p" ;;
    *) printf '%s' "$2" ;;
  esac
}

validate() {
  local k=$1 v=$2
  case $k in
    flag)   [[ $v =~ ^[01]$ ]] || { echo "phải là 0 hoặc 1"; return 1; } ;;
    host)   [[ $v =~ $RE_DOMAIN ]] || { echo "phải là tên miền hợp lệ (ví dụ: example.com)"; return 1; } ;;
    addr)   [[ $v =~ $RE_DOMAIN ]] || is_ipv4 "$v" || { echo "phải là tên miền hoặc địa chỉ IPv4 hợp lệ"; return 1; } ;;
    path)   [[ $v =~ ^/[A-Za-z0-9._~/-]+$ && $v != *//* ]] \
              || { echo "phải bắt đầu bằng /, chỉ gồm chữ, số và . _ ~ - / (ví dụ: /nekopat)"; return 1; } ;;
    tpath)  [[ $v =~ ^/[A-Za-z0-9._~/-]*$ && $v != *//* ]] \
              || { echo "phải bắt đầu bằng /, chỉ gồm chữ, số và . _ ~ - / (để / nếu không dùng path)"; return 1; } ;;
    name)   [ "${#v}" -ge 1 ] && [ "${#v}" -le 80 ] || { echo "tên dài từ 1 đến 80 ký tự"; return 1; }
            [[ $v != *[\"\'\\\`\$]* && ! $v =~ [[:cntrl:]] ]] || { echo "tên không được chứa các ký tự \" ' \\ \` \$"; return 1; } ;;
    port|lport|wsport)
            [[ $v =~ ^[1-9][0-9]{0,4}$ ]] && [ "$v" -le 65535 ] || { echo "cổng phải là số từ 1 đến 65535 (không có số 0 ở đầu)"; return 1; }
            [ "$k" = port ] && return 0
            [ "$v" -ge 10000 ] && [ "$v" -le 10199 ] && { echo "cổng 10000-10199 được giữ cho kết nối nội bộ"; return 1; }
            [ "$v" = 22 ] && { echo "cổng 22 dành cho SSH, chọn cổng khác"; return 1; }
            if has_nginx; then
              [ "$v" = 80 ] && { echo "cổng 80 đã dành cho nginx, chọn cổng khác"; return 1; }
              [ "$k" = lport ] && [ "$v" = 443 ] && { echo "cổng 443 đã dành cho nginx, chọn cổng khác"; return 1; }
            fi
            return 0 ;;
    target) local th=${v%:*} tp=${v##*:}
            [[ $v == *:* && $th =~ $RE_DOMAIN && $tp =~ ^[0-9]{1,5}$ ]] && [ "$tp" -ge 1 ] && [ "$tp" -le 65535 ] \
              || { echo "phải có dạng tên-miền:cổng (ví dụ: example.com:443)"; return 1; } ;;
  esac
}

validate_all() {
  local id s var kind val msg bad=0 any=0
  for id in "${CFG_IDS[@]}"; do
    enabled "$id" || continue
    any=1
    for s in $(cfg_spec "$id"); do
      var=${s%%:*}; kind=${s##*:}; val=${!var:-}
      if [ -z "$val" ]; then
        [ "$kind" = name ] && continue
        echo "  ${C_R}✗${C_0} [$(cfg_name "$id")] $var: chưa có giá trị"; bad=1; continue
      fi
      if ! msg=$(validate "$kind" "$val"); then echo "  ${C_R}✗${C_0} [$(cfg_name "$id")] $var=\"$val\": $msg"; bad=1; fi
    done
  done
  [ "$any" = 1 ] || { echo "  ${C_R}✗${C_0} Chưa chọn cấu hình VLESS nào"; return 1; }
  [ "$bad" = 0 ] || return 1

  local seen=" " ports=() p label
  enabled ws  && ports+=("WS_PORT:$WS_PORT")
  enabled xa  && ports+=("XA_PORT:$XA_PORT")
  if enabled xq && ! { enabled ws && [ "$XQ_PORT" = 443 ] && [ "$WS_PORT" = 443 ]; }; then ports+=("XQ_PORT:$XQ_PORT"); fi
  enabled re  && ports+=("RE_PORT:$RE_PORT")
  enabled tcp && ports+=("TCP_PORT:$TCP_PORT")
  for p in "${ports[@]:-}"; do
    [ -n "$p" ] || continue
    label=${p%%:*}; val=${p##*:}
    if [[ $seen == *" $val "* ]]; then echo "  ${C_R}✗${C_0} Cổng $val bị dùng cho hai cấu hình khác nhau ($label)"; bad=1; fi
    seen+="$val "
  done
  local h id2 hv cfh=()
  if enabled cf80; then cfh+=("$CF80_HOST"); fi
  if enabled cf443; then cfh+=("$CF443_HOST"); fi
  if has_cf; then
    for id2 in ws xq xa; do
      enabled "$id2" || continue
      hv="${id2^^}_HOST"
      for h in "$CF_ORIGIN" "${cfh[@]}"; do
        [ -z "$h" ] || [ "$h" != "${!hv}" ] || { echo "  ${C_R}✗${C_0} [$(cfg_name "$id2")] Host ${!hv} không được trùng Origin/Host của CloudFront (Origin để mây xám, host Cloudflare Proxy phải mây cam)"; bad=1; }
      done
    done
  fi
  if has_cf; then
    for h in "${cfh[@]}"; do
      [ -z "$h" ] || [ "$h" != "$CF_ORIGIN" ] || { echo "  ${C_R}✗${C_0} Host CloudFront ($h) không được trùng Origin"; bad=1; }
    done
  fi
  if has_nginx && ! cert_ok; then
    echo "  ${C_R}✗${C_0} Chưa có Origin Certificate hợp lệ ($(cert_check "$CERT_FILE" "$KEY_FILE" || true)). Các cấu hình 1-5 cần chứng chỉ này"; bad=1
  fi
  if enabled xq && [ "$XQ_PORT" != 443 ]; then
    echo "  ${C_R}✗${C_0} [$(cfg_name xq)] Port $XQ_PORT: Cloudflare chỉ nhận HTTP/3 (QUIC) ở cổng 443, hãy đặt 443"; bad=1
  fi
  for p in "ws:$WS_PORT" "xa:$XA_PORT" "xq:$XQ_PORT"; do
    enabled "${p%%:*}" || continue
    [[ $CF_HTTPS_PORTS == *" ${p##*:} "* ]] || warn "Cổng ${p##*:} (${p%%:*}) không nằm trong danh sách cổng HTTPS Cloudflare Proxy hỗ trợ (443, 2053, 2083, 2087, 2096, 8443)"
  done
  return $bad
}

detect_ip() {
  local ip u
  for u in https://api.ipify.org https://ifconfig.me https://ipv4.icanhazip.com; do
    ip=$(curl -4 -fsS -m4 "$u" 2>/dev/null | tr -d '[:space:]') && is_ipv4 "$ip" && { echo "$ip"; return; }
  done
  ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="src"){print $(i+1); exit}}')
  is_ipv4 "${ip:-x}" && echo "$ip" || true
}

field() {
  local var=$1 kind=$2 label=$3 desc=$4 def=${5:-} cur ans msg
  cur=${!var:-}; [ -n "$cur" ] || cur=$def
  cur=$(normalize "$kind" "$cur")
  if [ "$QUICK" = 1 ] && [ -n "$cur" ] && validate "$kind" "$cur" >/dev/null; then
    printf -v "$var" '%s' "$cur"
    local pad=$((25 - ${#label})); [ "$pad" -ge 1 ] || pad=1
    printf '    • %s%*s%s%s%s\n' "$label" "$pad" "" "$C_C" "$cur" "$C_0"
    return
  fi
  echo "    ${C_B}$label${C_0}"
  hint "$desc"
  [ -z "$def" ] || hint "Mặc định: $def"
  while :; do
    if [ -n "$cur" ]; then read -r -p "    ▸ Nhập giá trị, Enter = [$cur]: " ans </dev/tty || die "Không đọc được dữ liệu nhập"
    else                   read -r -p "    ▸ Nhập giá trị (bắt buộc): "     ans </dev/tty || die "Không đọc được dữ liệu nhập"; fi
    ans=$(normalize "$kind" "$(trim "$ans")"); ans=${ans:-$cur}
    [ -n "$ans" ] || { echo "      ${C_R}✗ Mục này bắt buộc, không được để trống${C_0}"; continue; }
    if msg=$(validate "$kind" "$ans"); then printf -v "$var" '%s' "$ans"; return; fi
    echo "      ${C_R}✗ $msg${C_0}"
  done
}

cfg_header() {
  printf '\n  %s[%s] %s%s\n' "$C_B$C_G" "$1" "$2" "$C_0"
}

collect_cf80() {
  cfg_header 1 "$(cfg_name cf80)"
  field CF80_ADDR addr "Address" "Tên miền/IP app kết nối tới. Phải phân giải ra IP của CloudFront" "url.e.tiktok.com"
  field CF80_PORT port "Port" "Cổng kết nối của app (CloudFront nhận HTTP ở cổng 80)" "80"
  field CF80_HOST host "WebSocket Host" "Tên miền distribution bạn đã tạo, dạng dxxxx.cloudfront.net"
  field CF80_PATH path "WebSocket Path" "Đường dẫn WebSocket, phải khớp phía server" "/nekopat"
  field CF_ORIGIN host "Origin (dùng chung các cấu hình CloudFront)" "Tên miền đặt làm Origin trong CloudFront; phải trỏ về IP VPS này, nên để mây XÁM"
  field CF80_NAME name "Tên cấu hình" "Tên hiện trong app (phần sau dấu # của link)" "$(default_name cf80)"
}
collect_cf443() {
  cfg_header 2 "$(cfg_name cf443)"
  field CF443_ADDR addr "Address" "Tên miền/IP app kết nối tới. Phải phân giải ra IP của CloudFront" "url.e.tiktok.com"
  field CF443_PORT port "Port" "Cổng kết nối của app (CloudFront nhận HTTPS ở cổng 443)" "443"
  field CF443_HOST host "WebSocket Host" "Tên miền distribution bạn đã tạo, dạng dxxxx.cloudfront.net"
  field CF443_PATH path "WebSocket Path" "Đường dẫn WebSocket, phải khớp phía server" "/nekopat"
  field CF443_SNI host "SNI" "Để trống = dùng luôn WebSocket Host" "$CF443_HOST"
  field CF_ORIGIN host "Origin (dùng chung các cấu hình CloudFront)" "Tên miền đặt làm Origin trong CloudFront; phải trỏ về IP VPS này"
  field CF443_NAME name "Tên cấu hình" "Tên hiện trong app (phần sau dấu # của link)" "$(default_name cf443)"
}
collect_ws() {
  cfg_header 3 "$(cfg_name ws)"
  field WS_ADDR addr "Address" "Tên miền/IP app kết nối tới" "vnpt.nekovpn.top"
  field WS_PORT wsport "Port" "Cổng nginx lắng nghe và cũng là cổng trong link" "443"
  field WS_HOST host "WebSocket Host" "Tên miền đã bật Cloudflare Proxy (mây CAM) và trỏ về IP VPS"
  field WS_PATH path "WebSocket Path" "Đường dẫn WebSocket" "/nekopat"
  field WS_SNI host "SNI" "Để trống = dùng luôn WebSocket Host" "$WS_HOST"
  field WS_NAME name "Tên cấu hình" "Tên hiện trong app (phần sau dấu # của link)" "$(default_name ws)"
}
collect_xq() {
  cfg_header 4 "$(cfg_name xq)"
  field XQ_ADDR addr "Address" "Tên miền/IP app kết nối tới" "vnpt.nekovpn.top"
  field XQ_PORT wsport "Port" "Cổng trong link. Cloudflare chỉ nhận HTTP/3 (QUIC) ở cổng 443, nên phải là 443" "443"
  field XQ_HOST host "XHTTP Host" "Tên miền đã bật Cloudflare Proxy (mây CAM). Có thể trùng host WS, nginx tách theo path"
  field XQ_PATH path "XHTTP Path" "Đường dẫn XHTTP" "/nekopat"
  field XQ_SNI host "SNI" "Để trống = dùng luôn XHTTP Host" "$XQ_HOST"
  field XQ_NAME name "Tên cấu hình" "Tên hiện trong app (phần sau dấu # của link)" "$(default_name xq)"
  hint "App nói HTTP/3 (QUIC) với Cloudflare, chế độ packet-up. Cloudflare: bật Speed > Settings > HTTP/3. VPS không cần mở UDP"
}
collect_xa() {
  cfg_header 5 "$(cfg_name xa)"
  field XA_ADDR addr "Address" "Tên miền/IP app kết nối tới" "vnpt.nekovpn.top"
  field XA_PORT lport "Port" "Cổng nginx lắng nghe và cũng là cổng trong link" "8443"
  field XA_HOST host "XHTTP Host" "Tên miền đã bật Cloudflare Proxy (mây CAM) và trỏ về IP VPS"
  field XA_PATH path "XHTTP Path" "Đường dẫn XHTTP" "/nekopat"
  field XA_SNI host "SNI" "Để trống = dùng luôn XHTTP Host" "$XA_HOST"
  field XA_NAME name "Tên cấu hình" "Tên hiện trong app (phần sau dấu # của link)" "$(default_name xa)"
  hint "App dùng HTTP/2, chế độ packet-up (chế độ duy nhất qua được Cloudflare ở cổng khác 443)"
}
collect_re() {
  cfg_header 6 "$(cfg_name re)"
  field RE_ADDR addr "Address" "Tên miền để mây XÁM (DNS-only) hoặc IP công khai của VPS" "$PUBLIC_IP"
  field RE_PORT lport "Port" "Cổng Xray lắng nghe trực tiếp" "2443"
  field RE_HOST host "XHTTP Host" "Giá trị host trong link REALITY" "ybb.softbank.jp"
  field RE_PATH path "XHTTP Path" "Đường dẫn XHTTP" "/nekopat"
  field RE_SNI host "SNI" "Mặc định dùng luôn XHTTP Host. Phải là trang HTTPS thật hỗ trợ TLS 1.3 + h2" "$RE_HOST"
  field RE_TARGET target "Trang đích REALITY (host:cổng)" "Trang thật mà REALITY mượn bắt tay TLS" "$RE_SNI:443"
  field RE_NAME name "Tên cấu hình" "Tên hiện trong app (phần sau dấu # của link)" "$(default_name re)"
}
collect_tcp() {
  cfg_header 7 "$(cfg_name tcp)"
  field TCP_ADDR addr "Address" "Tên miền để mây XÁM (DNS-only) hoặc IP công khai của VPS" "$PUBLIC_IP"
  field TCP_PORT lport "Port" "Cổng Xray lắng nghe trực tiếp" "2053"
  field TCP_HOST host "HTTP Host" "Giá trị Host trong header HTTP giả" "ybb.softbank.jp"
  field TCP_PATH tpath "Path" "Đường dẫn trong header HTTP giả. Để / (mặc định) vì nhiều app làm mất path khi xuất link" "/"
  field TCP_NAME name "Tên cấu hình" "Tên hiện trong app (phần sau dấu # của link)" "$(default_name tcp)"
}

select_configs() {
  section "Bước 2: chọn cấu hình VLESS cần cài"
  local i=0 id mark any=0 ans tok
  for id in "${CFG_IDS[@]}"; do enabled "$id" && any=1; done
  if [ "$any" = 0 ]; then for id in "${CFG_IDS[@]}"; do printf -v "EN_${id^^}" 1; done; fi
  cat << MENU

  ${C_B}1. CLOUDFRONT${C_0} ${C_D}(Origin là tên miền mây XÁM trỏ về VPS)${C_0}
MENU
  for id in "${CFG_IDS[@]}"; do
    i=$((i+1))
    case $i in 3) printf '\n  %s2. CLOUDFLARE PROXY%s %s(mây CAM, tên miền trỏ về VPS)%s\n' "$C_B" "$C_0" "$C_D" "$C_0" ;;
               6) printf '\n  %s3. CLOUDFLARE DNS-ONLY%s %s(mây XÁM, kết nối thẳng tới VPS)%s\n' "$C_B" "$C_0" "$C_D" "$C_0" ;; esac
    enabled "$id" && mark="${C_G}[x]${C_0}" || mark="[ ]"
    printf '    %s %d) %s\n' "$mark" "$i" "$(cfg_name "$id")"
  done
  echo
  while :; do
    read -r -p "  ▸ Nhập số cấu hình cần cài, cách nhau bằng dấu phẩy (ví dụ 1,3,7), 'all' = tất cả, Enter = giữ như trên: " ans </dev/tty || die "Không đọc được dữ liệu nhập"
    ans=$(trim "${ans,,}"); ans=${ans// /}
    [ -n "$ans" ] || return 0
    if [ "$ans" = all ]; then for id in "${CFG_IDS[@]}"; do printf -v "EN_${id^^}" 1; done; return 0; fi
    local ok=1 picked=()
    IFS=, read -ra toks <<< "$ans"
    for tok in "${toks[@]}"; do [[ $tok =~ ^[1-7]$ ]] || { ok=0; break; }; picked+=("$tok"); done
    if [ "$ok" = 1 ] && [ "${#picked[@]}" -gt 0 ]; then
      for id in "${CFG_IDS[@]}"; do printf -v "EN_${id^^}" 0; done
      for tok in "${picked[@]}"; do printf -v "EN_${CFG_IDS[$((tok-1))]^^}" 1; done
      return 0
    fi
    echo "    ${C_R}✗ Chỉ nhập các số từ 1 đến 7, cách nhau bằng dấu phẩy${C_0}"
  done
}

select_mode() {
  section "Bước 3: chọn cách nhập thông tin"
  cat << MODE

    1) Nhanh      — dùng giá trị mặc định, chỉ hỏi những mục bắt buộc (tên miền của bạn)
    2) Tuỳ chỉnh  — hỏi từng mục của từng cấu hình, có thể đổi cả address, cổng, path

MODE
  local ans
  while :; do
    read -r -p "  ▸ Chọn 1 hoặc 2 [1]: " ans </dev/tty || die "Không đọc được dữ liệu nhập"
    case ${ans:-1} in 1) QUICK=1; return ;; 2) QUICK=0; return ;; esac
    echo "    ${C_R}✗ Chỉ nhập 1 hoặc 2${C_0}"
  done
}

collect_inputs() {
  local id v
  for id in "${CFG_IDS[@]}"; do v="${id^^}_NAME"; [ "${!v:-}" != "$(default_name "$id")" ] || printf -v "$v" '%s' ""; done
  select_configs
  select_mode
  section "Bước 4: nhập thông tin từng cấu hình"
  [ "$QUICK" = 0 ] || hint "Chế độ Nhanh: mục có giá trị mặc định được áp dụng luôn (hiện màu xanh), bạn chỉ cần nhập mục bắt buộc."
  enabled cf80  && collect_cf80
  enabled cf443 && collect_cf443
  enabled ws    && collect_ws
  enabled xq    && collect_xq
  enabled xa    && collect_xa
  enabled re    && collect_re
  enabled tcp   && collect_tcp
  return 0
}

show_summary() {
  section "Xem lại cấu hình"
  local n=0 id
  for id in "${CFG_IDS[@]}"; do
    n=$((n+1)); enabled "$id" || continue
    printf '\n  %s%d) %s%s\n' "$C_B" "$n" "$(cfg_name "$id")" "$C_0"
    case $id in
      cf80)  echo "     address=$CF80_ADDR  port=$CF80_PORT  host=$CF80_HOST  path=$CF80_PATH  origin=$CF_ORIGIN" ;;
      cf443) echo "     address=$CF443_ADDR  port=$CF443_PORT  host=$CF443_HOST  path=$CF443_PATH  sni=$CF443_SNI  origin=$CF_ORIGIN" ;;
      ws)    echo "     address=$WS_ADDR  port=$WS_PORT  host=$WS_HOST  path=$WS_PATH  sni=$WS_SNI" ;;
      xq)    echo "     address=$XQ_ADDR  port=$XQ_PORT  host=$XQ_HOST  path=$XQ_PATH  sni=$XQ_SNI  alpn=h3  mode=packet-up" ;;
      xa)    echo "     address=$XA_ADDR  port=$XA_PORT  host=$XA_HOST  path=$XA_PATH  sni=$XA_SNI  alpn=h2  mode=auto" ;;
      re)    echo "     address=$RE_ADDR  port=$RE_PORT  host=$RE_HOST  path=$RE_PATH  sni=$RE_SNI  target=$RE_TARGET" ;;
      tcp)   echo "     address=$TCP_ADDR  port=$TCP_PORT  host=$TCP_HOST  path=$TCP_PATH" ;;
    esac
  done
  if [ "$VLESS_ENC" = 1 ]; then echo; echo "  ${C_D}Tất cả cấu hình dùng VLESS Encryption; XHTTP thêm xPaddingBytes $XPAD.${C_0}"; fi
  local a
  for a in $(enabled cf80 && echo "$CF80_ADDR"; enabled cf443 && echo "$CF443_ADDR"); do
    getent ahostsv4 "$a" >/dev/null 2>&1 || warn "$a chưa phân giải được từ VPS này, link CloudFront sẽ không chạy nếu tên này không trỏ tới IP CloudFront"
  done
  cert_coverage_check
  return 0
}

load_config() {
  local f=$1 line key val kind legacy=0
  [ -r "$f" ] || die "Không đọc được file cấu hình: $f"
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(trim "$line"); [[ -z $line || $line == \#* || $line != *=* ]] && continue
    key=${line%%=*}; val=${line#*=}; val=$(trim "$val")
    val=${val#\"}; val=${val%\"}; val=${val#\'}; val=${val%\'}
    case $key in EN_XS) key=EN_XQ; legacy=1 ;; XS_ADDR|XS_HOST|XS_PATH|XS_SNI) key=XQ_${key#XS_} ;; esac
    kind=$(kind_of "$key"); [ -n "$kind" ] || continue
    printf -v "$key" '%s' "$(normalize "$kind" "$val")"
  done < "$f"
  if [ "$legacy" = 1 ] && [ -z "$XQ_PORT" ]; then XQ_PORT=443; fi
  local id v
  for id in "${CFG_IDS[@]}"; do
    v="${id^^}_NAME"
    if [[ ${!v:-} == "VLESS WEBSOCKET "* ]]; then printf -v "$v" '%s' "VLESS WS ${!v#VLESS WEBSOCKET }"; fi
  done
  return 0
}

save_config() {
  { echo "# Cấu hình neko-setup v$VERSION, tạo lúc $STAMP. Dùng lại: bash neko-setup.sh -c $SAVED"
    local s k v id
    for s in "${KEYSPEC[@]}"; do
      k=${s%%:*}; v=${!k:-}
      if [ "${s##*:}" = name ]; then id=${k%_NAME}; [ "$v" != "$(default_name "${id,,}")" ] || v=""; fi
      printf '%s="%s"\n' "$k" "$v"
    done; } > "$SAVED"
  chmod 600 "$SAVED"
}

WS_PATHS=(); CF_HOSTS=()
uniq_add() {
  local -n arr=$1; local x
  for x in "${arr[@]:-}"; do [ "$x" = "$2" ] && return 0; done
  arr+=("$2")
}
compute_routes() {
  WS_PATHS=(); CF_HOSTS=()
  enabled cf80  && { uniq_add WS_PATHS "$CF80_PATH";  uniq_add CF_HOSTS "$CF80_HOST"; }
  enabled cf443 && { uniq_add WS_PATHS "$CF443_PATH"; uniq_add CF_HOSTS "$CF443_HOST"; }
  enabled ws    && uniq_add WS_PATHS "$WS_PATH"
  return 0
}
path_idx() { local i; for i in "${!WS_PATHS[@]}"; do [ "${WS_PATHS[$i]}" = "$1" ] && { echo "$i"; return; }; done; }
ws_port() { echo $((PORT_WS_BASE + $(path_idx "$1"))); }
xh_port() { case $1 in xq) echo "$PORT_XQ" ;; xa) echo "$PORT_XA" ;; esac; }

urlenc() {
  local LC_ALL=C s=$1 out="" c i
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case $c in [A-Za-z0-9._~-]) out+=$c ;; *) printf -v c '%%%02X' "'$c"; out+=$c ;; esac
  done
  printf '%s' "$out"
}

state_get() { [ -f "$STATE" ] || return 0; grep -m1 "^$1=" "$STATE" | cut -d= -f2- || true; }
state_once() { touch "$STATE"; grep -q "^$1=" "$STATE" 2>/dev/null || echo "$1=$2" >> "$STATE"; }
state_set()  { touch "$STATE"; sed -i "/^$1=/d" "$STATE"; echo "$1=$2" >> "$STATE"; }
cert_pub() {
  if [ "$1" = cert ]; then openssl x509 -in "$2" -noout -pubkey 2>/dev/null || true
  else openssl pkey -in "$2" -pubout 2>/dev/null || true; fi
}
cert_check() {
  [ -s "$1" ] && [ -s "$2" ] || { echo "chưa có file $1 / $2"; return 1; }
  openssl x509 -in "$1" -noout >/dev/null 2>&1 || { echo "không đọc được chứng chỉ $1"; return 1; }
  openssl pkey -in "$2" -noout >/dev/null 2>&1 || { echo "không đọc được Private Key $2"; return 1; }
  local a b; a=$(cert_pub cert "$1"); b=$(cert_pub key "$2")
  [ -n "$a" ] && [ "$a" = "$b" ] || { echo "Private Key không khớp với chứng chỉ"; return 1; }
  openssl x509 -in "$1" -noout -checkend 0 >/dev/null 2>&1 || { echo "chứng chỉ đã hết hạn"; return 1; }
  return 0
}
cert_ok() { cert_check "$CERT_FILE" "$KEY_FILE" >/dev/null; }
cert_names() { openssl x509 -in "$1" -noout -ext subjectAltName 2>/dev/null | grep -oE 'DNS:[^, ]+' | sed 's/^DNS://' | tr '\n' ' ' || true; }
cert_end() { openssl x509 -in "$1" -noout -enddate 2>/dev/null | cut -d= -f2 || true; }
cert_covers() { [[ $(openssl x509 -in "$1" -noout -checkhost "$2" 2>/dev/null || true) == *"does match"* ]]; }
cert_hosts() {
  local hs=()
  if enabled ws; then uniq_add hs "$WS_HOST"; fi
  if enabled xq; then uniq_add hs "$XQ_HOST"; fi
  if enabled xa; then uniq_add hs "$XA_HOST"; fi
  echo "${hs[*]:-}"
}
cert_coverage_check() {
  local h
  cert_ok || return 0
  for h in $(cert_hosts); do
    cert_covers "$CERT_FILE" "$h" || warn "Origin Certificate không có tên miền $h (chứng chỉ hiện có: $(cert_names "$CERT_FILE")). Cloudflare sẽ báo lỗi 526 ở chế độ Full (strict): tạo chứng chỉ trong zone của $h rồi chạy sudo neko-cert"
  done
  return 0
}

PEM_BUF=""
read_pem() {
  local line got=0 blank=0 re_end='-----END [A-Z0-9 ]+-----$'
  PEM_BUF=""
  while IFS= read -r line </dev/tty; do
    line=$(trim "${line//$'\r'/}")
    if [ -z "$line" ]; then
      [ "$got" = 1 ] || continue
      blank=$((blank + 1)); [ "$blank" -lt 2 ] || return 1
      continue
    fi
    blank=0
    if [ "$got" = 0 ]; then
      [ "$line" != 0 ] || return 2
      [[ $line == -----BEGIN\ * ]] || return 1
    fi
    got=1
    PEM_BUF+="$line"$'\n'
    [[ $line =~ $re_end ]] && return 0
  done
  return 3
}
drain_tty() { local _x; while IFS= read -r -t 0.3 _x </dev/tty; do :; done; return 0; }

setup_cert() {
  local force=${1:-0} why tc tk rc fresh=1
  section "Bước 1: Origin Certificate (Cloudflare)"
  if [ "$force" != 1 ] && why=$(cert_check "$CERT_FILE" "$KEY_FILE"); then
    echo "  ${C_G}✔${C_0} VPS đã có Origin Certificate, bỏ qua bước này"
    hint "Tên miền: $(cert_names "$CERT_FILE")"
    hint "Hết hạn: $(cert_end "$CERT_FILE")"
    return 0
  fi
  if [ "$force" != 1 ] && { [ -e "$CERT_FILE" ] || [ -e "$KEY_FILE" ]; }; then
    echo "  ${C_Y}Chứng chỉ hiện có không dùng được: $why${C_0}"
  fi
  hint "Tạo tại Cloudflare (đúng zone của tên miền): SSL/TLS > Origin Server > Create Certificate."
  hint "Dán nguyên khối, gồm cả dòng -----BEGIN ...----- và -----END ...-----. Dán thiếu thì nhấn Enter 2 lần để dán lại."
  tc=$(mktemp); tk=$(mktemp); NEKO_TMP+=("$tc" "$tk"); chmod 600 "$tc" "$tk"
  while :; do
    echo
    if [ "$force" = 1 ]; then echo "  ▸ Dán Origin Certificate mới rồi Enter (gõ 0 rồi Enter = huỷ, giữ chứng chỉ cũ):"
    else echo "  ▸ Dán Origin Certificate rồi Enter (gõ 0 rồi Enter = bỏ qua, nếu chỉ dùng cấu hình 6, 7):"; fi
    rc=0; read_pem || rc=$?
    if [ "$rc" = 2 ] || [ "$rc" = 3 ]; then
      rm -f "$tc" "$tk"
      if [ "$force" = 1 ]; then echo "  ${C_Y}Đã huỷ, giữ nguyên chứng chỉ cũ${C_0}"; else echo "  ${C_Y}Bỏ qua bước Origin Certificate${C_0}"; fi
      return 1
    fi
    printf '%s' "$PEM_BUF" > "$tc"
    if [ "$rc" != 0 ] || [[ $PEM_BUF != *"-----BEGIN CERTIFICATE-----"* ]] || ! openssl x509 -in "$tc" -noout >/dev/null 2>&1; then
      echo "      ${C_R}✗ Đây không phải chứng chỉ hợp lệ (cần khối BEGIN CERTIFICATE ... END CERTIFICATE), dán lại${C_0}"; drain_tty; continue
    fi
    echo "  ${C_G}✔${C_0} Đã nhận chứng chỉ"
    echo "  ▸ Dán Private Key rồi Enter (nội dung key không hiện trên màn hình; gõ 0 rồi Enter = quay lại):"
    ECHO_OFF=1; stty -echo </dev/tty 2>/dev/null || true
    rc=0; read_pem || rc=$?
    stty echo </dev/tty 2>/dev/null || true; ECHO_OFF=0
    if [ "$rc" = 2 ] || [ "$rc" = 3 ]; then echo "      ${C_Y}Quay lại bước dán chứng chỉ${C_0}"; drain_tty; continue; fi
    printf '%s' "$PEM_BUF" > "$tk"
    if [ "$rc" != 0 ] || [[ $PEM_BUF != *"PRIVATE KEY-----"* ]] || ! openssl pkey -in "$tk" -noout >/dev/null 2>&1; then
      echo "      ${C_R}✗ Đây không phải Private Key hợp lệ, dán lại từ đầu${C_0}"; drain_tty; continue
    fi
    if ! why=$(cert_check "$tc" "$tk"); then echo "      ${C_R}✗ $why, dán lại từ đầu${C_0}"; drain_tty; continue; fi
    echo "  ${C_G}✔${C_0} Đã nhận Private Key"
    drain_tty
    break
  done
  if [ -e "$CERT_FILE" ] || [ -e "$KEY_FILE" ]; then fresh=0; fi
  mkdir -p "$(dirname "$CERT_FILE")" "$(dirname "$KEY_FILE")"
  if [ -f "$CERT_FILE" ]; then cp -a "$CERT_FILE" "$CERT_FILE.bak-$STAMP"; fi
  if [ -f "$KEY_FILE" ]; then cp -a "$KEY_FILE" "$KEY_FILE.bak-$STAMP"; fi
  install -m 644 "$tc" "$CERT_FILE"; install -m 600 "$tk" "$KEY_FILE"
  rm -f "$tc" "$tk"
  state_cert_path
  if [ "$fresh" = 1 ]; then state_once CERT_BY_NEKO 1; fi
  CERT_PASTED=1
  echo "  ${C_G}✔${C_0} Đã lưu Origin Certificate vào $CERT_FILE và $KEY_FILE"
  hint "Tên miền: $(cert_names "$CERT_FILE")"
  hint "Hết hạn: $(cert_end "$CERT_FILE")"
  return 0
}
state_cert_path() {
  local old; old=$(state_get CERT_FILE)
  if [ -n "$old" ] && [ "$old" != "$CERT_FILE" ]; then sed -i '/^CERT_BY_NEKO=/d' "$STATE"; fi
  state_set CERT_FILE "$CERT_FILE"; state_set KEY_FILE "$KEY_FILE"
}
pause_after_paste() {
  [ "$CERT_PASTED" = 1 ] || return 0
  local _x; read -r -p "  ▸ Nhấn Enter để tiếp tục: " _x </dev/tty || true
  CERT_PASTED=2
  return 0
}

do_cert() {
  [ "$TTY_OK" = 1 ] || die "Cần terminal để dán chứng chỉ"
  need_openssl
  local use_ngx=0 pre_ok=0
  if command -v nginx >/dev/null && [ -e /etc/nginx/sites-enabled/vpn ]; then
    use_ngx=1; if nginx -t >/dev/null 2>&1; then pre_ok=1; fi
  fi
  setup_cert 1 || return 0
  if [ "$use_ngx" = 1 ]; then
    if nginx -t >/dev/null 2>&1; then
      if systemctl is-active --quiet nginx; then
        if systemctl reload nginx; then echo "  ${C_G}✔${C_0} Đã nạp lại nginx với chứng chỉ mới"
        else warn "Không nạp lại được nginx. Xem: systemctl status nginx"; fi
      elif systemctl restart nginx; then echo "  ${C_G}✔${C_0} Đã khởi động nginx với chứng chỉ mới"
      else warn "nginx không khởi động được. Xem: systemctl status nginx"; fi
    elif [ "$pre_ok" = 1 ]; then
      if [ -f "$CERT_FILE.bak-$STAMP" ]; then cp -a "$CERT_FILE.bak-$STAMP" "$CERT_FILE"; fi
      if [ -f "$KEY_FILE.bak-$STAMP" ]; then cp -a "$KEY_FILE.bak-$STAMP" "$KEY_FILE"; fi
      die "nginx không chấp nhận chứng chỉ mới, đã khôi phục chứng chỉ cũ. Xem: nginx -t"
    else
      warn "Cấu hình nginx đang lỗi từ trước (không phải do chứng chỉ). Chứng chỉ mới đã được lưu. Xem: nginx -t"
    fi
  fi
  if [ -f "$SAVED" ]; then load_config "$SAVED"; cert_coverage_check; fi
  return 0
}
pad_ok() {
  [ "$1" = default ] && return 0
  local re='^[0-9]+-[0-9]+-[0-9]+(\.[0-9]+-[0-9]+-[0-9]+)*$' a b c
  [[ $1 =~ $re ]] || return 1
  IFS=- read -r a b c <<< "${1%%.*}"
  [ "$a" -ge 100 ] && [ "$b" -ge 35 ] && [ "$c" -ge "$b" ] && [ "$c" -le 60000 ]
}
need_openssl() {
  command -v openssl >/dev/null && return 0
  echo "Đang cài openssl..."
  { apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssl; } >/dev/null 2>&1 \
    || die "Không cài được openssl. Chạy: apt-get install -y openssl rồi chạy lại script"
  return 0
}
load_state_defaults() {
  local v
  if [ -z "${NEKO_CERT_FILE:-}" ]; then v=$(state_get CERT_FILE); [ -z "$v" ] || CERT_FILE=$v; fi
  if [ -z "${NEKO_KEY_FILE:-}" ]; then v=$(state_get KEY_FILE); [ -z "$v" ] || KEY_FILE=$v; fi
  if [ -z "${NEKO_VLESS_ENC:-}" ]; then v=$(state_get VLESS_ENC); [ -z "$v" ] || VLESS_ENC=$v; fi
  if [ -z "${NEKO_CONN_IDLE:-}" ]; then v=$(state_get CONN_IDLE); [ -z "$v" ] || CONN_IDLE=$v; fi
  if [ -z "${NEKO_WS_ED:-}" ]; then v=$(state_get WS_ED); [ -z "$v" ] || WS_ED=$v; fi
  if [ -z "${NEKO_BLOCK_QUIC:-}" ]; then v=$(state_get BLOCK_QUIC); [ -z "$v" ] || BLOCK_QUIC=$v; fi
  if [ -z "${NEKO_VLESS_PAD:-}" ]; then v=$(state_get VLESS_PAD); [ -z "$v" ] || VLESS_PAD=$v; fi
  return 0
}
state_add_port() {
  touch "$STATE"
  local cur; cur=$(state_get UFW_PORTS); [[ " $cur " == *" $1 "* ]] && return 0
  sed -i '/^UFW_PORTS=/d' "$STATE"; echo "UFW_PORTS=$(echo "$cur $1" | xargs)" >> "$STATE"
}

load_secrets() {
  # shellcheck disable=SC1090
  . "$ENVF"
  if [ "$VLESS_ENC" = 1 ]; then DEC=$(enc_pad "$ENC_DEC"); ENCP=$(enc_pad "$ENC_ENC"); else DEC=none; ENCP=none; fi
}
enc_pad() {
  local IFS=. a
  read -ra a <<< "$1"
  if [ "${#a[@]}" -eq 4 ] && [ "$VLESS_PAD" != default ]; then printf '%s.%s.%s.%s.%s' "${a[0]}" "${a[1]}" "${a[2]}" "$VLESS_PAD" "${a[3]}"
  else printf '%s' "$1"; fi
}

stage_check_system() {
  [ "$(id -u)" = 0 ] || die "Hãy chạy bằng root (sudo bash $0)"
  . /etc/os-release 2>/dev/null || true
  echo "Hệ điều hành: ${PRETTY_NAME:-không rõ}"
  case ${ID:-} in ubuntu|debian) ;; *) warn "Script được kiểm thử trên Ubuntu/Debian, hệ điều hành này (${ID:-?}) chưa được kiểm thử" ;; esac
  command -v apt-get >/dev/null || die "Không tìm thấy apt-get, script chỉ hỗ trợ Ubuntu/Debian"
  command -v systemctl >/dev/null || die "Không tìm thấy systemctl"
  local free_mb; free_mb=$(df -Pm / | awk 'NR==2{print $4}')
  [ "${free_mb:-0}" -ge 500 ] || die "Ổ đĩa còn quá ít (${free_mb} MB), cần ít nhất 500 MB"
  if has_nginx; then
    local why; why=$(cert_check "$CERT_FILE" "$KEY_FILE") || die "Origin Certificate không dùng được: $why. Chạy: sudo bash $0 --cert"
  fi
  local p owner ports=()
  has_nginx && ports+=(80 443)
  enabled ws  && ports+=("$WS_PORT"); enabled xa && ports+=("$XA_PORT"); enabled xq && ports+=("$XQ_PORT")
  enabled re  && ports+=("$RE_PORT"); enabled tcp && ports+=("$TCP_PORT")
  for p in "${ports[@]}"; do
    owner=$(ss -Hltnp "sport = :$p" 2>/dev/null | grep -oE 'users:\(\("[^"]+"' | head -1 || true)
    if [ -n "$owner" ] && ! [[ $owner == *xray* ]] && ! { has_nginx && [[ $owner == *nginx* ]]; }; then
      die "Cổng $p đang được chương trình khác dùng ($owner). Hãy tắt nó hoặc chọn cổng khác"
    fi
  done
  echo "Kiểm tra hệ thống: đạt"
}

stage_apt_update() { apt-get update -qq; }

stage_install_deps() {
  if has_nginx && ! dpkg -s nginx >/dev/null 2>&1; then state_once NGINX_BY_NEKO 1; fi
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssl curl python3 ca-certificates
  if has_nginx; then DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nginx; fi
}

stage_install_xray() {
  if ! command -v xray >/dev/null; then
    state_once XRAY_BY_NEKO 1
    echo "Chưa có Xray, đang cài bằng script chính thức của XTLS"
    local xi; xi=$(mktemp)
    curl -fsSL -o "$xi" https://github.com/XTLS/Xray-install/raw/main/install-release.sh || { rm -f "$xi"; die "Không tải được trình cài Xray"; }
    bash "$xi" install || { rm -f "$xi"; die "Trình cài Xray báo lỗi"; }
    rm -f "$xi"
    command -v xray >/dev/null || die "Cài Xray thất bại"
  fi
  xray version | sed -n 1p
  mkdir -p "$XDIR"
  if [ ! -f "$ENVF" ]; then
    local u
    u=$(python3 -c 'import json,re,sys
for i in json.load(open(sys.argv[1]))["inbounds"]:
    if i.get("protocol")!="vless": continue
    for c in i.get("settings",{}).get("clients",[]):
        if c.get("id") and not re.match(r"^[0-9a-f]{8}@neko$", str(c.get("email",""))): print(c["id"]); sys.exit()' "$CONF" 2>/dev/null || true)
    [ -n "$u" ] || u=$(xray uuid)
    (umask 077; printf 'UUID=%s\n' "$u" > "$ENVF")
  fi
  if ! grep -q '^RE_PRIVATE=' "$ENVF"; then
    local keys priv pub
    keys=$(xray x25519)
    priv=$(echo "$keys" | awk -F': *' '/^Private ?[Kk]ey/{print $2}')
    pub=$(echo "$keys"  | awk -F': *' '/Public ?[Kk]ey/{print $2}')
    [ -n "$priv" ] && [ -n "$pub" ] || die "Không đọc được khoá x25519"
    printf 'RE_PRIVATE=%s\nRE_PUBLIC=%s\nRE_SID=%s\n' "$priv" "$pub" "$(openssl rand -hex 8)" >> "$ENVF"
  fi
  if [ "$VLESS_ENC" = 1 ] && ! grep -q '^ENC_DEC=' "$ENVF"; then
    xray vlessenc 2>&1 | python3 -c '
import re,sys
t=sys.stdin.read(); i=t.find("X25519")
m=re.search(r"\"decryption\":\s*\"([^\"]+)\"\s*\"encryption\":\s*\"([^\"]+)\"", t[i:])
if not m: sys.exit(1)
print("ENC_DEC=%s\nENC_ENC=%s" % m.groups())' >> "$ENVF" \
      || die "Xray quá cũ, không có lệnh 'xray vlessenc' (cần >= 25.9.5). Hãy nâng cấp Xray hoặc đặt NEKO_VLESS_ENC=0"
  fi
  chmod 600 "$ENVF"
  [ -f "$CONF" ] && cp -a "$CONF" "$CONF.bak-$STAMP"
  return 0
}

ngx_ge() {
  local v a b c x y z
  v=$(nginx -v 2>&1 | sed -n 's#.*nginx/\([0-9][0-9.]*\).*#\1#p')
  [ -n "$v" ] || return 1
  IFS=. read -r a b c <<< "$v"; IFS=. read -r x y z <<< "$1"
  [ $((10#${a:-0} * 1000000 + 10#${b:-0} * 1000 + 10#${c:-0})) -ge $((10#$x * 1000000 + 10#$y * 1000 + 10#$z)) ]
}

ka_lines() {
  echo "    keepalive_timeout 1000s;"
  echo "    keepalive_requests 100000;"
  if [ "$NGX_OLD_H2" = 1 ]; then echo "    http2_idle_timeout 1000s;"; echo "    http2_max_requests 100000;"; fi
}

xh_location() {
  cat << EOF

    location $1/ {
        access_log /var/log/nginx/neko-diag.log nekodiag if=\$neko_diag;
        client_max_body_size 0;
        client_body_timeout 1h;
        grpc_pass grpc://neko_$2;
        grpc_set_header Host \$host;
        grpc_set_header X-Real-IP \$remote_addr;
        grpc_set_header X-Forwarded-For \$remote_addr;
        grpc_read_timeout 1h;
        grpc_send_timeout 1h;
    }
EOF
}

tls_lines() {
  cat << EOF
    ssl_certificate     $CERT_FILE;
    ssl_certificate_key $KEY_FILE;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 1d;
    ssl_buffer_size     4k;
    http2_max_concurrent_streams 512;
    root $DECOY;
EOF
  ka_lines
}

ws_location() {
  cat << EOF

    location = $1 {
        error_page 418 = @decoy;
        if (\$http_upgrade !~* "^websocket\$") { return 418; }
        access_log /var/log/nginx/neko-diag.log nekodiag if=\$neko_diag;
        proxy_pass http://127.0.0.1:$(ws_port "$1");
        proxy_http_version 1.1;
        proxy_redirect off;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection \$connection_upgrade;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$remote_addr;
        proxy_buffering off;
        proxy_request_buffering off;
        proxy_socket_keepalive on;
        proxy_connect_timeout 5s;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }
EOF
}

srv_tail() {
  cat << 'EOF'

    location @decoy { try_files /index.html =404; }
    location / { try_files $uri /index.html; }
}
EOF
}

gen_nginx_site() {
  local p h id
  NGX_OLD_H2=0; ngx_ge 1.19.7 || NGX_OLD_H2=1

  echo 'map $http_upgrade $connection_upgrade {'
  echo '    default upgrade;'
  echo '    ""      close;'
  echo '}'
  echo
  echo 'include /etc/nginx/cloudflare.conf;'
  for id in xq xa; do
    enabled "$id" || continue
    echo
    echo "upstream neko_$id {"
    echo "    server 127.0.0.1:$(xh_port "$id");"
    echo "    keepalive 64;"
    if ngx_ge 1.15.3; then echo "    keepalive_requests 100000;"; echo "    keepalive_timeout 600s;"; fi
    echo "}"
  done
  echo
  echo 'server {'
  echo '    listen 80 default_server backlog=4096;'
  echo '    listen 443 ssl http2 default_server backlog=4096;'
  if enabled ws && [ "$WS_PORT" != 443 ]; then echo "    listen $WS_PORT ssl http2 default_server;"; fi
  if enabled xa; then echo "    listen $XA_PORT ssl http2 default_server;"; fi
  if enabled xq && [ "$XQ_PORT" != 443 ]; then echo "    listen $XQ_PORT ssl http2 default_server;"; fi
  cat << EOF
    server_name _;
    ssl_certificate     /etc/ssl/certs/default.crt;
    ssl_certificate_key /etc/ssl/private/default.key;
    root $DECOY;
    location / { try_files \$uri /index.html; }
}
EOF

  if has_cf; then
    local cf_names=() cf_paths=()
    uniq_add cf_names "$CF_ORIGIN"
    for h in "${CF_HOSTS[@]}"; do uniq_add cf_names "$h"; done
    if enabled cf80; then uniq_add cf_paths "$CF80_PATH"; fi
    if enabled cf443; then uniq_add cf_paths "$CF443_PATH"; fi
    echo
    echo 'server {'
    echo '    listen 80;'
    echo '    listen 443 ssl http2;'
    echo "    server_name ${cf_names[*]};"
    echo
    tls_lines
    echo "    # CloudFront ghi IP thật của khách vào X-Forwarded-For: Xray và Neko Panel thấy đúng IP khách"
    echo "    real_ip_header X-Forwarded-For;"
    echo "    real_ip_recursive on;"
    echo "    include /etc/nginx/neko-cloudfront.conf;"
    for p in "${cf_paths[@]:-}"; do [ -z "$p" ] || ws_location "$p"; done
    srv_tail
  fi

  local xq_merge=0
  if enabled xq && enabled ws && [ "$XQ_PORT" = 443 ] && [ "$XQ_HOST" = "$WS_HOST" ]; then xq_merge=1; fi
  xa443_mode
  if enabled ws; then
    echo
    echo 'server {'
    echo '    listen 80;'
    echo '    listen 443 ssl http2;'
    if [ "$WS_PORT" != 443 ]; then echo "    listen $WS_PORT ssl http2;"; fi
    echo "    server_name $WS_HOST;"
    echo
    tls_lines
    ws_location "$WS_PATH"
    if [ "$xq_merge" = 1 ]; then xh_location "$XQ_PATH" xq; fi
    if [ "$XA443" = ws ]; then xh_location "$XA_PATH" xa; fi
    srv_tail
  fi

  for id in xq xa; do
    enabled "$id" || continue
    if [ "$id" = xq ] && [ "$xq_merge" = 1 ]; then continue; fi
    local host port path
    if [ "$id" = xa ]; then host=$XA_HOST; port=$XA_PORT; path=$XA_PATH
    else                    host=$XQ_HOST; port=$XQ_PORT; path=$XQ_PATH; fi
    echo
    echo 'server {'
    echo "    listen $port ssl http2;"
    if [ "$id" = xa ] && [ "$XA443" = own ]; then echo "    listen 443 ssl http2;"; fi
    echo "    server_name $host;"
    echo
    tls_lines
    xh_location "$path" "$id"
    if [ "$id" = xq ] && [ "$XA443" = xq ]; then xh_location "$XA_PATH" xa; fi
    srv_tail
  done
}
xa443_mode() {
  XA443=none
  enabled xa && [ "$XA_PORT" != 443 ] || return 0
  if enabled ws && [ "$XA_HOST" = "$WS_HOST" ]; then
    if enabled xq && [ "$XQ_HOST" = "$WS_HOST" ] && [ "$XA_PATH" = "$XQ_PATH" ]; then return 0; fi
    XA443=ws
  elif enabled xq && [ "$XA_HOST" = "$XQ_HOST" ]; then
    [ "$XA_PATH" = "$XQ_PATH" ] || XA443=xq
  else
    XA443=own
  fi
  return 0
}

stage_configure_nginx() {
  has_nginx || { echo "Không có cấu hình nào dùng nginx, bỏ qua"; return 0; }
  mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled /etc/ssl/private "$DECOY"
  [ -f /etc/nginx/sites-available/vpn ] && cp -a /etc/nginx/sites-available/vpn "/root/nginx-vpn.bak-$STAMP"
  [ -f /root/nginx.conf.orig ] || cp -a /etc/nginx/nginx.conf /root/nginx.conf.orig
  [ -f /etc/ssl/certs/default.crt ] || openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj /CN=default \
    -keyout /etc/ssl/private/default.key -out /etc/ssl/certs/default.crt 2>/dev/null
  # nginx nhận IP thật của thiết bị đi qua Cloudflare và CloudFront (panel đếm đúng thiết bị)
  local rd; rd=$(mktemp -d)
  echo "Cloudflare/CloudFront: $(ngx_realip_write "$rd" 2>/dev/null || true) dải IP"
  if [ -s "$rd/realip.conf" ]; then cat "$rd/realip.conf" > "$NGX_REALIP"; cat "$rd/cfront.conf" > "$NGX_CFRONT"; fi
  rm -rf "$rd"
  if [ ! -f "$DECOY/index.html" ]; then
    cat > "$DECOY/index.html" << 'DECOYEOF'
<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Welcome</title>
<style>body{margin:0;font:16px/1.6 system-ui,sans-serif;background:#f6f7f9;color:#222;display:grid;place-items:center;min-height:100vh}
main{max-width:520px;padding:32px;text-align:center}h1{font-size:28px;margin:0 0 8px}p{color:#667}</style></head>
<body><main><h1>Site under construction</h1><p>We are preparing something new. Please check back soon.</p></main></body></html>
DECOYEOF
  fi
  chown -R www-data:www-data "$DECOY" 2>/dev/null || true

  local nc=/etc/nginx/nginx.conf
  sed -i -E 's/^([[:space:]]*)worker_connections[[:space:]]+[0-9]+;/\1worker_connections 32768;/' $nc
  sed -i -E 's/^([[:space:]]*)#[[:space:]]*multi_accept on;/\1multi_accept on;/' $nc
  grep -q '^worker_rlimit_nofile' $nc || sed -i '1i worker_rlimit_nofile 262144;' $nc
  printf 'server_tokens off;\nreset_timedout_connection on;\nlog_format nekodiag '"'"'$msec $server_port $host $request_method $uri $status $request_time'"'"';\n' > /etc/nginx/conf.d/neko.conf
  printf 'map $host $neko_diag { default 0; }\n' > /etc/nginx/conf.d/neko-diag.conf
  gen_nginx_site > /etc/nginx/sites-available/vpn
  ln -sf /etc/nginx/sites-available/vpn /etc/nginx/sites-enabled/vpn
  rm -f /etc/nginx/sites-enabled/default
}

check_reality_target() {
  local rt
  rt=$(timeout 10 openssl s_client -connect "$RE_TARGET" -servername "$RE_SNI" -tls1_3 -alpn h2 </dev/null 2>/dev/null || true)
  [[ $rt == *"TLSv1.3"* ]] || warn "$RE_TARGET không bắt tay được TLS 1.3 từ VPS này, REALITY sẽ lỗi. Hãy chọn trang đích khác."
  [[ ${rt,,} == *"alpn protocol: h2"* ]] || warn "$RE_TARGET không báo h2, nên chọn trang có hỗ trợ h2."
  return 0
}

stage_configure_xray() {
  load_secrets
  if enabled re; then check_reality_target; fi
  local sniff='"sniffing": { "enabled": true, "destOverride": ["http","tls","quic"], "routeOnly": true }'
  local behind="\"sockopt\": { \"trustedXForwardedFor\": $TRUSTED_HDRS }"
  local direct='"sockopt": { "tcpKeepAliveIdle": 60, "tcpKeepAliveInterval": 30, "tcpFastOpen": true }'
  local users="\"clients\": [{ \"id\": \"$UUID\", \"level\": 0 }], \"decryption\": \"$DEC\""
  local INB=() p id

  for p in "${WS_PATHS[@]:-}"; do
    [ -n "$p" ] || continue
    INB+=("{
      \"tag\": \"vless-ws-$(path_idx "$p")\", \"listen\": \"127.0.0.1\", \"port\": $(ws_port "$p"), \"protocol\": \"vless\",
      \"settings\": { $users },
      \"streamSettings\": {
        \"network\": \"ws\", \"security\": \"none\",
        \"wsSettings\": { \"path\": \"$p\", \"heartbeatPeriod\": 30 },
        $behind
      },
      $sniff
    }")
  done
  for id in xq xa; do
    enabled "$id" || continue
    local xpath xmode
    case $id in
      xq)  xpath=$XQ_PATH;  xmode=packet-up ;;
      xa)  xpath=$XA_PATH;  xmode=auto ;;
    esac
    INB+=("{
      \"tag\": \"vless-xhttp-$id\", \"listen\": \"127.0.0.1\", \"port\": $(xh_port "$id"), \"protocol\": \"vless\",
      \"settings\": { $users },
      \"streamSettings\": {
        \"network\": \"xhttp\", \"security\": \"none\",
        \"xhttpSettings\": { \"path\": \"$xpath\", \"mode\": \"$xmode\", \"xPaddingBytes\": \"$XPAD\" },
        $behind
      },
      $sniff
    }")
  done
  if enabled re; then INB+=("{
      \"tag\": \"vless-reality\", \"listen\": \"0.0.0.0\", \"port\": $RE_PORT, \"protocol\": \"vless\",
      \"settings\": { $users },
      \"streamSettings\": {
        \"network\": \"xhttp\", \"security\": \"reality\",
        \"xhttpSettings\": { \"path\": \"$RE_PATH\", \"mode\": \"auto\", \"xPaddingBytes\": \"$XPAD\" },
        \"realitySettings\": {
          \"target\": \"$RE_TARGET\",
          \"serverNames\": [\"$RE_SNI\"],
          \"privateKey\": \"$RE_PRIVATE\",
          \"shortIds\": [\"$RE_SID\"]
        },
        $direct
      },
      $sniff
    }"); fi
  if enabled tcp; then
    local tpaths="\"$TCP_PATH\""; [ "$TCP_PATH" = / ] || tpaths+=", \"/\""
    INB+=("{
      \"tag\": \"vless-tcp-http\", \"listen\": \"0.0.0.0\", \"port\": $TCP_PORT, \"protocol\": \"vless\",
      \"settings\": { $users },
      \"streamSettings\": {
        \"network\": \"tcp\", \"security\": \"none\",
        \"tcpSettings\": {
          \"header\": {
            \"type\": \"http\",
            \"request\": {
              \"version\": \"1.1\", \"method\": \"GET\", \"path\": [$tpaths],
              \"headers\": {
                \"Host\": [\"$TCP_HOST\"],
                \"User-Agent\": [\"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36\"],
                \"Accept-Encoding\": [\"gzip, deflate\"], \"Connection\": [\"keep-alive\"], \"Pragma\": \"no-cache\"
              }
            },
            \"response\": {
              \"version\": \"1.1\", \"status\": \"200\", \"reason\": \"OK\",
              \"headers\": {
                \"Content-Type\": [\"text/html; charset=utf-8\"], \"Transfer-Encoding\": [\"chunked\"],
                \"Connection\": [\"keep-alive\"], \"Server\": [\"nginx\"], \"Pragma\": \"no-cache\"
              }
            }
          }
        },
        $direct
      },
      $sniff
    }")
  fi
  local joined="" n=0 quic_rule="" api_port dns
  for p in "${INB[@]}"; do [ "$n" = 0 ] || joined+=","$'\n'; joined+="    $p"; n=$((n+1)); done
  if [ "$BLOCK_QUIC" = 1 ]; then quic_rule=',
      { "type": "field", "network": "udp", "port": "443", "outboundTag": "block" }'; fi
  api_port=$(api_port_pick); dns=$(net_xray_dns)
  mkdir -p "$XLOG_DIR"
  # Luôn có: access log (agent biết IP khách, kích hoạt UUID), API + thống kê (agent thêm/gỡ UUID, đếm băng thông).
  # Thiếu các mục này thì Neko Panel báo "Xray không phản hồi" và khách mới không dùng được.
  cat > "$XDIR/config.new.json" << XRAYEOF
{
  "log": { "loglevel": "warning", "access": "$XLOG_DIR/access.log" },
  "api": { "tag": "api", "services": ["HandlerService", "StatsService", "RoutingService"] },
  "stats": {},
  "policy": {
    "levels": { "0": { "handshake": 8, "connIdle": $CONN_IDLE, "statsUserUplink": true, "statsUserDownlink": true } },
    "system": { "statsInboundUplink": true, "statsInboundDownlink": true }
  },
  "dns": {
    "servers": $dns,
    "queryStrategy": "UseIPv4",
    "enableParallelQuery": true,
    "serveStale": true,
    "serveExpiredTTL": 600
  },
  "inbounds": [
$joined,
    { "tag": "api", "listen": "127.0.0.1", "port": $api_port, "protocol": "dokodemo-door", "settings": { "address": "127.0.0.1" } }
  ],
  "outbounds": [
    { "tag": "direct", "protocol": "freedom", "streamSettings": { "sockopt": { "domainStrategy": "UseIPv4" } } },
    { "tag": "block", "protocol": "blackhole" },
    { "tag": "neko-limit", "protocol": "blackhole" }
  ],
  "routing": {
    "domainStrategy": "IPIfNonMatch",
    "rules": [
      { "type": "field", "inboundTag": ["api"], "outboundTag": "api" },
      { "type": "field", "ip": ["geoip:private"], "outboundTag": "block" },
      { "type": "field", "protocol": ["bittorrent"], "outboundTag": "block" }$quic_rule
    ]
  }
}
XRAYEOF
  echo "Đã tạo $n inbound VLESS + cổng API 127.0.0.1:$api_port"
  parse_patch < <(run_patch inspect "$XDIR/config.new.json" "$XLOG_DIR" "$api_port" 2>&1)
  [ "$PATCH_CHANGED" = 0 ] || { echo "Cấu hình mới còn thiếu cho panel: ${PATCH_CHANGES[*]}"; return 1; }
}

listen_ports() {
  local ports=()
  has_nginx && ports+=(80 443)
  enabled ws && ports+=("$WS_PORT"); enabled xa && ports+=("$XA_PORT"); enabled xq && ports+=("$XQ_PORT")
  enabled re && ports+=("$RE_PORT"); enabled tcp && ports+=("$TCP_PORT")
  printf '%s\n' "${ports[@]}" | awk '!s[$0]++' | tr '\n' ' '
}

stage_network_firewall() {
  ( set +eE +o pipefail; trap - ERR; net_apply_auto quiet ) || true
  echo "Tối ưu mạng: $(net_profile_label "$(net_get PROFILE)") (nước $(net_get COUNTRY), trễ tới VN $(net_get RTT_VN) ms)"
  fix_log_owner; xray_logrotate
  mkdir -p /etc/systemd/system/xray.service.d /etc/systemd/system/nginx.service.d
  printf '[Service]\nLimitNOFILE=1048576\nLimitNPROC=65535\nTasksMax=infinity\nRestart=always\nRestartSec=3\n' > /etc/systemd/system/xray.service.d/neko-limits.conf
  if has_nginx; then printf '[Service]\nLimitNOFILE=1048576\nRestart=always\nRestartSec=3\n' > /etc/systemd/system/nginx.service.d/neko-limits.conf
  else rm -f /etc/systemd/system/nginx.service.d/neko-limits.conf; fi
  printf '* soft nofile 1048576\n* hard nofile 1048576\nroot soft nofile 1048576\nroot hard nofile 1048576\n' > /etc/security/limits.d/99-neko.conf
  systemctl daemon-reload

  if command -v ufw >/dev/null && [[ $(ufw status 2>/dev/null) == *"Status: active"* ]]; then
    local p before; before=$(ufw status 2>/dev/null)
    for p in $(listen_ports); do
      grep -qE "^$p/tcp[[:space:]]" <<< "$before" || state_add_port "$p"
      ufw allow "$p/tcp" >/dev/null
    done
    # quy tắc 8388 của bản cũ: chỉ xoá nếu chính script đã mở (có trong state), không đụng quy tắc bạn tự thêm
    [[ " $(state_get UFW_PORTS) " != *" 8388 "* ]] || ufw delete allow 8388/tcp >/dev/null 2>&1 || true
    echo "Đã mở cổng trên ufw: $(listen_ports)"
  else
    echo "ufw không bật, bỏ qua (nhớ mở cổng ở firewall của nhà cung cấp VPS)"
  fi
  rm -f /etc/letsencrypt/renewal-hooks/deploy/neko-xray.sh /etc/letsencrypt/renewal-hooks/deploy/neko-nginx.sh \
        "$XDIR/certs/hy.crt" "$XDIR/certs/hy.key"
  sed -i '/^SS_KEY=/d; /^HY_AUTH=/d' "$ENVF"
  return 0
}

write_tools() {
  local ws_tests="" cf_tests="" xh_tests="" ws_pub="" dns="" cf_addrs="" ngx_ports="" xr_ports="" h
  enabled cf80  && { cf_tests+="$CF80_HOST|$CF80_PATH ";   cf_addrs+="$CF80_ADDR|$CF80_HOST ";   ws_tests+="$CF80_HOST|$CF80_PATH $CF_ORIGIN|$CF80_PATH "; dns+="$CF_ORIGIN "; }
  enabled cf443 && { cf_tests+="$CF443_HOST|$CF443_PATH "; cf_addrs+="$CF443_ADDR|$CF443_HOST "; ws_tests+="$CF443_HOST|$CF443_PATH $CF_ORIGIN|$CF443_PATH "; dns+="$CF_ORIGIN "; }
  enabled ws    && { ws_tests+="$WS_HOST|$WS_PATH "; ws_pub+="$WS_HOST|$WS_PORT|$WS_PATH "; dns+="$WS_HOST "; ngx_ports+="$WS_PORT "; }
  enabled xq    && { xh_tests+="xq|$XQ_HOST|$XQ_PORT|$XQ_PATH "; dns+="$XQ_HOST "; ngx_ports+="$XQ_PORT "; }
  enabled xa    && { xh_tests+="xa|$XA_HOST|$XA_PORT|$XA_PATH "; dns+="$XA_HOST "; ngx_ports+="$XA_PORT "; }
  xa443_mode
  if [ "$XA443" != none ]; then xh_tests+="xa|$XA_HOST|443|$XA_PATH "; fi
  enabled re    && { dns+="$RE_ADDR "; xr_ports+="$RE_PORT "; }
  enabled tcp   && { dns+="$TCP_ADDR "; xr_ports+="$TCP_PORT "; }
  has_nginx && ngx_ports="80 443 $ngx_ports"
  local d_origin=""; has_cf && d_origin=$CF_ORIGIN
  cat > /etc/neko-check.conf << CHECKCONF
WS_TESTS="$(printf '%s\n' $ws_tests | awk 'NF && !s[$0]++' | tr '\n' ' ')"
CF_TESTS="$(printf '%s\n' $cf_tests | awk 'NF && !s[$0]++' | tr '\n' ' ')"
CF_ADDRS="$cf_addrs"
DNS_HOSTS="$(printf '%s\n' $dns | awk '!s[$0]++' | tr '\n' ' ')"
NGX_PORTS="$(printf '%s\n' $ngx_ports | awk 'NF && !s[$0]++' | tr '\n' ' ')"
XRAY_PORTS="$xr_ports"
XH_TESTS="$xh_tests"
WS_PUB="$ws_pub"
CERT_FILE="$CERT_FILE"
CERT_HOSTS="$(cert_hosts)"
DECOY_HOST="${d_origin:-${WS_HOST:-${XQ_HOST:-$XA_HOST}}}"
CHECKCONF

  cat > /usr/local/bin/neko-diag << 'DIAGEOF'
#!/usr/bin/env bash
. /etc/neko-check.conf
echo "== Kết nối đang mở theo cổng"
for p in $NGX_PORTS $XRAY_PORTS; do printf '  :%-5s %s\n' "$p" "$(ss -Htn state established "( sport = :$p )" 2>/dev/null | wc -l)"; done
ss -s | sed -n 1,3p
echo "== Giới hạn file (đang dùng / tối đa)"
for s in xray nginx; do
  used=0; max=""
  for pid in $(pgrep -x $s); do
    used=$((used + $(ls /proc/$pid/fd 2>/dev/null | wc -l)))
    max=$(awk '/Max open files/{print $4}' /proc/$pid/limits)
  done
  echo "  $s: $used / ${max:-?}"
done
echo "== conntrack"
if [ -r /proc/sys/net/netfilter/nf_conntrack_count ]; then
  echo "  $(cat /proc/sys/net/netfilter/nf_conntrack_count) / $(cat /proc/sys/net/netfilter/nf_conntrack_max)"
else echo "  không dùng"; fi
echo "== Lỗi nginx gần đây"
grep -E 'worker_connections|Too many open files|accept4|upstream timed out|no live upstreams' /var/log/nginx/error.log 2>/dev/null | tail -5
echo "== Lỗi kernel gần đây"
dmesg 2>/dev/null | grep -iE 'conntrack|SYN flooding|out of memory|dropping' | tail -5
echo "== Tải"
uptime; free -m | sed -n 1,2p
DIAGEOF
  chmod +x /usr/local/bin/neko-diag

  cat > /usr/local/bin/neko-check << 'CHECKEOF'
#!/usr/bin/env bash
. /etc/neko-check.conf
UP=(-H 'Upgrade: websocket' -H 'Connection: Upgrade' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' -H 'Sec-WebSocket-Version: 13')
ok(){ printf '  [OK]   %s\n' "$1"; }
bad(){ printf '  [LỖI]  %s\n' "$1"; }
chk(){ if [ "$3" = "$2" ]; then ok "$1 ($3)"; else bad "$1: cần $2, nhận được ${3:-không có}"; fi; }
code(){ curl -s -m "$1" -o /dev/null -w '%{http_code}' "${@:2}" 2>/dev/null || true; }
echo "== Dịch vụ và cổng"
for s in xray nginx; do
  [ "$s" = nginx ] && [ -z "$NGX_PORTS" ] && continue
  [ "$(systemctl is-active $s 2>/dev/null)" = active ] && ok "$s đang chạy" || bad "$s không chạy"
done
for p in $NGX_PORTS $XRAY_PORTS; do [ -n "$(ss -Hltn "sport = :$p" 2>/dev/null)" ] && ok "TCP $p đang nghe" || bad "TCP $p không nghe"; done
if [ -n "$NGX_PORTS" ] && [ -f "$CERT_FILE" ]; then
  echo "== Origin Certificate ($CERT_FILE)"
  end=$(openssl x509 -in "$CERT_FILE" -noout -enddate 2>/dev/null | cut -d= -f2)
  if openssl x509 -in "$CERT_FILE" -noout -checkend 2592000 >/dev/null 2>&1; then ok "còn hạn đến $end"
  else bad "hết hạn hoặc còn dưới 30 ngày ($end): tạo chứng chỉ mới rồi chạy sudo neko-cert"; fi
  for h in $CERT_HOSTS; do
    if [[ $(openssl x509 -in "$CERT_FILE" -noout -checkhost "$h" 2>/dev/null) == *"does match"* ]]; then ok "chứng chỉ có tên miền $h"
    else bad "chứng chỉ KHÔNG có tên miền $h: Cloudflare sẽ báo lỗi 526. Tạo chứng chỉ trong zone của $h rồi chạy sudo neko-cert"; fi
  done
fi
if [ -n "$NGX_PORTS" ]; then
  echo "== nginx -> Xray (trực tiếp trên VPS)"
  chk "trang mạo danh" 200 "$(code 5 --noproxy '*' -H "Host: $DECOY_HOST" http://127.0.0.1/)"
  for t in $WS_TESTS; do
    chk "WebSocket, Host=${t%%|*}, path=${t##*|}" 101 "$(code 3 --noproxy '*' --http1.1 -H "Host: ${t%%|*}" "${UP[@]}" "http://127.0.0.1${t##*|}")"
  done
fi
if [ -n "$CF_TESTS" ]; then
  echo "== CloudFront"
  for t in $CF_TESTS; do
    h=${t%%|*}; p=${t##*|}
    chk "CloudFront -> origin ($h)" 200 "$(code 10 "http://$h/")"
    chk "CloudFront WebSocket ($h$p)" 101 "$(code 4 --http1.1 "${UP[@]}" "http://$h$p")"
    pop=$(curl -sI -m8 "http://$h/" 2>/dev/null | awk -F': ' 'tolower($1)=="x-amz-cf-pop"{print $2}' | tr -d '\r')
    echo "  máy chủ CloudFront phục vụ: ${pop:-không rõ}"
  done
fi
if [ -n "$CF_ADDRS" ]; then
  echo "== Address của link CloudFront"
  for t in $(printf '%s\n' $CF_ADDRS | awk '!s[$0]++'); do
    a=${t%%|*}; h=${t##*|}
    ip=$(getent ahostsv4 "$a" | awk 'NR==1{print $1}')
    if [ -z "$ip" ]; then bad "$a không phân giải được"
    else chk "$a ($ip) dẫn tới distribution $h" 200 "$(code 10 --resolve "$h:80:$ip" "http://$h/")"; fi
  done
fi
if [ -n "$WS_PUB" ]; then
  echo "== WebSocket qua Cloudflare"
  for t in $WS_PUB; do
    IFS='|' read -r wh wp wpath <<< "$t"
    r=$(code 6 --http1.1 "${UP[@]}" "https://$wh:$wp$wpath")
    case $r in
      101) ok "https://$wh:$wp$wpath (101)" ;;
      526) bad "https://$wh:$wp$wpath: 526 = chứng chỉ Origin không có tên miền $wh (sửa: sudo neko-cert)" ;;
      525) bad "https://$wh:$wp$wpath: 525 = Cloudflare không bắt tay SSL được với VPS" ;;
      52[0-4]) bad "https://$wh:$wp$wpath: $r = Cloudflare không kết nối được tới VPS (firewall, cổng, DNS)" ;;
      000) bad "https://$wh:$wp$wpath: không kết nối được (DNS, mây cam, cổng?)" ;;
      *) bad "https://$wh:$wp$wpath: cần 101, nhận được ${r:-không có}" ;;
    esac
  done
fi
for t in $XH_TESTS; do
  IFS='|' read -r id xh xp xpath <<< "$t"
  if [ "$id" = xq ]; then n="XHTTP QUIC $xp"; else n="XHTTP $xp"; fi
  echo "== $n ($xh$xpath)"
  chk "nginx -> Xray (HTTP/2, trực tiếp trên VPS)" 400 "$(code 6 --noproxy '*' --http2 -k --resolve "$xh:$xp:127.0.0.1" -X POST "https://$xh:$xp$xpath/neko-check")"
  chk "nginx -> Xray (HTTP/1.1, trực tiếp trên VPS)" 400 "$(code 6 --noproxy '*' --http1.1 -k --resolve "$xh:$xp:127.0.0.1" -X POST "https://$xh:$xp$xpath/neko-check")"
  hdr=$(curl -s -m8 -o /dev/null -D - "https://$xh:$xp/" 2>/dev/null | tr -d '\r')
  if [ -z "$hdr" ]; then
    if [ -n "$(curl -sk -m8 -o /dev/null -D - "https://$xh:$xp/" 2>/dev/null)" ]; then
      bad "$xh trả lời bằng chứng chỉ Origin (không phải của Cloudflare): tên miền đang mây xám, hãy bật mây cam"
    else bad "Không kết nối được https://$xh:$xp qua tên miền công khai (DNS, mây cam, cổng?)"; fi
  elif grep -qi '^server: *cloudflare' <<< "$hdr"; then ok "$xh đi qua Cloudflare (mây cam)"
  else bad "$xh chưa đi qua Cloudflare: bật mây cam cho tên miền này"; fi
  if [ "$id" = xq ] && [ -n "$hdr" ]; then
    if grep -qiE '^alt-svc:.*h3=' <<< "$hdr"; then ok "Cloudflare đã bật HTTP/3 (QUIC) cho $xh"
    else bad "Chưa thấy HTTP/3: Cloudflare > Speed > Settings > Protocol Optimization > HTTP/3 = On (và dùng cổng 443)"; fi
  fi
  pub=$(code 8 -k -X POST "https://$xh:$xp$xpath/neko-check")
  case $pub in
    400) ok "Qua tên miền công khai: yêu cầu tới được Xray (400)" ;;
    526) bad "526 = chứng chỉ Origin không có tên miền $xh (sửa: sudo neko-cert)" ;;
    525) bad "525 = Cloudflare không bắt tay SSL được với VPS" ;;
    52[0-4]) bad "$pub = Cloudflare không kết nối được tới VPS (firewall, cổng, DNS)" ;;
    000) bad "Không gửi được yêu cầu qua tên miền công khai" ;;
    *)   bad "Qua tên miền công khai nhận mã $pub (cần 400): Cloudflare/nginx đang chặn hoặc đổi yêu cầu" ;;
  esac
done
echo "== Tên miền có DNS"
for h in $DNS_HOSTS; do
  [[ $h =~ ^[0-9.]+$ ]] && { ok "$h là địa chỉ IP"; continue; }
  getent ahostsv4 "$h" >/dev/null && ok "$h có DNS" || bad "$h chưa có DNS"
done
echo "== Tối ưu mạng"
NE=$(grep -m1 '^NET_EXPECT=' /etc/neko-net.conf 2>/dev/null | cut -d= -f2- | tr -d '"')
[ -n "$NE" ] || NE="net.ipv4.tcp_congestion_control:bbr net.core.default_qdisc:fq net.ipv4.tcp_mtu_probing:1"
for k in $NE; do chk "${k%%:*}" "${k##*:}" "$(sysctl -n "${k%%:*}" 2>/dev/null | tr -s '\t ' ' ')"; done
IFC=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}')
if [ -n "$IFC" ] && command -v tc >/dev/null; then
  QD=$(tc qdisc show dev "$IFC" 2>/dev/null)
  if grep -q 'qdisc fq ' <<< "$QD"; then ok "card mạng $IFC dùng fq (BBR đẩy gói đều)"; else bad "card mạng $IFC chưa dùng fq: chạy nekomenu > 13 > 6"; fi
fi
if [ -f /etc/neko-agent.env ]; then
  echo "== Neko Panel"
  [ "$(systemctl is-active neko-agent 2>/dev/null)" = active ] && ok "neko-agent đang chạy" || bad "neko-agent không chạy (journalctl -u neko-agent -n 30)"
  XS=$(grep -m1 '^XRAY_SERVER=' /etc/neko-agent.env | cut -d= -f2); XS=${XS:-127.0.0.1:10085}
  XB=$(grep -m1 '^XRAY_BIN=' /etc/neko-agent.env | cut -d= -f2); XB=${XB:-xray}
  if "$XB" api statsquery --server="$XS" >/dev/null 2>&1; then ok "API Xray $XS trả lời (panel thấy 'Xray đang chạy')"
  else bad "API Xray $XS không trả lời: panel sẽ báo 'Xray không phản hồi'. Sửa: neko-heal"; fi
  XC=$(grep -m1 '^XRAY_CONFIG=' /etc/neko-agent.env | cut -d= -f2); XC=${XC:-/usr/local/etc/xray/config.json}
  if grep -q '"neko-limit"' "$XC" 2>/dev/null && grep -q 'RoutingService' "$XC" 2>/dev/null; then ok "giới hạn thiết bị: Xray đủ cấu hình (bật/tắt trên Panel > Kết nối)"
  else bad "giới hạn thiết bị: Xray thiếu cấu hình, chạy nekomenu > 12 > 3"; fi
  [ "$(systemctl is-active neko-heal.timer 2>/dev/null)" = active ] && ok "Agent tự chữa đang bật" || bad "Agent tự chữa đang tắt (bật: nekomenu > 12)"
fi
CHECKEOF
  chmod +x /usr/local/bin/neko-check
}
self_path() {
  local s; s=$(readlink -f "$0" 2>/dev/null || true)
  if [ -f "$s" ] && [[ $s != /dev/* && $s != /proc/* ]]; then printf '%s' "$s"
  elif [ -f "$SHARE/neko-setup.sh" ]; then printf '%s' "$SHARE/neko-setup.sh"; fi
  return 0
}
# tải neko-setup từ GitHub và kiểm tra SHA256 trước khi dùng (root sẽ chạy tệp này).
# SHA256 đúng lấy từ: NEKO_SELF_SHA256 (ghim tay) > tệp "$SELF_URL.sha256" đặt cạnh script. NEKO_SKIP_SHA=1 bỏ qua (không khuyên dùng).
self_fetch() {   # self_fetch <tệp đích> <giây chờ> : 0 nếu tải được và SHA256 khớp
  local dest=$1 to=${2:-60} want="" got hf
  curl -fsSL -m "$to" -o "$dest" "$SELF_URL" || { echo "  Không tải được $SELF_URL" >&2; return 1; }
  if ! bash -n "$dest" 2>/dev/null || ! grep -q '^VERSION="' "$dest"; then echo "  Tệp tải về bị lỗi (không phải neko-setup)" >&2; return 1; fi
  if [ "${NEKO_SKIP_SHA:-0}" = 1 ]; then echo "  CẢNH BÁO: bỏ qua kiểm tra SHA256 (NEKO_SKIP_SHA=1)" >&2; return 0; fi
  got=$(sha256sum "$dest" | cut -d' ' -f1)
  if [ -n "${NEKO_SELF_SHA256:-}" ]; then want=${NEKO_SELF_SHA256,,}
  else
    hf=$(mktemp)
    if curl -fsSL -m 20 -o "$hf" "$SELF_URL.sha256" 2>/dev/null; then want=$(awk 'NR==1{print tolower($1)}' "$hf"); fi
    rm -f "$hf"
  fi
  if ! [[ $want =~ ^[0-9a-f]{64}$ ]]; then
    echo "  Không lấy được SHA256 để đối chiếu ($SELF_URL.sha256), từ chối dùng bản tải về" >&2; return 1
  fi
  if [ "$got" != "$want" ]; then echo "  SHA256 KHÔNG KHỚP (tải về $got, mong đợi $want), từ chối dùng bản tải về" >&2; return 1; fi
  return 0
}
# chép script vào $SHARE; chạy bằng "bash <(curl ...)" thì tải bản đầy đủ từ GitHub (trước đây bỏ qua nên nekomenu báo thiếu tệp)
install_self() {
  local s t; mkdir -p "$SHARE"
  s=$(readlink -f "$0" 2>/dev/null || true)
  if [ -f "$s" ] && [[ $s != /dev/* && $s != /proc/* ]]; then
    [ "$s" = "$SHARE/neko-setup.sh" ] || install -m 755 "$s" "$SHARE/neko-setup.sh"
    return 0
  fi
  t=$(mktemp)
  if self_fetch "$t" 60; then
    install -m 755 "$t" "$SHARE/neko-setup.sh"; rm -f "$t"; return 0
  fi
  rm -f "$t"; echo "Không tải/kiểm tra được $SELF_URL để cài lệnh nekomenu" >&2; return 1
}
install_commands() {
  install_self || true
  local c f
  for c in "neko-uuid:--new-uuid" "neko-uninstall:--uninstall" "neko-cert:--cert" "nekomenu:--menu" "neko-join:--join" "neko-heal:--heal" "neko-net:--net" "neko-ipcheck:--ip-check"; do
    f=/usr/local/bin/${c%%:*}
    cat > "$f" << WRAPEOF
#!/usr/bin/env bash
S=$SHARE/neko-setup.sh
[ -x "\$S" ] || { echo "Không tìm thấy \$S. Tải lại neko-setup.sh rồi chạy: sudo bash neko-setup.sh ${c##*:}"; exit 1; }
if [ "\$(id -u)" != 0 ] && command -v sudo >/dev/null; then exec sudo bash "\$S" ${c##*:} "\$@"; fi
exec bash "\$S" ${c##*:} "\$@"
WRAPEOF
    chmod +x "$f"
  done
  return 0
}
stage_install_tools() { write_tools; }

stage_validate() {
  if has_nginx; then nginx -t; fi
  xray run -test -c "$XDIR/config.new.json"
  mv "$XDIR/config.new.json" "$CONF"; chmod 644 "$CONF"
  echo "Cấu hình hợp lệ và đã được áp dụng"
}

stage_restart() {
  if has_nginx; then systemctl enable --now nginx >/dev/null 2>&1 || true; systemctl restart nginx; fi
  systemctl enable xray >/dev/null 2>&1 || true
  systemctl restart xray
}

stage_verify() {
  local s p t
  for s in xray $(has_nginx && echo nginx); do
    [ "$(systemctl is-active "$s")" = active ] || die "Dịch vụ $s không chạy. Xem: journalctl -u $s -e --no-pager"
  done
  for p in $(listen_ports); do
    for t in $(seq 1 15); do [ -n "$(ss -Hltn "sport = :$p" 2>/dev/null)" ] && continue 2; sleep 1; done
    die "Cổng $p chưa được lắng nghe sau 15 giây"
  done
  echo "Các dịch vụ và cổng đều hoạt động"
}

cfg_tag() {
  case $1 in
    cf80)  echo "vless-ws-$(path_idx "$CF80_PATH")" ;;
    cf443) echo "vless-ws-$(path_idx "$CF443_PATH")" ;;
    ws)    echo "vless-ws-$(path_idx "$WS_PATH")" ;;
    xq)    echo vless-xhttp-xq ;;
    xa)    echo vless-xhttp-xa ;;
    re)    echo vless-reality ;;
    tcp)   echo vless-tcp-http ;;
  esac
}
stage_links() {
  load_secrets
  compute_routes
  local x xp tp=""
  x=$(urlenc "{\"xPaddingBytes\":\"$XPAD\"}")
  xp=$(urlenc "{\"xPaddingBytes\":\"$XPAD\",\"scMinPostsIntervalMs\":\"$POST_MS\"}")
  [ "$TCP_PATH" = / ] || tp="&path=$(urlenc "$TCP_PATH")"
  wsp() { if [ "$WS_ED" -gt 0 ]; then urlenc "$1?ed=$WS_ED"; else urlenc "$1"; fi; }
  {
    if enabled cf80;  then echo "vless://$UUID@$CF80_ADDR:$CF80_PORT?encryption=$ENCP&security=none&type=ws&host=$CF80_HOST&path=$(urlenc "$CF80_PATH")#$(urlenc "$(cfg_name cf80)")"; fi
    if enabled cf443; then echo "vless://$UUID@$CF443_ADDR:$CF443_PORT?encryption=$ENCP&security=tls&sni=$CF443_SNI&type=ws&host=$CF443_HOST&path=$(wsp "$CF443_PATH")#$(urlenc "$(cfg_name cf443)")"; fi
    if enabled ws;    then echo "vless://$UUID@$WS_ADDR:$WS_PORT?encryption=$ENCP&security=tls&sni=$WS_SNI&type=ws&host=$WS_HOST&path=$(wsp "$WS_PATH")#$(urlenc "$(cfg_name ws)")"; fi
    if enabled xq;    then echo "vless://$UUID@$XQ_ADDR:$XQ_PORT?encryption=$ENCP&security=tls&sni=$XQ_SNI&alpn=h3&type=xhttp&host=$XQ_HOST&path=$(urlenc "$XQ_PATH")&mode=packet-up&extra=$xp#$(urlenc "$(cfg_name xq)")"; fi
    if enabled xa;    then echo "vless://$UUID@$XA_ADDR:$XA_PORT?encryption=$ENCP&security=tls&sni=$XA_SNI&alpn=h2&type=xhttp&host=$XA_HOST&path=$(urlenc "$XA_PATH")&mode=auto&extra=$xp#$(urlenc "$(cfg_name xa)")"; fi
    if enabled re;    then echo "vless://$UUID@$RE_ADDR:$RE_PORT?encryption=$ENCP&security=reality&sni=$RE_SNI&fp=chrome&pbk=$RE_PUBLIC&sid=$RE_SID&type=xhttp&host=$RE_HOST&path=$(urlenc "$RE_PATH")&mode=auto&extra=$x#$(urlenc "$(cfg_name re)")"; fi
    if enabled tcp;   then echo "vless://$UUID@$TCP_ADDR:$TCP_PORT?encryption=$ENCP&security=none&type=tcp&headerType=http&host=$TCP_HOST$tp#$(urlenc "$(cfg_name tcp)")"; fi
  } > "$LINKS"
  chmod 600 "$LINKS"
  local id lk
  for id in "${CFG_IDS[@]}"; do
    enabled "$id" || continue
    lk=$(grep -m1 "#$(urlenc "$(cfg_name "$id")")\$" "$LINKS" || true)
    [ -z "$lk" ] || printf '%s\t%s\t%s\n' "$(cfg_tag "$id")" "$(cfg_name "$id")" "$lk"
  done > "$LINKS_TSV"
  chmod 600 "$LINKS_TSV"
  echo "Đã tạo $(wc -l < "$LINKS") link"
}

STAGE_TOTAL=11; STAGE_NO=0
bar() {
  local d=$1 t=$2 w=10 f; f=$((d * w / t))
  printf '[%s%s] %d/%d %d%%' "$(printf '%*s' "$f" '' | tr ' ' '#')" "$(printf '%*s' "$((w - f))" '' | tr ' ' '-')" "$d" "$t" "$((d * 100 / t))"
}
term_cols() { local c; c=$(tput cols 2>/dev/null || true); [[ $c =~ ^[0-9]+$ ]] && [ "$c" -ge 20 ] && echo "$c" || echo 72; }
status_line() {
  local pre=$1 title=$2 b=$3 cols; cols=$(term_cols)
  vl() { local x; x=$(printf '%s' "$1" | sed $'s/\x1b\\[[0-9;]*m//g'); echo "${#x}"; }
  if [ $(( $(vl "$pre") + ${#title} + $(vl "$b") + 4 )) -lt "$cols" ]; then printf '%s %s  %s' "$pre" "$title" "$b"
  else printf '%s %s' "$pre" "$title"; fi
}

run_stage() {
  local title=$1 pid rc=0 i=0 fr='|/-\'; shift
  STAGE_NO=$((STAGE_NO + 1))
  printf '\n=== [%d/%d] %s\n' "$STAGE_NO" "$STAGE_TOTAL" "$title" >> "$LOG"
  if [ "$IS_TTY" = 1 ]; then
    ( "$@" ) >> "$LOG" 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
      printf '\r\033[K%s' "$(status_line "  ${fr:$((i % 4)):1}" "$title" "$(bar $((STAGE_NO - 1)) "$STAGE_TOTAL")")"
      i=$((i + 1)); sleep 0.15
    done
    wait "$pid" && rc=0 || rc=$?
    printf '\r\033[K'
  else
    echo "  ... $title"
    ( "$@" ) >> "$LOG" 2>&1 &
    pid=$!
    wait "$pid" && rc=0 || rc=$?
  fi
  if [ "$rc" = 0 ]; then
    status_line "  ${C_G}✔${C_0}" "$title" "${C_D}$(bar "$STAGE_NO" "$STAGE_TOTAL")${C_0}"; echo
  else
    printf '  %s✘ %s — THẤT BẠI%s\n\n' "$C_R" "$title" "$C_0"
    echo "  ${C_B}Những dòng cuối của nhật ký:${C_0}"; tail -n 15 "$LOG" | sed 's/^/    /'
    echo; echo "  Nhật ký đầy đủ: $LOG"
    echo "  Sửa lỗi xong, chạy lại script (giá trị đã nhập được lưu ở $SAVED, UUID và khoá được giữ nguyên)."
    exit 1
  fi
}

run_installation() {
  : > "$LOG" 2>/dev/null || LOG=/tmp/neko-setup.log
  [ -f "$STATE" ] && sed -i '/^VERSION=/d' "$STATE"
  section "Bắt đầu cài đặt (nhật ký chi tiết: $LOG)"
  echo
  run_stage "Kiểm tra yêu cầu hệ thống"               stage_check_system
  run_stage "Cập nhật danh sách gói hệ thống"         stage_apt_update
  run_stage "Cài các gói phụ thuộc (nginx, curl, ...)" stage_install_deps
  run_stage "Cài đặt và chuẩn bị Xray-core"           stage_install_xray
  run_stage "Cấu hình Nginx và trang mạo danh"        stage_configure_nginx
  run_stage "Tối ưu mạng theo vị trí, tường lửa, công cụ" stage_network_tools
  run_stage "Tạo các inbound VLESS (kèm API cho panel)" stage_configure_xray
  run_stage "Kiểm tra tính hợp lệ của file cấu hình"  stage_validate
  run_stage "Khởi động lại các dịch vụ"               stage_restart
  run_stage "Kiểm tra trạng thái dịch vụ và cổng"     stage_verify
  run_stage "Tạo link VLESS và hoàn tất"              stage_links
  state_set VERSION "$VERSION"; state_set VLESS_ENC "$VLESS_ENC"
  state_set CONN_IDLE "$CONN_IDLE"; state_set WS_ED "$WS_ED"; state_set BLOCK_QUIC "$BLOCK_QUIC"; state_set VLESS_PAD "$VLESS_PAD"
  if has_nginx; then state_cert_path; fi
  echo; echo "  ${C_G}${C_B}✔ Cài đặt hoàn tất thành công!${C_0}"
}
stage_network_tools() { stage_network_firewall; write_tools; install_commands; }

print_result() {
  echo; echo "${C_B}Các link VLESS (đã lưu ở $LINKS):${C_0}"; cat "$LINKS"
  if [ -s "$WARN_FILE" ]; then echo; echo "${C_Y}${C_B}Cảnh báo cần chú ý:${C_0}"; sort -u "$WARN_FILE" | sed 's/^/  - /'; fi
  echo; echo "${C_B}===== KIỂM TRA TỰ ĐỘNG (neko-check) =====${C_0}"
  neko-check || true
  echo
  echo "${C_B}===== CẦN LÀM NGOÀI VPS (script không làm thay được) =====${C_0}"
  if has_cf; then cat << CFGUIDE
CloudFront     : Origin = $CF_ORIGIN, Origin path để TRỐNG, IP type = IPv4-only
                 $CF_ORIGIN mây xám -> Protocol "HTTP only", cổng 80 (ping thấp nhất)
                 $CF_ORIGIN mây cam -> Protocol "HTTPS only", cổng 443 (Origin Certificate phải có tên miền $CF_ORIGIN)
                 Behavior: Viewer = HTTP and HTTPS | Methods = GET, HEAD | Compress objects automatically = No
                           Cache = CachingDisabled | Origin request = AllViewerExceptHostHeader
                 Price class: chọn gói có Châu Á (hoặc "all edge locations") để ping thấp
CFGUIDE
  fi
  local proxied=() direct=()
  if enabled ws; then uniq_add proxied "$WS_HOST"; fi
  if enabled xq; then uniq_add proxied "$XQ_HOST"; fi
  if enabled xa; then uniq_add proxied "$XA_HOST"; fi
  [ "${#proxied[@]}" = 0 ] || echo "Cloudflare DNS : ${proxied[*]} = mây CAM (Proxied); SSL/TLS = Full (strict), bật WebSockets, tắt \"Always Use HTTPS\""
  if enabled xq; then
    echo "HTTP/3 (QUIC)  : Cloudflare > Speed > Settings > Protocol Optimization > HTTP/3 = On; cổng 443. VPS KHÔNG cần mở UDP"
    echo "                 Address của cấu hình QUIC phải thông UDP 443; address chỉ thông TCP thì đổi alpn trong app thành h2"
  fi
  xa443_mode
  if [ "$XA443" != none ]; then echo "XHTTP $XA_PORT     : VPS nhận cả cổng 443 cho cấu hình này; address không thông cổng $XA_PORT thì đổi port trong app thành 443"; fi
  if enabled re; then uniq_add direct "$RE_ADDR"; fi
  if enabled tcp; then uniq_add direct "$TCP_ADDR"; fi
  [ "${#direct[@]}" = 0 ] || echo "DNS-only       : ${direct[*]} = mây XÁM (không qua proxy), REALITY/TCP không đi qua được Cloudflare/CloudFront"
  if [ "$VLESS_ENC" = 1 ]; then echo "App            : mọi link dùng VLESS Encryption, app cần chạy Xray-core 25.9.5 trở lên"; fi
  echo "Firewall của nhà cung cấp VPS: mở TCP 22 và $(listen_ports)"
  echo
  if [ -n "${NEKO_JOINING:-}" ]; then
    echo "Neko Panel     : cài xong cấu hình, tiếp tục đưa VPS lên panel..."
  elif [ -f "$AGENT_ENV" ]; then
    echo "Neko Panel     : VPS đã ở trên panel; agent tự nạp lại UUID của khách sau vài giây. Cấu hình mới vẫn giữ API/thống kê cho panel."
    echo "                 Tên cổng (tag) đổi thì vào panel phân loại lại cấu hình của VPS này."
  else
    echo "Neko Panel     : đưa VPS lên panel bằng ${C_B}neko-join${C_0} (hoặc nekomenu > 11), nhập mật khẩu tạo trên panel."
  fi
  echo "Xong. Mở menu lệnh: ${C_B}nekomenu${C_0} | Kiểm tra: neko-check | Xem tải: neko-diag | Đổi chứng chỉ: neko-cert | Đổi UUID: neko-uuid | Gỡ: neko-uninstall"
  echo "Cấu hình đã nhập được lưu ở $SAVED (chạy lại: bash $0 -c $SAVED)"
}

do_new_uuid() {
  [ "$(id -u)" = 0 ] || die "Hãy chạy bằng root (sudo bash $0 --new-uuid)"
  [ -f "$ENVF" ] && [ -f "$CONF" ] || die "Chưa có node do neko-setup cài (thiếu $ENVF hoặc $CONF)"
  command -v xray >/dev/null || die "Không tìm thấy xray"
  local old new=${ARG_UUID,,} re='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  old=$(grep -m1 '^UUID=' "$ENVF" | cut -d= -f2)
  [[ $old =~ $re ]] || die "UUID hiện tại trong $ENVF không hợp lệ"
  [ -n "$new" ] || new=$(xray uuid)
  [[ $new =~ $re ]] || die "UUID mới không hợp lệ: $new"
  [ "$new" != "$old" ] || die "UUID mới trùng UUID cũ"

  cp -a "$CONF" "$CONF.bak-uuid-$STAMP"
  cp -a "$ENVF" "$ENVF.bak-uuid-$STAMP"
  sed -i "s/$old/$new/g" "$CONF"
  if ! xray run -test -c "$CONF" >/dev/null 2>&1; then
    cp -a "$CONF.bak-uuid-$STAMP" "$CONF"; die "Cấu hình mới không hợp lệ, đã khôi phục cấu hình cũ"
  fi
  sed -i "s/^UUID=.*/UUID=$new/" "$ENVF"
  systemctl restart xray; sleep 1
  if [ "$(systemctl is-active xray)" != active ]; then
    cp -a "$CONF.bak-uuid-$STAMP" "$CONF"; cp -a "$ENVF.bak-uuid-$STAMP" "$ENVF"; systemctl restart xray || true
    die "Xray không chạy với UUID mới, đã khôi phục UUID cũ. Xem: journalctl -u xray -e --no-pager"
  fi
  if [ -f "$SAVED" ] && [ "$(state_get VERSION)" = "$VERSION" ]; then
    local enc; enc=$(state_get VLESS_ENC); VLESS_ENC=${enc:-$VLESS_ENC}
    load_config "$SAVED"
    stage_links >/dev/null
  elif [ -f "$LINKS" ]; then
    sed -i "s/$old/$new/g" "$LINKS"
  fi
  rm -f "$CONF.bak-uuid-$STAMP" "$ENVF.bak-uuid-$STAMP"
  echo "${C_G}${C_B}✔ Đã đổi UUID cho tất cả cấu hình${C_0}"
  echo "  UUID cũ: $old"
  echo "  UUID mới: ${C_B}$new${C_0}"
  echo "  (link cũ ngừng hoạt động ngay; xoá cấu hình cũ trong app của người dùng)"
  echo; echo "${C_B}Các link VLESS với UUID mới:${C_0}"
  if [ -f "$LINKS" ]; then cat "$LINKS"; else echo "  Không tìm thấy $LINKS"; fi
}

do_uninstall() {
  set +e; trap - ERR
  [ "$(id -u)" = 0 ] || die "Hãy chạy bằng root (sudo bash $0 --uninstall)"
  local xray_rm=0 nginx_rm=0 have_state=0 cert_rm=0 ans
  [ -f "$STATE" ] && have_state=1
  [ "$(state_get CERT_BY_NEKO)" = 1 ] && cert_rm=1
  [ "$(state_get XRAY_BY_NEKO)" = 1 ] && xray_rm=1
  [ "$(state_get NGINX_BY_NEKO)" = 1 ] && nginx_rm=1

  section "Gỡ cài đặt neko-setup"
  cat << LIST
  Sẽ xoá:
    - Cấu hình Xray ($CONF) và các bản sao lưu; dừng dịch vụ xray
    - Cấu hình nginx do script tạo (site vpn, neko.conf, danh sách IP Cloudflare), trang mạo danh $DECOY
    - Tối ưu hệ thống (sysctl, qdisc, initcwnd, RPS, giới hạn file, drop-in systemd, swap do neko tạo)
    - Neko Agent và tự chữa (VPS sẽ hiện "mất kết nối" trên panel, xoá bằng nút "Xoá VPS")
    - Quy tắc ufw do script mở: $(state_get UFW_PORTS)
    - UUID/khoá ($ENVF), cấu hình đã lưu ($SAVED), link ($LINKS), nhật ký, lệnh nekomenu/neko-check/neko-diag/neko-cert/neko-uuid/neko-uninstall
LIST
  [ "$cert_rm" = 1 ] && echo "    - Origin Certificate do script lưu ($CERT_FILE, $KEY_FILE)"
  if [ "$have_state" = 1 ]; then
    [ "$xray_rm" = 1 ]  && echo "    - Gỡ luôn Xray (do script đã cài)"  || echo "  Giữ nguyên chương trình Xray (không phải do script cài)"
    [ "$nginx_rm" = 1 ] && echo "    - Gỡ luôn gói nginx (do script đã cài)" || echo "  Giữ nguyên gói nginx (không phải do script cài)"
  fi
  echo "  ${C_Y}Cảnh báo:${C_0} UUID và khoá sẽ mất vĩnh viễn, mọi link hiện tại ngừng hoạt động."
  if [ "$ASSUME_YES" != 1 ]; then
    [ "$TTY_OK" = 1 ] || die "Không có terminal để xác nhận. Dùng: bash $0 --uninstall -y"
    read -r -p $'\nGõ XOA (viết hoa) để xác nhận gỡ cài đặt, Enter để huỷ: ' ans </dev/tty
    [ "$ans" = XOA ] || { echo "Đã huỷ, chưa thay đổi gì."; return 0; }
    if [ "$have_state" = 0 ]; then
      read -r -p "Không có ghi nhận cài đặt cũ. Gỡ luôn Xray và gói nginx khỏi máy? [y/N]: " ans </dev/tty
      case ${ans,,} in y|yes) xray_rm=1; nginx_rm=1 ;; esac
    fi
  fi

  echo; echo "Đang gỡ..."
  rm -f /etc/nginx/sites-enabled/vpn /etc/nginx/sites-available/vpn /etc/nginx/conf.d/neko.conf /etc/nginx/conf.d/neko-diag.conf /var/log/nginx/neko-diag.log /etc/nginx/cloudflare.conf
  [ -f /root/nginx.conf.orig ] && cp -a /root/nginx.conf.orig /etc/nginx/nginx.conf
  rm -rf "$DECOY"; rm -f /etc/ssl/certs/default.crt /etc/ssl/private/default.key
  if [ "$nginx_rm" = 1 ]; then
    systemctl stop nginx 2>/dev/null; systemctl disable nginx 2>/dev/null
    DEBIAN_FRONTEND=noninteractive apt-get purge -y nginx nginx-common nginx-core >/dev/null 2>&1
    DEBIAN_FRONTEND=noninteractive apt-get autoremove -y >/dev/null 2>&1
  elif command -v nginx >/dev/null; then
    [ -f /etc/nginx/sites-available/default ] && ln -sf /etc/nginx/sites-available/default /etc/nginx/sites-enabled/default
    nginx -t >/dev/null 2>&1 && systemctl reload nginx 2>/dev/null
  fi
  systemctl stop xray 2>/dev/null
  if [ "$xray_rm" = 1 ]; then
    local xi; xi=$(mktemp)
    if curl -fsSL -o "$xi" https://github.com/XTLS/Xray-install/raw/main/install-release.sh; then
      bash "$xi" remove --purge >/dev/null 2>&1; rm -f "$xi"
    else rm -f "$xi"; warn "Không tải được trình gỡ Xray chính thức, Xray vẫn còn trên máy"; fi
  else
    systemctl disable xray 2>/dev/null
  fi
  ( set +eE +o pipefail; trap - ERR; agent_uninstall >/dev/null 2>&1; net_revert >/dev/null 2>&1; net_swap_off >/dev/null 2>&1 ) || true
  rm -f "$HEAL_CONF" "$HEAL_LOG" "$NET_CONF" /etc/logrotate.d/xray-neko /etc/nginx/neko-cloudfront.conf "$LINKS_TSV"
  rm -f "$CONF" "$XDIR/config.new.json" "$CONF".bak-* "$ENVF".bak-*
  rm -f /etc/sysctl.d/99-neko.conf /etc/modules-load.d/neko.conf /etc/modprobe.d/neko-conntrack.conf /etc/security/limits.d/99-neko.conf \
        /etc/systemd/system/xray.service.d/neko-limits.conf /etc/systemd/system/nginx.service.d/neko-limits.conf
  rmdir /etc/systemd/system/xray.service.d /etc/systemd/system/nginx.service.d 2>/dev/null
  systemctl daemon-reload 2>/dev/null; sysctl --system >/dev/null 2>&1
  local p
  if command -v ufw >/dev/null; then for p in $(state_get UFW_PORTS); do ufw delete allow "$p/tcp" >/dev/null 2>&1; done; fi
  rm -f "$ENVF" "$SAVED" "$LINKS" "$STATE" /root/nginx-vpn.bak-* /root/nginx.conf.orig "$LOG" /tmp/neko-setup.log /etc/neko-check.conf \
        /usr/local/bin/neko-check /usr/local/bin/neko-diag /usr/local/bin/neko-uuid /usr/local/bin/neko-uninstall /usr/local/bin/neko-cert \
        /usr/local/bin/nekomenu /usr/local/bin/neko-join /usr/local/bin/neko-heal /usr/local/bin/neko-net
  rm -rf "$SHARE"
  if [ "$cert_rm" = 1 ]; then
    rm -f "$CERT_FILE" "$KEY_FILE" "$CERT_FILE".bak-* "$KEY_FILE".bak-*
    rmdir "$(dirname "$CERT_FILE")" 2>/dev/null
    rmdir "$(dirname "$KEY_FILE")" 2>/dev/null
  fi
  echo; echo "${C_G}${C_B}✔ Đã gỡ toàn bộ những gì neko-setup đã cài.${C_0}"
  cat << NOTE
  Lưu ý:
    - Bản ghi DNS và cài đặt Cloudflare, CloudFront của bạn không bị đụng tới.
    - Một số giá trị kernel (BBR, fq...) giữ đến lần khởi động lại VPS tiếp theo.
NOTE
}

# =============================================================================
#  NEKO PANEL: đưa VPS lên panel, Neko Agent, tự chữa, tối ưu mạng (v8)
# =============================================================================
relaxed() { ( set +eE +o pipefail; trap - ERR; "$@" ); }

emit_agent_py() {
cat <<'NEKO_AGENT_PY_EOF'
#!/usr/bin/env python3
"""Neko Agent v2.7: đồng bộ UUID từ Neko Panel vào các inbound VLESS của node, tách theo gói (Việt Nam / Japan).
v2.2: bỏ qua IP của CDN (Cloudflare/CloudFront) và IP nội bộ khi đếm IP khách, báo về panel nếu nginx chưa chuyển IP thật.
v2.3: phân biệt kết nối thật với kiểm tra mạng (Real Delay/HTTP check: đích là gstatic/generate_204...), IP chỉ kiểm tra
      mạng không tính là khách; bỏ qua IP của chính các node (khách kiểm tra qua tunnel của node khác);
      kết nối thật đi qua CDN vẫn kích hoạt UUID; thêm lệnh chẩn đoán:  agent.py --diag [số giây]
v2.4: báo về panel băng thông thực tế và số UUID đang kết nối của TỪNG cổng (inbound) để vẽ bảng thống kê theo cấu hình.
      Cần Xray bật policy.system.statsInboundUplink/statsInboundDownlink (trình cài node tự bật).
v2.5: báo về panel các lần "tự chữa" (neko-heal sửa lại cấu hình Xray bị mất API/thống kê); VPS đã bị xoá khỏi panel
      (panel trả 410) thì agent tạm nghỉ 5 phút giữa các lần thử để không gọi panel liên tục.
v2.6: thấy MỌI thiết bị kết nối vào node: kết nối bằng UUID không do panel tạo (UUID quản trị trong link của nekomenu)
      cũng được báo lên panel (mục riêng, không tính vào khách); báo cấu hình (inbound) mà từng IP dùng và nguồn IP
      theo từng cấu hình (IP thật / IP của CDN / nội bộ) để panel chỉ ra cấu hình nào chưa nhận được IP thật;
      chẩn đoán (--diag) gom theo cấu hình, che bớt IP.
v2.7: giới hạn số thiết bị (IP) của từng UUID giống v2board. Panel giữ "chỗ" cho các IP vào trước (tính chung mọi VPS);
      UUID đã đủ chỗ thì agent thêm luật vào Xray: UUID đó + mọi IP ngoài các IP đang giữ chỗ -> chặn. IP vào trước không
      bị đụng tới, UUID không bị gỡ, Xray không khởi động lại. Mất liên lạc với panel quá 3 phút thì tự bỏ hết luật chặn."""
import os, sys, re, json, time, bisect, ipaddress, subprocess, tempfile, urllib.request, urllib.error

PANEL_URL = os.environ.get("PANEL_URL", "").rstrip("/")
TOKEN = os.environ.get("AGENT_TOKEN", "")
NODE = os.environ.get("NODE_NAME", "node")
XRAY = os.environ.get("XRAY_BIN", "/usr/local/bin/xray")
SERVER = os.environ.get("XRAY_SERVER", "127.0.0.1:10085")
CONFIG = os.environ.get("XRAY_CONFIG", "/usr/local/etc/xray/config.json")
# Để trống = tự tìm mọi inbound vless trong config. Muốn giới hạn thì ghi: INBOUND_TAGS=vless-ws,vless-xhttp
TAGS = [t.strip() for t in os.environ.get("INBOUND_TAGS", "").split(",") if t.strip()]
LOG = os.environ.get("ACCESS_LOG", "/var/log/xray/access.log")
INTERVAL = int(os.environ.get("INTERVAL", "5"))
DRY = "--dry" in sys.argv
CDN_CACHE = os.environ.get("CDN_CACHE", "/var/lib/neko-agent/cdn.json")
CDN_REFRESH = 86400   # tải lại danh sách IP CDN mỗi ngày
SELF_REFRESH = 3600   # dò lại IP công khai của chính node mỗi giờ
VERSION = "2.7"
HEAL_STATE = os.environ.get("HEAL_STATE", "/var/lib/neko-agent/heal.json")
LIM_OUT = "neko-limit"     # outbound blackhole riêng cho kết nối vượt giới hạn (bản vá cấu hình Xray tự thêm)
LIM_TAG = "neko-lim-"      # tiền tố ruleTag của các luật chặn do agent thêm
LIM_STATE = os.environ.get("LIM_STATE", "/var/lib/neko-agent/limit.json")
LIM_OFFLINE = 180          # mất liên lạc với panel quá lâu: bỏ hết luật chặn, không để khách bị chặn oan
LIM_REFRESH = 600          # áp lại toàn bộ luật mỗi 10 phút
CDN_KEEP = 86400           # dải IP CDN mà Xray thấy thay cho IP khách: không bao giờ chặn dải đó (nhớ 1 ngày)
gone_until = 0   # panel báo VPS đã bị xoá (410): nghỉ tới thời điểm này

# Máy chủ mà các app VPN/hệ điều hành dùng để KIỂM TRA mạng (Real Delay, HTTP check, captive portal...).
# Kết nối tới các đích này không được tính là thiết bị đang dùng VPN. Thêm bớt bằng PROBE_HOSTS=a.com,b.com trong /etc/neko-agent.env
PROBE_HOSTS = {"www.gstatic.com", "connectivitycheck.gstatic.com", "connectivitycheck.android.com", "clients3.google.com",
               "cp.cloudflare.com", "captive.apple.com", "www.msftconnecttest.com", "www.msftncsi.com",
               "detectportal.firefox.com", "connectivity-check.ubuntu.com", "nmcheck.gnome.org", "network-test.debian.org",
               "www.v2fly.org", "www.apple.com.edgekey.net"}
PROBE_HOSTS |= {h.strip().lower() for h in os.environ.get("PROBE_HOSTS", "").split(",") if h.strip()}
PROBE_HTTP_ONLY = {"www.google.com", "google.com"}   # chỉ cổng 80 (generate_204) mới là kiểm tra, cổng 443 là duyệt web thật
# IP công khai của node, ghi tay nếu máy ở sau NAT:  NODE_PUBLIC_IPS=1.2.3.4,2001:db8::1
NODE_PUBLIC_IPS = [x.strip() for x in os.environ.get("NODE_PUBLIC_IPS", "").split(",") if x.strip()]

# Dải IP Cloudflare (https://www.cloudflare.com/ips/) - dùng sẵn khi chưa tải được bản mới
CF_DEFAULT = ["173.245.48.0/20", "103.21.244.0/22", "103.22.200.0/22", "103.31.4.0/22", "141.101.64.0/18",
              "108.162.192.0/18", "190.93.240.0/20", "188.114.96.0/20", "197.234.240.0/22", "198.41.128.0/17",
              "162.158.0.0/15", "104.16.0.0/13", "104.24.0.0/14", "172.64.0.0/13", "131.0.72.0/22",
              "2400:cb00::/32", "2606:4700::/32", "2803:f800::/32", "2405:b500::/32", "2405:8100::/32",
              "2a06:98c0::/29", "2c0f:f248::/32"]

# Chỉ quản lý các UUID do panel tạo (email dạng 8 ký tự hex + @neko). UUID cũ khác sẽ không bị đụng tới.
MANAGED = re.compile(r"^[0-9a-f]{8}@neko$")
LINE = re.compile(r"from (\S+) accepted (\S+)(?: \[([^\]]*)\])?(?:.*?email: (\S+))?")
STAT = re.compile(r"^user>>>(.+?)>>>traffic>>>(uplink|downlink)$")
INB = re.compile(r"^inbound>>>(.+?)>>>traffic>>>(uplink|downlink)$")

pending_usage = {}   # email -> {"up": n, "down": n}, giữ lại cho tới khi gửi thành công
pending_ips = {}     # email -> {ip: [kết nối thật, kết nối kiểm tra mạng]}
pending_act = set()  # email có kết nối thật nhưng IP là của CDN/nội bộ (không đếm được IP)
pending_inb = {}     # tag inbound -> {"up": n, "down": n}: băng thông thực tế của từng cổng, giữ lại tới khi gửi thành công
pending_conn = {}    # tag inbound -> {email}: UUID có kết nối thật (không phải kiểm tra mạng) qua cổng đó
pending_via = {}     # email -> {ip: {tag: số kết nối}}: cấu hình mà thiết bị dùng
pending_other = {}   # ip -> {"n", "tag", "who"}: thiết bị dùng UUID không do panel tạo (UUID quản trị...)
pending_src = {}     # tag -> {"ok","cdn","local","infra"}: Xray thấy IP gì ở cổng này (chỉ kết nối thật)
known_tags = set()   # tag các inbound VLESS (đọc từ cấu hình Xray ở vòng trước)
inb_ok = False       # lần hỏi statsquery gần nhất có thấy bộ đếm của inbound không (policy.system.statsInbound*)
self_ips = []        # IP công khai của chính node
self_at = 0
infra_tbl = {4: ([], []), 6: ([], [])}   # IP của các node (và IP admin bỏ qua) do panel gửi về
xray_ok = None       # True/False: lần hỏi statsquery gần nhất có thành công không
log_pos = None
skipped = {"cdn": 0, "local": 0, "infra": 0, "probe": 0}   # số dòng log bị bỏ qua từ lần gửi trước
cdn_tbl = {4: ([], []), 6: ([], [])}   # bảng dải IP CDN đã sắp xếp: (đầu dải, cuối dải)
cdn_at = 0
pending_blk = {}     # email -> {ip: số kết nối bị từ chối vì UUID đã đủ thiết bị}
recent = {}          # ip -> {email: lần cuối thấy}: để không cắt nhầm khách khác dùng chung IP
cdn_seen = {}        # (4|6, đầu dải, cuối dải) -> lần cuối: dải CDN mà Xray thấy thay cho IP khách
lim_have = {}        # email -> {"sig", "tag"}: luật đang có trong Xray
lim_seq = 0
lim_boot = 0         # Uptime của Xray ở lần hỏi trước (tụt xuống = Xray vừa khởi động lại, luật đã mất)
lim_at = 0           # lần áp lại toàn bộ gần nhất
lim_retry = 0        # Xray từ chối luật: đợi tới lúc này mới thử lại
lim_info = {"on": 0, "n": 0, "why": ""}   # báo về panel
lim_last_ok = 0      # lần gần nhất panel trả lời
lim_cfg = {"why": "chưa đọc được cấu hình Xray", "routing": None, "ports": []}


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


def xray(args, timeout=15):
    try:
        p = subprocess.run([XRAY, "api"] + args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           timeout=timeout, universal_newlines=True)
        return p.returncode, p.stdout
    except Exception as e:
        return 1, str(e)


def http_get(url, timeout=20):
    req = urllib.request.Request(url, headers={"User-Agent": "NekoAgent/" + VERSION})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read().decode("utf-8", "ignore")


def build_cdn(nets):
    tb = {4: [], 6: []}
    for n in nets:
        try:
            x = ipaddress.ip_network(n.strip(), strict=False)
        except ValueError:
            continue
        tb[x.version].append((int(x.network_address), int(x.broadcast_address)))
    out = {}
    for v, lst in tb.items():
        lst.sort()
        merged = []
        for a, b in lst:
            if merged and a <= merged[-1][1] + 1:
                merged[-1] = (merged[-1][0], max(merged[-1][1], b))
            else:
                merged.append((a, b))
        out[v] = ([a for a, _ in merged], [b for _, b in merged])
    return out


def load_cdn():
    """Danh sách dải IP của Cloudflare + CloudFront: tải mỗi ngày, lưu đệm ra đĩa, lỗi thì dùng bản cũ."""
    global cdn_tbl, cdn_at
    now = time.time()
    if now - cdn_at < CDN_REFRESH:
        return
    cdn_at = now
    nets = []
    try:
        nets += http_get("https://www.cloudflare.com/ips-v4").split()
        nets += http_get("https://www.cloudflare.com/ips-v6").split()
    except Exception as e:
        log("khong tai duoc IP Cloudflare:", e)
    try:
        d = json.loads(http_get("https://ip-ranges.amazonaws.com/ip-ranges.json", 40))
        nets += [p["ip_prefix"] for p in d.get("prefixes", []) if p.get("service") == "CLOUDFRONT"]
        nets += [p["ipv6_prefix"] for p in d.get("ipv6_prefixes", []) if p.get("service") == "CLOUDFRONT"]
    except Exception as e:
        log("khong tai duoc IP CloudFront:", e)
    if len(nets) > 20:
        try:
            os.makedirs(os.path.dirname(CDN_CACHE), exist_ok=True)
            with open(CDN_CACHE + ".tmp", "w") as f:
                json.dump(nets, f)
            os.replace(CDN_CACHE + ".tmp", CDN_CACHE)
        except Exception as e:
            log("khong luu duoc", CDN_CACHE, e)
    else:
        try:
            with open(CDN_CACHE) as f:
                nets = json.load(f)
        except Exception:
            nets = []
        if not nets:
            cdn_at = now - CDN_REFRESH + 600   # thử tải lại sau 10 phút
    cdn_tbl = build_cdn(set(nets) | set(CF_DEFAULT))
    log("danh sach IP CDN: %d dai IPv4, %d dai IPv6" % (len(cdn_tbl[4][0]), len(cdn_tbl[6][0])))


def ip_kind(ip):
    """'ok' = IP khách thật, 'cdn' = IP của Cloudflare/CloudFront, 'local' = IP nội bộ, None = không phải IP."""
    try:
        a = ipaddress.ip_address(ip)
    except ValueError:
        return None
    if a.version == 6 and a.ipv4_mapped:
        a = a.ipv4_mapped
    if a.is_loopback or a.is_private or a.is_link_local or a.is_unspecified:
        return "local"
    for tbl, name in ((infra_tbl, "infra"), (cdn_tbl, "cdn")):
        starts, ends = tbl[a.version]
        i = bisect.bisect_right(starts, int(a)) - 1
        if i >= 0 and int(a) <= ends[i]:
            return name
    return "ok"


def cdn_range(ip):
    """Dải CDN chứa IP này: (4|6, đầu, cuối)."""
    a = ipaddress.ip_address(ip)
    if a.version == 6 and a.ipv4_mapped:
        a = a.ipv4_mapped
    starts, ends = cdn_tbl[a.version]
    i = bisect.bisect_right(starts, int(a)) - 1
    return (a.version, starts[i], ends[i]) if i >= 0 and int(a) <= ends[i] else None


def set_infra(items):
    """Nhận danh sách IP/dải IP của các node từ panel. IPv6 đơn lẻ nới thành /64 (khách thoát ra từ cùng /64)."""
    global infra_tbl
    nets = []
    for x in items or []:
        try:
            n = ipaddress.ip_network(str(x).strip(), strict=False)
        except ValueError:
            continue
        if n.version == 6 and n.prefixlen > 64:
            n = ipaddress.ip_network("%s/64" % n.network_address, strict=False)
        nets.append(str(n))
    infra_tbl = build_cdn(nets)


def detect_self_ips():
    """IP công khai của chính node: đọc từ card mạng, bổ sung bằng dịch vụ hỏi IP (nếu máy ở sau NAT)."""
    global self_ips, self_at
    now = time.time()
    if now - self_at < SELF_REFRESH:
        return
    self_at = now
    found = set(NODE_PUBLIC_IPS)
    try:
        p = subprocess.run(["ip", "-o", "addr", "show", "scope", "global"], stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, timeout=5, universal_newlines=True)
        for m in re.finditer(r"inet6? ([0-9a-fA-F:.]+)/\d+", p.stdout):
            found.add(m.group(1))
    except Exception:
        pass
    for url in ("https://api.ipify.org", "https://api6.ipify.org"):
        try:
            found.add(http_get(url, 6).strip())
        except Exception:
            pass
    ok = []
    for x in found:
        try:
            if ipaddress.ip_address(x).is_global:
                ok.append(x)
        except ValueError:
            continue
    if ok:
        self_ips = sorted(set(ok))
        log("IP cong khai cua node:", ", ".join(self_ips))


def parse_dest(d):
    """'tcp:www.gstatic.com:443' -> ('www.gstatic.com', 443)."""
    for pre in ("tcp:", "udp:"):
        if d.startswith(pre):
            d = d[len(pre):]
    try:
        if d.startswith("["):
            host, _, rest = d[1:].partition("]")
            return host.lower(), int(rest.lstrip(":") or 0)
        host, _, port = d.rpartition(":")
        return host.lower(), int(port)
    except ValueError:
        return d.lower(), 0


def is_probe(host, port):
    """Đích này có phải là kiểm tra mạng (Real Delay/HTTP check/captive portal) không."""
    if host in PROBE_HOSTS:
        return True
    return host in PROBE_HTTP_ONLY and port == 80


def parse_line(line):
    """Dòng access log -> (ip khách, đích, cổng, tag inbound, email hoặc "", tag outbound) hoặc None."""
    m = LINE.search(line)
    if not m:
        return None
    ip, dest, tag, email = m.group(1), m.group(2), m.group(3) or "", m.group(4) or ""
    for pre in ("tcp:", "udp:"):
        if ip.startswith(pre):
            ip = ip[len(pre):]
    if ip.startswith("["):                      # [IPv6]:port
        ip = ip[1:].split("]", 1)[0]
    elif ip.count(":") == 1:                    # IPv4:port
        ip = ip.rsplit(":", 1)[0]
    host, port = parse_dest(dest)
    way = [x.strip() for x in re.split(r"\s*(?:==>|>>|->)\s*", tag, maxsplit=1)]
    return ip, host, port, way[0], email, way[1] if len(way) > 1 else ""


def read_log():
    """Đọc phần log mới, ghi nhận IP theo email."""
    global log_pos
    try:
        size = os.path.getsize(LOG)
    except OSError:
        return
    if log_pos is None or size < log_pos:   # lần đầu hoặc log vừa bị xoay vòng
        log_pos = size if log_pos is None else 0
    if size == log_pos:
        return
    with open(LOG, "r", errors="ignore") as f:
        f.seek(log_pos)
        data = f.read(8 * 1024 * 1024)
        log_pos = f.tell()
    for line in data.splitlines():
        r = parse_line(line)
        if not r:
            continue
        ip, host, port, tag, email, way = r
        if tag == "api" or (known_tags and tag and tag not in known_tags):
            continue                        # lệnh API của chính agent, hoặc cổng không phải VLESS
        managed = bool(MANAGED.match(email))
        if not managed and not known_tags:
            continue                        # chưa đọc được cấu hình: chưa phân biệt được dòng nào là VLESS
        probe = is_probe(host, port)
        k = ip_kind(ip)
        if k is None:
            continue
        if k == "ok":
            recent.setdefault(ip, {})[email or "?"] = time.time()
        elif k == "cdn":
            r_ = cdn_range(ip)
            if r_:
                cdn_seen[r_] = time.time()
        if tag and not probe:
            s = pending_src.setdefault(tag, {"ok": 0, "cdn": 0, "local": 0, "infra": 0})
            s[k] = s.get(k, 0) + 1
        if not managed:                     # UUID không do panel tạo (vd UUID quản trị): chỉ báo để admin thấy
            if k == "ok" and not probe:
                o = pending_other.get(ip)
                if o is None:
                    if len(pending_other) >= 300:
                        continue
                    o = pending_other[ip] = {"n": 0, "tag": tag, "who": email[:40]}
                o["n"] += 1
                o["tag"] = tag or o["tag"]
            continue
        if way == LIM_OUT:                  # Xray vừa từ chối kết nối này vì UUID đã đủ thiết bị: không tính là đang dùng
            if k == "ok":
                d = pending_blk.setdefault(email, {})
                d[ip] = d.get(ip, 0) + 1
            continue
        if tag and not probe:               # UUID này đang dùng cổng này (kể cả khi đi qua CDN, không biết IP khách)
            pending_conn.setdefault(tag, set()).add(email)
        if k != "ok":                       # IP của CDN/nội bộ/node: không đếm IP, nhưng kết nối thật vẫn là khách đang dùng
            skipped[k] += 1
            if not probe:
                pending_act.add(email)
            continue
        if probe:
            skipped["probe"] += 1
        pending_ips.setdefault(email, {}).setdefault(ip, [0, 0])[1 if probe else 0] += 1
        if tag and not probe:
            t = pending_via.setdefault(email, {}).setdefault(ip, {})
            t[tag] = t.get(tag, 0) + 1


def read_stats():
    """Lấy lượng dùng và đặt bộ đếm của Xray về 0 (nhận phần chênh lệch)."""
    global xray_ok, inb_ok
    rc, out = xray(["statsquery", "--server=" + SERVER, "-reset"])
    xray_ok = (rc == 0)
    if rc != 0:
        log("statsquery loi:", out.strip()[:200])
        return
    try:
        stats = json.loads(out).get("stat", [])
    except Exception:
        log("statsquery tra ve du lieu la:", out.strip()[:200])
        return
    seen_inb = False
    for s in stats:
        name = s.get("name", "")
        mi = INB.match(name)
        if mi:                                  # băng thông của cả cổng (mọi UUID cộng lại)
            seen_inb = True
            if mi.group(1) != "api":
                d = pending_inb.setdefault(mi.group(1), {"up": 0, "down": 0})
                d["up" if mi.group(2) == "uplink" else "down"] += max(0, int(s.get("value", 0) or 0))
            continue
        m = STAT.match(name)
        if not m or not MANAGED.match(m.group(1)):
            continue
        d = pending_usage.setdefault(m.group(1), {"up": 0, "down": 0})
        d["up" if m.group(2) == "uplink" else "down"] += int(s.get("value", 0) or 0)
    inb_ok = seen_inb


def sysinfo():
    mem = load = None
    try:
        m = {}
        for l in open("/proc/meminfo"):
            k, v = l.split(":", 1)
            m[k] = int(v.split()[0])
        mem = round(100.0 * (m["MemTotal"] - m["MemAvailable"]) / m["MemTotal"], 1)
    except Exception:
        pass
    try:
        load = float(open("/proc/loadavg").read().split()[0])
    except Exception:
        pass
    return mem, load


def heal_info():
    """Đọc kết quả gần nhất của neko-heal (tự chữa cấu hình Xray) để báo lên panel."""
    try:
        with open(HEAL_STATE) as f:
            d = json.load(f)
    except Exception:
        return None
    if not isinstance(d, dict):
        return None
    out = {}
    for k in ("last", "n24", "on"):
        try:
            out[k] = int(d.get(k) or 0)
        except (TypeError, ValueError):
            out[k] = 0
    out["why"] = str(d.get("why") or "")[:160]
    out["ok"] = bool(d.get("ok", True))
    return out


def sync(tags):
    global gone_until
    mem, load = sysinfo()
    ips, hits, probe = {}, {}, {}
    for email, d in pending_ips.items():
        for ip, (n, p) in d.items():
            if n > 0:                      # có kết nối thật: thiết bị của khách (giữ đúng thứ tự vào trước/sau trong log)
                ips.setdefault(email, []).append(ip)
                hits.setdefault(email, {})[ip] = n
            elif p > 0:                    # chỉ kiểm tra mạng: không tính
                probe.setdefault(email, []).append(ip)
    payload = {"node": NODE, "inbounds": tags, "usage": pending_usage,
               "ips": ips, "hits": hits,
               "probe": {k: sorted(v) for k, v in probe.items()}, "act": sorted(pending_act),
               "xray_ok": xray_ok, "mem": mem, "load": load,
               "cdn": skipped["cdn"], "local": skipped["local"], "ver": VERSION, "inb": inb_ok,
               "inb_usage": {t: v for t, v in pending_inb.items() if not tags or t in tags},
               "conn": {t: sorted(v) for t, v in pending_conn.items() if not tags or t in tags},
               "via": {e: {ip: max(d, key=d.get) for ip, d in m.items() if d} for e, m in pending_via.items()},
               "other": pending_other, "src": pending_src, "blk": pending_blk, "lim": lim_info}
    if self_ips:
        payload["self_ips"] = self_ips
    hi = heal_info()
    if hi:
        payload["heal"] = hi
    body = json.dumps(payload).encode()
    req = urllib.request.Request(PANEL_URL + "/api/agent/sync", data=body, method="POST",
                                 headers={"Content-Type": "application/json", "User-Agent": "NekoAgent/" + VERSION,
                                          "Authorization": "Bearer " + TOKEN})
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            data = json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        log("panel tra ve loi", e.code)
        if e.code == 410:
            log("VPS nay da bi xoa khoi panel: tam nghi 5 phut. Chay lai: nekomenu > Dua VPS len Neko Panel")
            gone_until = time.time() + 300
        return None
    except Exception as e:
        log("khong noi duoc panel:", e); return None
    pending_usage.clear()
    pending_ips.clear()
    pending_act.clear()
    if tags:                         # nếu chưa đọc được danh sách cổng thì giữ lại, gửi ở lần sau
        pending_inb.clear()
    pending_conn.clear()
    pending_via.clear()
    pending_other.clear()
    pending_src.clear()
    pending_blk.clear()
    if skipped["cdn"] or skipped["local"]:
        log("bo qua IP khong phai cua khach: CDN=%d, noi bo=%d (kiem tra nginx co chuyen IP that cho Xray)" % (skipped["cdn"], skipped["local"]))
    if skipped["infra"] or skipped["probe"]:
        log("khong tinh vao so IP: IP cua node=%d dong, kiem tra mang (Real Delay/HTTP check)=%d dong" % (skipped["infra"], skipped["probe"]))
    for k in skipped:
        skipped[k] = 0
    set_infra(data.get("infra_ips"))
    lim = data.get("limit")
    return data.get("users", []), data.get("inbound_tiers") or {}, lim if isinstance(lim, dict) else None


def inbounds():
    """Đọc config Xray: trả về {tag: {"port":..,"flow":..}} của các inbound VLESS cần quản lý."""
    try:
        with open(CONFIG) as f:
            c = json.load(f)
    except Exception as e:
        log("khong doc duoc config:", e)
        return None
    limit_config(c)
    res = {}
    for i in c.get("inbounds", []):
        tag = i.get("tag") or ""
        if i.get("protocol") != "vless" or not tag or tag == "api":
            continue
        if TAGS and tag not in TAGS:
            continue
        flows = [x.get("flow") for x in i.get("settings", {}).get("clients", []) if x.get("flow")]
        res[tag] = {"port": int(i.get("port") or 1), "flow": flows[0] if flows else ""}
    return res


def current_users(tag):
    rc, out = xray(["inbounduser", "--server=" + SERVER, "-tag=" + tag])
    if rc != 0:
        log("inbounduser", tag, "loi:", out.strip()[:200])
        return None
    return set(re.findall(r'email"?\s*[:=]\s*"([^"]+)"', out))


def add_users(tag, ib, users):
    for i in range(0, len(users), 50):
        part = users[i:i + 50]
        clients = []
        for u in part:
            cl = {"id": u["uuid"], "email": u["email"], "level": 0}
            if ib["flow"]:
                cl["flow"] = ib["flow"]
            clients.append(cl)
        cfg = {"inbounds": [{"tag": tag, "listen": "127.0.0.1", "port": ib["port"], "protocol": "vless",
                             "settings": {"decryption": "none", "clients": clients}}]}
        if DRY:
            log("[dry]", tag, "them", [u["email"] for u in part]); continue
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            json.dump(cfg, f)
        rc, out = xray(["adu", "--server=" + SERVER, f.name])
        os.unlink(f.name)
        log(tag, "them", len(part), "user" if rc == 0 else "LOI: " + out.strip()[:200])


def remove_users(tag, emails):
    for i in range(0, len(emails), 50):
        part = emails[i:i + 50]
        if DRY:
            log("[dry]", tag, "go", part); continue
        rc, out = xray(["rmu", "--server=" + SERVER, "-tag=" + tag] + part)
        log(tag, "go", len(part), "user" if rc == 0 else "LOI: " + out.strip()[:200])


# ---------- giới hạn thiết bị theo IP (v2.7) ----------
# IP không bao giờ bị chặn: mạng nội bộ (nginx/CDN chưa chuyển IP thật thì Xray thấy các IP này)
LIM_SAFE = {4: ["0.0.0.0/8", "10.0.0.0/8", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12", "192.168.0.0/16"],
            6: ["::/127", "fc00::/7", "fe80::/10"]}


def limit_config(c):
    """Xem cấu hình Xray đã đủ để chặn chưa, và có luật nào của admin đứng trước đưa khách đi hướng khác không."""
    svcs = [str(x).lower() for x in ((c.get("api") or {}).get("services") or [])]
    outs = {str(o.get("tag") or ""): o.get("protocol") for o in c.get("outbounds", []) if isinstance(o, dict)}
    why = ""
    if "routingservice" not in svcs:
        why = "chưa bật RoutingService (chạy nekomenu > 12 > 3 trên VPS)"
    elif outs.get(LIM_OUT) != "blackhole":
        why = "chưa có outbound neko-limit (chạy nekomenu > 12 > 3 trên VPS)"
    rt = c.get("routing") if isinstance(c.get("routing"), dict) else {}
    api_tag = (c.get("api") or {}).get("tag") or "api"
    way = [r for r in (rt.get("rules") or []) if isinstance(r, dict)
           and r.get("outboundTag") != api_tag and outs.get(str(r.get("outboundTag") or "")) != "blackhole"]
    ports = {80, 443, 2053, 2083, 2087, 2096, 8443}
    for i in c.get("inbounds", []):
        if i.get("protocol") == "vless" and str(i.get("port", "")).isdigit():
            ports.add(int(i["port"]))
    lim_cfg.update(why=why, routing=rt if way else None, api=api_tag, ports=sorted(ports - {22}))


def invert(nets, ver):
    """Mọi IP trừ các mạng trong danh sách -> danh sách CIDR (luật của Xray không có phép "trừ")."""
    starts, ends = build_cdn(nets)[ver]
    cls = ipaddress.IPv4Address if ver == 4 else ipaddress.IPv6Address
    top, at, out = 2 ** (32 if ver == 4 else 128) - 1, 0, []
    for a, b in zip(starts, ends):
        if a > at:
            out += ipaddress.summarize_address_range(cls(at), cls(a - 1))
        at = b + 1
    if at <= top:
        out += ipaddress.summarize_address_range(cls(at), cls(top))
    return [str(n) for n in out]


def never_block(ver):
    """IP của các node (khách kiểm tra qua tunnel) và dải CDN mà Xray đang thấy thay cho IP khách."""
    cls = ipaddress.IPv4Address if ver == 4 else ipaddress.IPv6Address
    out = list(LIM_SAFE[ver])
    for a, b in list(zip(*infra_tbl[ver])) + [k[1:] for k in cdn_seen if k[0] == ver]:
        out += [str(n) for n in ipaddress.summarize_address_range(cls(a), cls(b))]
    return out


def limit_rule(email, keep, tags):
    """Luật chặn cho 1 UUID. keep = {"4": [mạng đang giữ chỗ] | None, "6": ...}; None = loại IP này còn chỗ, không chặn."""
    src = []
    for ver in (4, 6):
        nets = keep.get(str(ver))
        if nets:
            src += invert(list(nets) + never_block(ver), ver)
    if not src or not tags:
        return None
    return {"type": "field", "user": [email], "inboundTag": tags, "source": src, "outboundTag": LIM_OUT}


def limit_save():
    try:
        os.makedirs(os.path.dirname(LIM_STATE), exist_ok=True)
        with open(LIM_STATE + ".tmp", "w") as f:
            json.dump([v["tag"] for v in lim_have.values()], f)
        os.replace(LIM_STATE + ".tmp", LIM_STATE)
    except OSError as e:
        log("khong luu duoc", LIM_STATE, e)


def limit_load():
    """Agent vừa khởi động lại: nhận lại các luật còn nằm trong Xray để thay bằng luật mới, không bỏ sót."""
    try:
        with open(LIM_STATE) as f:
            tags = [str(t) for t in json.load(f) if str(t).startswith(LIM_TAG)]
    except Exception:
        return
    for i, t in enumerate(tags):
        lim_have["?%d" % i] = {"sig": None, "tag": t}


def rules_push(rules):
    """Thêm luật vào Xray đang chạy. Cấu hình có luật riêng đứng trước (WARP...): ghi lại cả bảng luật, luật chặn đứng đầu."""
    if lim_cfg["routing"] is not None:
        rt = json.loads(json.dumps(lim_cfg["routing"]))
        base = rt.get("rules") or []
        head = [r for r in base if isinstance(r, dict) and r.get("outboundTag") == lim_cfg["api"]]
        rt["rules"] = head + rules + [r for r in base if r not in head]
        args = []
    else:
        rt, args = {"rules": rules}, ["-append"]
    if DRY:
        log("[dry] luat gioi han:", len(rules)); return True
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump({"routing": rt}, f)
    rc, out = xray(["adrules", "--server=" + SERVER] + args + [f.name])
    os.unlink(f.name)
    if rc != 0:
        tail = out.strip().splitlines()[-1][:160] if out.strip() else "khong ro"
        lim_info["why"] = "Xray từ chối luật chặn: " + tail
        log("adrules loi:", tail)
    return rc == 0


def rules_drop(tags):
    for i in range(0, len(tags), 50):
        if DRY:
            log("[dry] go luat:", len(tags[i:i + 50])); continue
        rc, out = xray(["rmrules", "--server=" + SERVER] + tags[i:i + 50])
        if rc != 0:
            log("rmrules loi:", out.strip()[:160])


def xray_restarted():
    """Xray khởi động lại thì mọi luật thêm lúc chạy đều mất: phát hiện bằng Uptime để thêm lại ngay."""
    global lim_boot
    rc, out = xray(["statssys", "--server=" + SERVER])
    m = re.search(r'"uptime"\s*:\s*"?(\d+)', out, re.I) if rc == 0 else None
    if not m:
        return False
    up = int(m.group(1))
    was, lim_boot = lim_boot, up
    return up < was


def cut_extra(email, keep):
    """Cắt kết nối đang mở của IP dư (luật của Xray chỉ chặn kết nối mới). Bỏ qua IP mà UUID khác cũng đang dùng."""
    now = time.time()
    for ip, who in list(recent.items()):
        if now - who.get(email, 0) > 120 or any(e != email and now - t < 600 for e, t in who.items()):
            continue
        try:
            a = ipaddress.ip_address(ip)
            nets = keep.get(str(a.version))
            if not nets or any(a in ipaddress.ip_network(n, strict=False) for n in nets):
                continue
        except ValueError:
            continue
        who.pop(email, None)
        if DRY:
            log("[dry] cat ket noi cu cua", mask_ip(ip)); continue
        flt = " or ".join("sport = :%d" % p for p in lim_cfg["ports"])
        try:
            subprocess.run(["ss", "-K", "-t", "state", "established", "dst %s and ( %s )" % ("[%s]" % ip if ":" in ip else ip, flt)],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=8)
        except Exception as e:
            log("khong cat duoc ket noi cu:", e)


def limit_apply(lim, tags):
    """Đưa danh sách UUID đã đủ chỗ (từ panel) thành luật trong Xray: chỉ thêm/gỡ phần thay đổi."""
    global lim_seq, lim_at, lim_retry
    now = time.time()
    for k in [k for k, t in cdn_seen.items() if now - t > CDN_KEEP]:
        cdn_seen.pop(k, None)
    for ip in [i for i, w in recent.items() if max(w.values() or [0]) < now - 900]:
        recent.pop(ip, None)
    on = bool(lim and lim.get("on"))
    want = {}
    if on and not lim_cfg["why"]:
        base = [never_block(4), never_block(6), lim_cfg["routing"]]
        for email, keep in (lim.get("users") or {}).items():
            if MANAGED.match(email) and isinstance(keep, dict):
                want[email] = (json.dumps([keep, tags, base], sort_keys=True), keep)
    lim_info["on"] = int(on)
    if not on:
        lim_info["why"] = ""
    elif lim_cfg["why"]:
        lim_info["why"] = lim_cfg["why"]
    if not want and not lim_have:
        lim_info["n"] = 0
        if on and not lim_cfg["why"]:
            lim_info["why"] = ""
        return
    if now < lim_retry:
        return
    if xray_restarted():
        log("Xray vua khoi dong lai: them lai", len(want), "luat gioi han")
        lim_have.clear()
    if now - lim_at > LIM_REFRESH:
        lim_at = now
        for v in lim_have.values():
            v["sig"] = None
    whole = lim_cfg["routing"] is not None          # ghi cả bảng: có thay đổi là phải đưa đủ mọi luật
    change = [e for e in want if lim_have.get(e, {}).get("sig") != want[e][0]]
    gone = [e for e in lim_have if e not in want]
    if not change and not gone:
        lim_info["n"] = len(lim_have)
        return
    todo = list(want) if whole else change
    rules, new = [], {}
    for e in todo:
        r = limit_rule(e, want[e][1], tags)
        if r is None:
            if e in lim_have:
                gone.append(e)
            continue
        lim_seq += 1
        r["ruleTag"] = "%s%s-%x-%d" % (LIM_TAG, e.split("@")[0], int(now), lim_seq)
        rules.append(r)
        new[e] = {"sig": want[e][0], "tag": r["ruleTag"]}
    if (rules or whole) and not rules_push(rules):
        lim_retry = now + 30
        return
    old = [lim_have[e]["tag"] for e in list(new) + gone if e in lim_have]   # luật mới đã vào rồi mới gỡ luật cũ: không hở lúc nào
    if old and not whole:
        rules_drop(old)
    fresh = [e for e in new if e not in lim_have or lim_have[e]["sig"] is not None]
    for e in gone:
        lim_have.pop(e, None)
    lim_have.update(new)
    lim_info["n"], lim_info["why"] = len(lim_have), ""
    limit_save()
    for e in fresh:
        cut_extra(e, want[e][1])
    log("gioi han thiet bi: %d UUID dang du cho (them/sua %d, go %d)" % (len(lim_have), len(rules), len(gone)))


def limit_clear():
    """Bỏ hết luật chặn (mất liên lạc với panel, hoặc gỡ agent)."""
    if not lim_have:
        return
    if lim_cfg["routing"] is not None:
        rules_push([])
    else:
        rules_drop([v["tag"] for v in lim_have.values()])
    lim_have.clear()
    lim_info["n"] = 0
    limit_save()


def cycle():
    if time.time() < gone_until:
        limit_clear()
        return
    global known_tags, lim_last_ok
    load_cdn()
    detect_self_ips()
    ibs = inbounds()
    if ibs:
        known_tags = set(ibs)
    read_log()
    read_stats()
    res = sync(list(ibs) if ibs else [])     # đúng thứ tự trong file cấu hình Xray
    if res is None:
        if lim_have and time.time() - lim_last_ok > LIM_OFFLINE:
            log("mat lien lac voi panel qua lau: tam bo gioi han thiet bi")
            limit_clear()
        return                      # panel không liên lạc được: giữ nguyên, không gỡ gì
    lim_last_ok = time.time()
    desired, tiers, lim = res
    if not ibs:
        return
    try:
        limit_apply(lim, list(ibs))
    except Exception as e:          # phần giới hạn lỗi thì việc đồng bộ UUID vẫn phải chạy
        lim_info["why"] = "lỗi agent: %r" % e
        log("gioi han thiet bi loi:", repr(e))
    users = {u["email"]: u for u in desired if MANAGED.match(u["email"])}
    for tag, ib in ibs.items():
        region = tiers.get(tag, "all")          # cổng này dành cho gói nào (all = mọi gói)
        want = {e: u for e, u in users.items()
                if region == "all" or ("japan" if u.get("tier") == "japan" else "vietnam") == region}
        have = current_users(tag)
        if have is None:
            continue
        add = [want[e] for e in want if e not in have]
        rem = [e for e in have if MANAGED.match(e) and e not in want]
        if add:
            add_users(tag, ib, add)
        if rem:
            remove_users(tag, rem)


def mask_ip(ip):
    """Che bớt IP khi in ra màn hình (ảnh chụp gửi người khác không lộ IP khách): 113.161.*.25, 2402:800:*:*:1a2b."""
    if ":" in ip:
        p = ip.split(":")
        return ":".join(p[:2]) + ":*:" + p[-1] if len(p) > 3 else ip
    p = ip.split(".")
    return "%s.%s.*.%s" % (p[0], p[1], p[3]) if len(p) == 4 else ip


def tag_names():
    """tag -> tên cấu hình, đọc từ tệp link của neko-setup (tag<TAB>tên<TAB>link)."""
    names = {}
    for path in (os.environ.get("LINKS_TSV", ""), "/root/neko-links.tsv"):
        try:
            with open(path, encoding="utf-8") as f:
                for line in f:
                    p = line.rstrip("\n").split("\t")
                    if len(p) >= 2 and p[0] and p[1]:
                        names.setdefault(p[0], [])
                        if p[1] not in names[p[0]]:
                            names[p[0]].append(p[1])
        except OSError:
            continue
        if names:
            break
    return {t: " + ".join(v) for t, v in names.items()}


def diag(seconds):
    """Kiểm tra IP thiết bị: theo dõi access log N giây trong lúc bạn dùng VPN trên điện thoại, rồi cho biết
    từng cấu hình có nhận được IP thật của thiết bị không, và thiết bị nào được panel tính."""
    from collections import Counter
    try:
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass
    load_cdn()
    detect_self_ips()
    if PANEL_URL and TOKEN:      # lấy danh sách IP các node khác từ panel (không bắt buộc)
        try:
            req = urllib.request.Request(PANEL_URL + "/api/agent/sync", data=json.dumps({"node": NODE}).encode(), method="POST",
                                         headers={"Content-Type": "application/json", "Authorization": "Bearer " + TOKEN})
            with urllib.request.urlopen(req, timeout=15) as r:
                set_infra(json.loads(r.read().decode()).get("infra_ips"))
        except Exception as e:
            print("(không lấy được danh sách IP các node từ panel: %s)" % e)
    if not infra_tbl[4][0] and not infra_tbl[6][0]:
        set_infra(self_ips)
    ibs = inbounds() or {}
    names = tag_names()
    print("=== Kiểm tra IP thiết bị (agent v%s), theo dõi %d giây ===" % (VERSION, seconds))
    print(">>> Ngay bây giờ: bật VPN trên điện thoại, mở vài trang web (YouTube, Facebook...).")
    print(">>> Muốn kiểm tra nhiều cấu hình thì đổi qua từng cấu hình, mỗi cấu hình dùng khoảng 10 giây.\n")
    try:
        f = open(LOG, "r", errors="ignore")
    except OSError as e:
        sys.exit("Không mở được access log %s: %s" % (LOG, e))
    f.seek(0, 2)
    by_tag, devs = {}, {}
    end = time.time() + seconds
    nxt = time.time() + 10
    while time.time() < end:
        line = f.readline()
        if not line:
            time.sleep(0.3)
            if time.time() >= nxt:
                nxt += 10
                n = sum(sum(v.values()) for v in by_tag.values())
                print("  ... còn %d giây, đã thấy %d kết nối" % (max(0, int(end - time.time())), n), flush=True)
            continue
        r = parse_line(line)
        if not r:
            continue
        ip, host, port, tag, email, way = r
        if tag == "api" or (ibs and tag and tag not in ibs):
            continue
        k = ip_kind(ip)
        if k is None:
            continue
        probe = is_probe(host, port)
        t = by_tag.setdefault(tag or "?", Counter())
        if way == LIM_OUT:
            t["lim"] += 1
            continue
        t["probe" if probe else k] += 1
        if k != "ok":
            continue
        managed = bool(MANAGED.match(email))
        d = devs.setdefault((ip, email if managed else ""), {"real": 0, "probe": 0, "tags": Counter(), "managed": managed,
                                                              "who": email})
        d["probe" if probe else "real"] += 1
        d["tags"][tag or "?"] += 1
    f.close()
    if not by_tag:
        print("\nKhông thấy kết nối VLESS nào trong %d giây." % seconds)
        print("- Kiểm tra điện thoại đang bật VPN với một cấu hình của node %s." % NODE)
        print("- Nút Ping (TCP/ICMP) không đi qua VLESS nên Xray không ghi gì; hãy mở trang web thật.")
        print("- Kiểm tra Xray có ghi access log: tail -f %s" % LOG)
        return
    print("\n--- Theo cấu hình ---")
    bad = []
    for tag, c in sorted(by_tag.items(), key=lambda kv: -sum(kv[1].values())):
        nm = names.get(tag, "")
        lab = "%s (%s)" % (nm, tag) if nm else tag
        real = c["ok"] + c["cdn"] + c["local"] + c["infra"]
        if c["ok"]:
            v = "✔ thấy IP thật của thiết bị"
        elif c["cdn"]:
            v = "✗ Xray chỉ thấy IP của CDN (Cloudflare/CloudFront): panel KHÔNG đếm được thiết bị"
            bad.append(lab)
        elif c["local"]:
            v = "✗ Xray chỉ thấy IP nội bộ 127.0.0.1: nginx chưa chuyển IP khách cho Xray"
            bad.append(lab)
        elif c["infra"]:
            v = "! chỉ thấy IP của một node Neko (đang kiểm tra qua tunnel của node khác)"
        elif c["lim"]:
            v = "✋ đang bị từ chối: UUID đã đủ số thiết bị"
        else:
            v = "! chỉ có lượt kiểm tra mạng (Real Delay), chưa có kết nối thật"
        print(" %s" % lab)
        print("    %d kết nối thật, %d kiểm tra mạng%s: %s" % (real, c["probe"], ", %d bị từ chối vì vượt giới hạn" % c["lim"] if c["lim"] else "", v))
    print("\n--- Thiết bị thấy được (IP đã che bớt 1 phần) ---")
    if not devs:
        print(" (không có IP thật nào)")
    for (ip, _e), d in sorted(devs.items(), key=lambda kv: -(kv[1]["real"] + kv[1]["probe"])):
        via = ", ".join(names.get(t, t) for t, _ in d["tags"].most_common(2))
        if not d["managed"]:
            who = "UUID không do panel tạo%s" % (" (" + d["who"] + ")" if d["who"] else " (UUID quản trị)")
            v = "panel hiện ở mục 'Thiết bị dùng UUID ngoài panel', không tính vào khách" if d["real"] else "chỉ kiểm tra mạng"
        else:
            who = "UUID panel %s" % d["who"].split("@")[0]
            v = "panel TÍNH là thiết bị của khách" if d["real"] else "chỉ kiểm tra mạng, panel KHÔNG tính"
        print(" %-22s %s" % (mask_ip(ip), who))
        print("    %d kết nối thật, %d kiểm tra mạng, qua: %s -> %s" % (d["real"], d["probe"], via or "?", v))
    print("\n--- Kết luận ---")
    if bad:
        print("✗ Cấu hình chưa nhận IP thật: %s" % "; ".join(bad))
        print("  Sửa: nekomenu > 19 (cho nginx nhận IP thật qua Cloudflare/CloudFront), rồi kiểm tra lại.")
    else:
        print("✔ Mọi cấu hình đã dùng trong lúc kiểm tra đều nhận được IP thật của thiết bị.")
    if any(not d["managed"] and d["real"] for d in devs.values()):
        print("! Có thiết bị dùng UUID không do panel tạo (thường là link quản trị trong nekomenu > 2).")
        print("  Panel chỉ đếm thiết bị của UUID tạo trên panel; muốn thử, hãy tạo 1 UUID trên panel rồi dùng link đó.")


def main():
    if "--diag" in sys.argv:
        i = sys.argv.index("--diag")
        try:
            sec = int(sys.argv[i + 1])
        except (IndexError, ValueError):
            sec = 90
        return diag(max(10, min(sec, 900)))
    if "--limit-clear" in sys.argv:         # gỡ agent: trả Xray về như chưa có luật chặn nào
        inbounds()
        limit_load()
        return limit_clear()
    if not PANEL_URL or not TOKEN:
        sys.exit("Thieu PANEL_URL hoac AGENT_TOKEN")
    log("Neko Agent v%s chay, node=%s, panel=%s%s" % (VERSION, NODE, PANEL_URL, " (DRY)" if DRY else ""))
    log("inbound quan ly:", ", ".join("%s(flow=%s)" % (t, v["flow"] or "-") for t, v in (inbounds() or {}).items()) or "KHONG CO")
    once = "--once" in sys.argv
    limit_load()
    while True:
        try:
            cycle()
        except Exception as e:
            log("loi bat ngo:", repr(e))
        if once:
            return
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
NEKO_AGENT_PY_EOF
}

# Đọc/sửa cấu hình Xray cho panel (API, thống kê, access log, trustedXForwardedFor).
# run_patch inspect|apply <cấu hình> <thư mục log> <cổng API muốn dùng> [nhãn sao lưu]
# In ra từng dòng: <loại>TAB<nội dung>TAB<gợi ý>
run_patch() {
python3 -I - "$@" <<'NEKO_PATCH_PY'
import glob, json, os, re, shutil, sys, time

mode, path, logdir, want_port = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
bak_tag = sys.argv[5] if len(sys.argv) > 5 and re.fullmatch(r"[a-z-]{1,20}", sys.argv[5]) else "neko"
HDRS = ["X-Real-IP", "CF-Connecting-IP", "X-Forwarded-For"]
NETS = ("ws", "xhttp", "httpupgrade", "splithttp")
MANAGED = re.compile(r"^[0-9a-f]{8}@neko$")


def out(kind, text, hint=""):
    print("%s\t%s\t%s" % (kind, text, hint))


def var(k, v):
    out("var", k, v)


try:
    raw = open(path, encoding="utf-8").read()
    c = json.loads(raw) if raw.strip() else {}
    if not isinstance(c, dict):
        raise ValueError("tệp không phải một đối tượng JSON")
except Exception as e:
    out("err", "Không đọc được cấu hình Xray %s: %s" % (path, e),
        "Sửa lỗi cú pháp JSON (hoặc khôi phục từ bản sao lưu) rồi chạy lại.")
    sys.exit(2)

before = json.dumps(c, sort_keys=True)
changes = []

# --- access log: agent đọc log này để biết IP khách và kích hoạt UUID ---
lg = c.get("log") if isinstance(c.get("log"), dict) else {}
acc = str(lg.get("access") or "")
if acc.lower() in ("", "none"):
    lg["access"] = os.path.join(logdir, "access.log")
    changes.append("Bật access log (agent cần đọc để biết IP khách và kích hoạt UUID)")
c["log"] = lg
var("ACCESS_LOG", lg["access"])

# --- thống kê lưu lượng ---
if not isinstance(c.get("stats"), dict):
    c["stats"] = {}
    changes.append("Bật thống kê lưu lượng (stats)")

pol = c.get("policy") if isinstance(c.get("policy"), dict) else {}
levels = pol.get("levels") if isinstance(pol.get("levels"), dict) else {}
lv0 = levels.get("0") if isinstance(levels.get("0"), dict) else {}
if not (lv0.get("statsUserUplink") and lv0.get("statsUserDownlink")):
    lv0["statsUserUplink"] = True
    lv0["statsUserDownlink"] = True
    changes.append("Bật thống kê lưu lượng theo từng UUID (policy)")
levels["0"] = lv0
pol["levels"] = levels
system = pol.get("system") if isinstance(pol.get("system"), dict) else {}
if not (system.get("statsInboundUplink") and system.get("statsInboundDownlink")):
    system["statsInboundUplink"] = True
    system["statsInboundDownlink"] = True
    changes.append("Bật thống kê lưu lượng theo từng cổng/inbound (policy.system) cho bảng thống kê cấu hình trên panel")
pol["system"] = system
c["policy"] = pol

# --- API (agent dùng API này để thêm/gỡ UUID và đọc lưu lượng) ---
api = c.get("api") if isinstance(c.get("api"), dict) else None
tag = (api or {}).get("tag") or "api"
svcs = list((api or {}).get("services") or [])
need = [s for s in ("HandlerService", "StatsService", "RoutingService") if s not in svcs]
if api is None or need or not api.get("tag"):
    c["api"] = dict(api or {}, tag=tag, services=svcs + need)
    changes.append("Bật API Xray (HandlerService, StatsService, RoutingService)")

ibs = c.get("inbounds") if isinstance(c.get("inbounds"), list) else []
c["inbounds"] = ibs
api_ib = next((i for i in ibs if isinstance(i, dict) and i.get("tag") == tag), None)
if api_ib is None:
    used = set()
    for i in ibs:
        if isinstance(i, dict) and str(i.get("port", "")).isdigit():
            used.add(int(i["port"]))
    port = want_port
    while port in used:
        port += 1
    api_ib = {"tag": tag, "listen": "127.0.0.1", "port": port, "protocol": "dokodemo-door",
              "settings": {"address": "127.0.0.1"}}
    ibs.append(api_ib)
    changes.append("Thêm cổng API nội bộ 127.0.0.1:%d (không mở ra Internet)" % port)
    host = "127.0.0.1"
else:
    port = api_ib.get("port")
    host = str(api_ib.get("listen") or "127.0.0.1")
    if host not in ("127.0.0.1", "localhost", "::1"):
        out("warn", "Cổng API Xray đang nghe ở địa chỉ %s: ai cũng có thể gọi API (thêm/xóa UUID) nếu cổng này mở ra ngoài." % host,
            "Đổi \"listen\" của inbound \"%s\" thành \"127.0.0.1\" trong cấu hình Xray, rồi chạy lại script." % tag)
        host = "127.0.0.1"
    if str(host) == "localhost":
        host = "127.0.0.1"
var("API_SERVER", "%s:%s" % (host, port))

rt = c.get("routing") if isinstance(c.get("routing"), dict) else {}
rules = rt.get("rules") if isinstance(rt.get("rules"), list) else []
if not any(isinstance(r, dict) and r.get("outboundTag") == tag and r.get("inboundTag") == [tag] for r in rules):
    rules.insert(0, {"type": "field", "inboundTag": [tag], "outboundTag": tag})
    changes.append("Thêm luật routing cho cổng API")
rt["rules"] = rules
c["routing"] = rt

# --- giới hạn thiết bị (agent v2.7): kết nối vượt giới hạn đi vào outbound chặn riêng, để access log phân biệt được ---
obs = c.get("outbounds") if isinstance(c.get("outbounds"), list) else []
if not obs:
    obs.append({"tag": "direct", "protocol": "freedom"})
if not any(isinstance(o, dict) and o.get("tag") == "neko-limit" and o.get("protocol") == "blackhole" for o in obs):
    obs = [o for o in obs if not (isinstance(o, dict) and o.get("tag") == "neko-limit")]
    obs.append({"tag": "neko-limit", "protocol": "blackhole"})
    changes.append("Thêm outbound neko-limit (từ chối thiết bị vượt giới hạn IP của UUID)")
c["outbounds"] = obs


def is_local(listen):
    s = str(listen or "").strip()
    return s in ("localhost", "::1") or s.startswith("127.") or s.startswith("/") or s.startswith("@")


# --- trustedXForwardedFor: lấy IP thật của khách từ nginx/CDN đứng trước Xray ---
fixed, rows, tags, managed_in = [], [], [], {}
for i in ibs:
    if not isinstance(i, dict) or i.get("protocol") != "vless":
        continue
    t = str(i.get("tag") or "(không có tag)")
    tags.append(t)
    ss = i.get("streamSettings") if isinstance(i.get("streamSettings"), dict) else {}
    net = ss.get("network") or "tcp"
    listen = i.get("listen") or "0.0.0.0"
    clients = (i.get("settings") or {}).get("clients") or []
    nm = sum(1 for x in clients if isinstance(x, dict) and MANAGED.match(str(x.get("email") or "")))
    if nm:
        managed_in[t] = nm
    state = ""
    if is_local(listen) and net in NETS:
        so = ss.get("sockopt") if isinstance(ss.get("sockopt"), dict) else {}
        cur = so.get("trustedXForwardedFor")
        cur = list(cur) if isinstance(cur, list) else []
        miss = [h for h in HDRS if h not in cur]
        if miss:
            so["trustedXForwardedFor"] = cur + miss
            ss["sockopt"] = so
            i["streamSettings"] = ss
            fixed.append(t)
            state = "sẽ thêm trustedXForwardedFor"
        else:
            state = "đã có trustedXForwardedFor"
    else:
        state = "nghe trực tiếp, thấy IP thật"
    rows.append("  %-18s %-22s %-11s %2d client  (%s)" % (t, "%s:%s" % (listen, i.get("port")), net, len(clients), state))
if fixed:
    changes.append("Thêm trustedXForwardedFor cho: %s (inbound đứng sau nginx/CDN)" % ", ".join(fixed))

for r in rows:
    out("row", r)
var("VLESS_COUNT", str(len(tags)))
var("VLESS_TAGS", ",".join(tags))
var("MANAGED_N", str(sum(managed_in.values())))
if managed_in:
    out("warn", "Có client mang email dạng xxxxxxxx@neko (%s): agent sẽ QUẢN LÝ các client này, UUID nào không có trong panel sẽ bị gỡ khỏi node." %
        ", ".join("%s=%d" % kv for kv in managed_in.items()),
        "Nếu đó là UUID đang dùng thật, hãy tạo đúng các UUID đó trong panel trước, hoặc đổi email của chúng sang dạng khác.")

after = json.dumps(c, sort_keys=True)
changed = before != after
for ch in changes:
    out("chg", ch)
var("CHANGED", "1" if changed else "0")

if mode == "apply" and changed:
    bak = path + ".bak-" + bak_tag + "-" + time.strftime("%Y%m%d-%H%M%S")
    shutil.copy2(path, bak)
    if bak_tag != "neko":   # bản sao lưu của tự chữa: chỉ giữ 5 bản mới nhất
        for old in sorted(glob.glob(path + ".bak-" + bak_tag + "-*"))[:-5]:
            try:
                os.remove(old)
            except OSError:
                pass
    var("BACKUP", bak)
    tmp = path + ".neko-tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(c, f, indent=2, ensure_ascii=False)
        f.write("\n")
    st = os.stat(path)
    shutil.copymode(path, tmp)
    try:
        os.chown(tmp, st.st_uid, st.st_gid)
    except OSError:
        pass
    os.replace(tmp, path)
NEKO_PATCH_PY
}

have() { command -v "$1" >/dev/null 2>&1; }
port_open() { (exec 4<>"/dev/tcp/127.0.0.1/$1") >/dev/null 2>&1; }
sha_of() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
svc_has() { systemctl cat "$1.service" >/dev/null 2>&1; }
env_get() { [ -f "$AGENT_ENV" ] || return 0; grep -m1 -E "^$1=" "$AGENT_ENV" 2>/dev/null | cut -d= -f2- || true; }
valid_node() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$ ]]; }
valid_token() { [[ $1 =~ ^[A-Za-z0-9._~+/=:-]{6,256}$ ]]; }

xray_bin() {
  local b; b=$(command -v xray 2>/dev/null || true)
  [ -n "$b" ] || for b in /usr/local/bin/xray /usr/bin/xray /usr/local/sbin/xray; do [ -x "$b" ] && break; b=""; done
  printf '%s' "$b"
}
# đường dẫn cấu hình Xray thật (lấy từ dịch vụ systemd nếu có -c/-config)
xray_conf_path() {
  local ex p
  ex=$(systemctl cat "$XRAY_SERVICE.service" 2>/dev/null | grep -E '^ExecStart=' | head -1 || true)
  p=$(printf '%s' "$ex" | sed -nE 's/.*[[:space:]]-(c|config)[ =]+([^[:space:]]+).*/\2/p' | head -1)
  printf '%s' "${p:-$CONF}"
}
xray_conf_is_dir() { [[ $(systemctl cat "$XRAY_SERVICE.service" 2>/dev/null | grep -E '^ExecStart=' | head -1 || true) == *[[:space:]]-confdir* ]]; }
xray_user() {
  local u
  u=$(systemctl show "$XRAY_SERVICE" -p User --value 2>/dev/null | tr -d ' \r\n' || true)
  [ -n "$u" ] || u=$(systemctl cat "$XRAY_SERVICE.service" 2>/dev/null | sed -n 's/^User=\(.*\)$/\1/p' | head -1 | tr -d ' \r\n' || true)
  printf '%s' "$u"
}
fix_log_owner() {
  local u grp
  mkdir -p "$XLOG_DIR"
  u=$(xray_user)
  if [ -n "$u" ] && [ "$u" != root ] && id "$u" >/dev/null 2>&1; then
    grp=$(id -gn "$u" 2>/dev/null || true)
    chown -R "$u:${grp:-$u}" "$XLOG_DIR" 2>/dev/null || true
  fi
  return 0
}
xray_test_file() {   # xray_test_file <cấu hình> : 0 nếu hợp lệ; XRAY_TEST_OUT giữ thông báo
  local b out rc; b=$(xray_bin)
  [ -n "$b" ] || { XRAY_TEST_OUT="không tìm thấy xray"; return 1; }
  out=$("$b" run -test -config "$1" 2>&1); rc=$?
  if [ $rc -ne 0 ] && grep -qiE 'unknown (command|flag)|flag provided but not defined' <<< "$out"; then
    out=$("$b" -test -config "$1" 2>&1); rc=$?
  fi
  XRAY_TEST_OUT=$out
  return $rc
}
# cổng API: giữ cổng đang dùng (agent đã biết), không thì 10085 (hoặc cổng trống kế tiếp)
api_port_pick() {
  local p="" s
  s=$(env_get XRAY_SERVER); [ -z "$s" ] || p=${s##*:}
  if [ -z "$p" ] && [ -f "$CONF" ]; then
    p=$(python3 -I -c 'import json,sys
try:
    c=json.load(open(sys.argv[1]))
    t=(c.get("api") or {}).get("tag") or "api"
    print(next((str(i.get("port")) for i in c.get("inbounds",[]) if isinstance(i,dict) and i.get("tag")==t), ""))
except Exception:
    print("")' "$CONF" 2>/dev/null || true)
  fi
  [[ $p =~ ^[0-9]+$ ]] || p=$API_PORT_DEF
  printf '%s' "$p"
}
# phân tích kết quả run_patch
PATCH_CHANGES=(); PATCH_ERR=""; PATCH_HINT=""; PATCH_CHANGED=0; PATCH_API=""; PATCH_BACKUP=""; PATCH_ROWS=(); PATCH_WARNS=()
PATCH_VLESS=0; PATCH_MANAGED=0; PATCH_ACCESS=""
parse_patch() {
  local kind text hint
  PATCH_CHANGES=(); PATCH_ERR=""; PATCH_HINT=""; PATCH_CHANGED=0; PATCH_API=""; PATCH_BACKUP=""; PATCH_ROWS=(); PATCH_WARNS=()
  PATCH_VLESS=0; PATCH_MANAGED=0; PATCH_ACCESS=""
  while IFS=$'\t' read -r kind text hint; do
    case "$kind" in
      row)  PATCH_ROWS+=("$text") ;;
      chg)  PATCH_CHANGES+=("$text") ;;
      warn) PATCH_WARNS+=("$text${hint:+  →  $hint}") ;;
      err)  PATCH_ERR=$text; PATCH_HINT=$hint ;;
      var)  case "$text" in
              API_SERVER)  PATCH_API=$hint ;;
              ACCESS_LOG)  PATCH_ACCESS=$hint ;;
              CHANGED)     PATCH_CHANGED=$hint ;;
              BACKUP)      PATCH_BACKUP=$hint ;;
              VLESS_COUNT) PATCH_VLESS=$hint ;;
              MANAGED_N)   PATCH_MANAGED=$hint ;;
            esac ;;
    esac
  done
  return 0
}

# ------------------------------------------------------------------ giao diện của phần panel
J_WARNS=(); J_FAILS=(); J_N=0; J_TOTAL=10
j_step() { J_N=$((J_N + 1)); printf '\n%s[%d/%d] %s%s\n' "$C_C$C_B" "$J_N" "$J_TOTAL" "$1" "$C_0"; }
j_ok()   { printf '  %s✔%s %s\n' "$C_G" "$C_0" "$*"; }
j_info() { printf '    %s\n' "$*"; }
j_warn() { printf '  %s⚠%s %s\n' "$C_Y" "$C_0" "$1"; J_WARNS+=("$1${2:+  →  $2}"); [ -z "${2:-}" ] || printf '    %s→ %s%s\n' "$C_D" "$2" "$C_0"; }
j_fail() { printf '  %s✘%s %s\n' "$C_R" "$C_0" "$1"; J_FAILS+=("$1${2:+  →  $2}"); [ -z "${2:-}" ] || printf '    %s→ %s%s\n' "$C_D" "$2" "$C_0"; }
j_die()  { j_fail "$1" "${2:-}"; printf '\n%sĐã dừng. %s%s\n' "$C_R" "${3:-Chưa có thay đổi nào ngoài các bước đã báo ở trên.}" "$C_0"; exit 1; }
J_YES=0
j_init_input() {
  if [ -n "${NEKO_TTY:-}" ]; then { exec 3<"$NEKO_TTY"; } 2>/dev/null && return 0; fi
  if [ -t 0 ]; then exec 3<&0; return 0; fi
  { exec 3</dev/tty; } 2>/dev/null && return 0
  exec 3</dev/null; return 0
}
j_yesno() {   # j_yesno "câu hỏi" y|n
  local q=$1 def=${2:-y} a="" h="[Y/n]"
  [ "$def" = n ] && h="[y/N]"
  if [ "$J_YES" = 1 ]; then
    if [ "$def" = y ]; then printf '  %s %s→ tự chọn: có%s\n' "$q" "$C_D" "$C_0"; return 0; fi
    printf '  %s %s→ tự chọn: không%s\n' "$q" "$C_D" "$C_0"; return 1
  fi
  printf '  %s %s: ' "$q" "$h"
  IFS= read -r -u 3 a || a=""
  a=$(printf '%s' "$a" | tr 'A-Z' 'a-z'); [ -n "$a" ] || a=$def
  case "$a" in y|yes|c|co|có) return 0 ;; *) return 1 ;; esac
}
j_ask() {   # j_ask BIEN "câu hỏi" "mặc định"
  local __v=$1 __q=$2 __d=${3-} __a=""
  if [ "$J_YES" = 1 ]; then printf -v "$__v" '%s' "$__d"; return 0; fi
  if [ -n "$__d" ]; then printf '  %s %s[%s]%s: ' "$__q" "$C_D" "$__d" "$C_0"; else printf '  %s: ' "$__q"; fi
  IFS= read -r -u 3 __a || __a=""
  [ -n "$__a" ] || __a=$__d
  printf -v "$__v" '%s' "$(trim "$__a")"
}
j_secret() {   # j_secret BIEN "câu hỏi"  (không hiện ký tự)
  local __v=$1 __q=$2 __a=""
  printf '  %s: ' "$__q"
  IFS= read -r -s -u 3 __a || __a=""
  printf '\n'
  printf -v "$__v" '%s' "$__a"
}

public_ip() {
  local ip u
  for u in https://api.ipify.org https://ifconfig.me/ip https://icanhazip.com; do
    ip=$(curl -4fsS -m 6 "$u" 2>/dev/null | tr -d ' \r\n' || true)
    is_ipv4 "${ip:-x}" && { printf '%s' "$ip"; return 0; }
  done
  ip=$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' | head -1 || true)
  [ -z "$ip" ] || printf '%s' "$ip"
  return 0
}

# Danh sách cấu hình gửi lên panel: tag<TAB>tên<TAB>link (UUID trong link thay bằng {uuid})
join_configs_json() {
  local conf=$1 tsv=""
  if [ -s "$LINKS_TSV" ]; then tsv=$LINKS_TSV
  elif [ -f "$SAVED" ] && [ -f "$ENVF" ] && [ -f "$CONF" ] && [ "$conf" = "$CONF" ]; then
    ( set +eE; trap - ERR; load_config "$SAVED"; compute_routes; stage_links ) >/dev/null 2>&1 || true
    [ -s "$LINKS_TSV" ] && tsv=$LINKS_TSV
  fi
  python3 -I - "$conf" "$tsv" <<'PY'
import json, re, sys
conf, tsv = sys.argv[1], sys.argv[2]
tags = []
try:
    c = json.load(open(conf, encoding="utf-8"))
    for i in c.get("inbounds", []):
        if isinstance(i, dict) and i.get("protocol") == "vless" and i.get("tag") and i.get("tag") != "api":
            tags.append(str(i["tag"])[:40])
except Exception:
    pass
by = {}
if tsv:
    for line in open(tsv, encoding="utf-8", errors="ignore"):
        p = line.rstrip("\n").split("\t")
        if len(p) != 3 or p[0] not in tags or not p[2].startswith("vless://"):
            continue
        link = re.sub(r"^vless://[0-9a-fA-F-]{36}@", "vless://{uuid}@", p[2])
        by.setdefault(p[0], []).append({"name": p[1][:80], "link": link[:2000]})
def short(n):
    # panel giới hạn tên 40 ký tự: bỏ chữ lặp lại ở mọi cấu hình trước khi cắt
    n = re.sub(r"^VLESS ", "", n)
    n = re.sub(r" ENCRYPTION\b", "", n)
    n = n.replace("CLOUDFLARE PROXY", "CF PROXY")
    return n[:40].rstrip()
out = []
for t in tags:
    ls = by.get(t, [])
    names = list(dict.fromkeys(x["name"] for x in ls))
    nm = short(names[0]) if names else ""
    if len(names) > 1:
        both = short(names[0]) + " + " + short(names[1])
        nm = both if len(both) <= 40 else (nm[:34].rstrip() + " (+%d)" % (len(names) - 1))
    out.append({"tag": t, "name": nm, "links": ls[:4]})
print(json.dumps(out, ensure_ascii=False))
PY
}

# Gọi panel để đăng ký node bằng mật khẩu. In ra token (chỉ để ghi vào tệp, không hiển thị).
# Mã thoát: 0 = được, 2 = sai mật khẩu, 3 = panel chưa bật/hết hạn, 4 = tên trùng VPS khác, 5 = thử quá nhiều,
#           6 = panel cũ (chưa có tính năng), 7 = lỗi mạng/khác (thông báo ở stderr)
join_enroll() {   # join_enroll <panel> <node> <ip> <configs.json-file> ; mật khẩu qua biến NEKO_PW
  python3 -I - "$1" "$2" "$3" "$4" "$VERSION" <<'PY'
import json, os, sys, urllib.request, urllib.error
panel, node, ip, cfgf, ver = sys.argv[1:6]
try:
    cfgs = json.load(open(cfgf, encoding="utf-8"))
except Exception:
    cfgs = []
body = json.dumps({"password": os.environ.get("NEKO_PW", ""), "node": node, "ip": ip, "configs": cfgs,
                   "setup_ver": ver}).encode()
req = urllib.request.Request(panel.rstrip("/") + "/api/enroll", data=body, method="POST",
                             headers={"Content-Type": "application/json", "User-Agent": "neko-setup/" + ver})
try:
    with urllib.request.urlopen(req, timeout=25) as r:
        d = json.loads(r.read().decode())
    tok = d.get("token") or ""
    if not tok:
        sys.stderr.write("panel không trả về token\n"); sys.exit(7)
    print(tok)
    sys.exit(0)
except urllib.error.HTTPError as e:
    try:
        msg = json.loads(e.read().decode()).get("detail") or ""
    except Exception:
        msg = ""
    sys.stderr.write("%s\n" % (msg or ("HTTP %d" % e.code)))
    sys.exit({401: 2, 403: 3, 409: 4, 429: 5, 404: 6, 405: 6}.get(e.code, 7))
except Exception as e:
    sys.stderr.write("không gọi được panel: %s\n" % e)
    sys.exit(7)
PY
}

agent_write_env() {   # agent_write_env <panel> <token> <node> <xray_bin> <conf> <api> <access_log>
  local tmp um
  um=$(umask); umask 077
  tmp=$(mktemp)
  {
    printf 'PANEL_URL=%s\n' "$1"
    printf 'AGENT_TOKEN=%s\n' "$2"
    printf 'NODE_NAME=%s\n' "$3"
    [ "$4" = /usr/local/bin/xray ] || printf 'XRAY_BIN=%s\n' "$4"
    [ "$5" = /usr/local/etc/xray/config.json ] || printf 'XRAY_CONFIG=%s\n' "$5"
    [ "$6" = 127.0.0.1:10085 ] || printf 'XRAY_SERVER=%s\n' "$6"
    [ "$7" = /var/log/xray/access.log ] || printf 'ACCESS_LOG=%s\n' "$7"
    [ "$HEAL_STATE" = /var/lib/neko-agent/heal.json ] || printf 'HEAL_STATE=%s\n' "$HEAL_STATE"
    if [ -f "$AGENT_ENV" ]; then
      grep -E '^[A-Za-z_][A-Za-z0-9_]*=' "$AGENT_ENV" | grep -vE '^(PANEL_URL|AGENT_TOKEN|NODE_NAME|XRAY_BIN|XRAY_CONFIG|XRAY_SERVER|ACCESS_LOG|CDN_CACHE|HEAL_STATE)=' || true
    fi
  } > "$tmp"
  if [ -f "$AGENT_ENV" ] && ! cmp -s "$AGENT_ENV" "$tmp"; then cp -p "$AGENT_ENV" "$AGENT_ENV.bak-$STAMP"; fi
  install -m 600 "$tmp" "$AGENT_ENV"; rm -f "$tmp"; umask "$um"
}

agent_install_files() {   # ghi agent.py, dịch vụ systemd, logrotate
  local tmpa py
  tmpa=$(mktemp)
  emit_agent_py > "$tmpa"
  [ "$(sha_of "$tmpa")" = "$AGENT_SHA256" ] || { rm -f "$tmpa"; return 1; }
  mkdir -p "$AGENT_DIR" "$AGENT_STATE" "$XLOG_DIR" "$UNIT_DIR"
  if [ -f "$AGENT_PY" ] && [ "$(sha_of "$AGENT_PY")" != "$AGENT_SHA256" ]; then cp -p "$AGENT_PY" "$AGENT_PY.bak-$STAMP"; fi
  install -m 755 "$tmpa" "$AGENT_PY"; rm -f "$tmpa"
  py=$(command -v python3)
  cat > "$UNIT_DIR/neko-agent.service" <<EOF
[Unit]
Description=Neko Agent (dong bo UUID voi Neko Panel)
After=network-online.target $XRAY_SERVICE.service
Wants=network-online.target

[Service]
EnvironmentFile=$AGENT_ENV
ExecStart=$py $AGENT_PY
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
  chmod 644 "$UNIT_DIR/neko-agent.service"
  xray_logrotate
  systemctl daemon-reload >/dev/null 2>&1 || true
  return 0
}
xray_logrotate() {
  local other
  other=$(grep -rlE "$XLOG_DIR/(\*|access)" /etc/logrotate.d 2>/dev/null | grep -v 'xray-neko$' | head -1 || true)
  [ -z "$other" ] || return 0
  mkdir -p /etc/logrotate.d
  cat > /etc/logrotate.d/xray-neko <<EOF
$XLOG_DIR/*.log {
    daily
    rotate 3
    maxsize 200M
    missingok
    notifempty
    compress
    delaycompress
    copytruncate
}
EOF
  chmod 644 /etc/logrotate.d/xray-neko
}
agent_once() {   # chạy agent 1 lần với tệp cấu hình, in log của lần chạy
  ( while IFS= read -r line; do case "$line" in [A-Za-z_]*=*) export "${line%%=*}=${line#*=}" ;; esac; done < "$AGENT_ENV"
    cd / && timeout 150 python3 -I "$AGENT_PY" --once 2>&1 ) || true
}

# ------------------------------------------------------------------ đưa VPS lên Neko Panel
do_join() {
  J_WARNS=(); J_FAILS=(); J_N=0
  j_init_input
  local xb conf panel code cur_node cur_tok installed node pub choice n tok rc msg cfgf
  printf '\n%s=== Đưa VPS lên Neko Panel (neko-setup v%s, agent v%s) ===%s\n' "$C_B" "$VERSION" "$AGENT_VERSION" "$C_0"

  j_step "Kiểm tra hệ thống"
  [ "$(id -u)" = 0 ] || j_die "Cần chạy bằng root." "Gõ: sudo -i  rồi chạy lại."
  { have systemctl && [ -d /run/systemd/system ]; } || [ -n "${NEKO_TEST:-}" ] || j_die "Máy này không chạy systemd."
  for n in curl grep sed awk sha256sum python3; do have "$n" || j_die "Thiếu lệnh '$n'." "Cài bằng: apt-get install -y curl python3"; done
  python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 6) else 1)' || j_die "python3 quá cũ (cần 3.6 trở lên)."
  j_ok "Hệ thống sẵn sàng ($(. /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-Linux}"))"

  j_step "Xray và cấu hình VLESS"
  xb=$(xray_bin)
  if [ -z "$xb" ] || [ ! -f "$(xray_conf_path)" ]; then
    j_warn "VPS này chưa có Xray hoặc chưa có cấu hình VLESS."
    if [ -t 1 ] && j_yesno "Cài 7 cấu hình VLESS bằng neko-setup ngay bây giờ (cần Origin Certificate nếu dùng Cloudflare/CloudFront)?" y; then
      NEKO_JOINING=1 bash "$(self_path)" </dev/tty || j_die "Cài cấu hình VLESS chưa xong." "Chạy lại: nekomenu > 9, rồi nekomenu > 11."
      xb=$(xray_bin)
    fi
    [ -n "$xb" ] && [ -f "$(xray_conf_path)" ] || j_die "Cần Xray có cấu hình VLESS trước khi đưa lên panel." "Chạy: sudo bash neko-setup.sh (cài cấu hình), rồi chạy lại mục này."
  fi
  xray_conf_is_dir && j_die "Xray đang dùng nhiều tệp cấu hình (-confdir), chưa hỗ trợ." "Gộp thành một tệp config.json rồi chạy lại."
  svc_has "$XRAY_SERVICE" || [ -n "${NEKO_TEST:-}" ] || j_die "Không thấy dịch vụ systemd '$XRAY_SERVICE'." "Xray chạy dưới tên khác thì chạy lại với XRAY_SERVICE=tên."
  conf=$(xray_conf_path)
  j_ok "Xray: $("$xb" version 2>/dev/null | head -1 | awk '{print $1" "$2}')  cấu hình: $conf"
  parse_patch < <(run_patch inspect "$conf" "$XLOG_DIR" "$(api_port_pick)" 2>&1)
  [ -z "$PATCH_ERR" ] || j_die "$PATCH_ERR" "$PATCH_HINT"
  printf '%s\n' "${PATCH_ROWS[@]}" | sed 's/^/  /'
  [ "${PATCH_VLESS:-0}" != 0 ] || j_die "Xray chưa có inbound VLESS nào." "Cài cấu hình bằng nekomenu > 9 rồi chạy lại."
  j_ok "Có $PATCH_VLESS cấu hình VLESS"
  local w; for w in "${PATCH_WARNS[@]}"; do j_warn "$w"; done
  if [ "$PATCH_CHANGED" = 1 ]; then
    j_info "Sẽ tự bổ sung cho cấu hình Xray (có sao lưu, kiểm tra trước khi áp dụng):"
    for w in "${PATCH_CHANGES[@]}"; do j_info "• $w"; done
  else
    j_ok "Cấu hình Xray đã đủ cho agent: API, thống kê, access log"
  fi

  j_step "Kết nối tới panel"
  panel=${PANEL_URL:-$(env_get PANEL_URL)}; panel=${panel:-$PANEL_DEFAULT}; panel=${panel%/}
  code=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "$panel/" 2>/dev/null || true)
  if [ -z "$code" ] || [ "$code" = 000 ]; then
    j_die "VPS này không gọi được $panel" "Kiểm tra DNS, tường lửa chặn cổng 443 đi ra, đồng hồ hệ thống (date)."
  fi
  j_ok "Gọi được $panel (HTTP $code)"

  j_step "Tên VPS trên panel"
  cur_node=$(env_get NODE_NAME); cur_tok=$(env_get AGENT_TOKEN)
  installed=0; [ -f "$AGENT_PY" ] && [ -f "$AGENT_ENV" ] && installed=1
  [ "$installed" = 1 ] || cur_node=""
  pub=$(public_ip)
  if [ -n "${NEKO_NODE:-}" ]; then
    if [ "$NEKO_NODE" = auto ]; then node=$pub; else node=$NEKO_NODE; fi
  elif [ "$J_YES" = 1 ]; then node=${cur_node:-$pub}
  else
    printf '  Tên dùng để nhận diện VPS (không dấu, không cách; ví dụ vn3, sg2, jp1). Phải khác các VPS đang có.\n'
    choice=1; [ -n "$pub" ] || choice=2
    if [ -n "$cur_node" ]; then printf '    [0] Giữ tên hiện tại: %s\n' "$cur_node"; choice=0; fi
    if [ -n "$pub" ]; then printf '    [1] Lấy IP của VPS làm tên: %s\n' "$pub"; fi
    printf '    [2] Nhập tên khác\n'
    j_ask n "Chọn" "$choice"
    case "$n" in
      0) node=$cur_node ;;
      1) node=$pub ;;
      *) node=""; for n in 1 2 3 4 5; do j_ask node "Nhập tên VPS" ""; valid_node "$node" && break; printf '  %s✘ Chỉ dùng chữ, số, . _ - (tối đa 40 ký tự)%s\n' "$C_R" "$C_0"; node=""; done ;;
    esac
  fi
  valid_node "${node:-}" || j_die "Tên VPS không hợp lệ: '${node:-}'" "Chỉ dùng chữ, số, . _ - và tối đa 40 ký tự."
  j_ok "Tên VPS: $node"

  j_step "Xác thực với panel"
  cfgf=$(mktemp); NEKO_TMP+=("$cfgf")
  join_configs_json "$conf" > "$cfgf" 2>/dev/null || echo '[]' > "$cfgf"
  tok=""
  if [ -n "${NEKO_TOKEN:-}" ]; then
    tok=$NEKO_TOKEN; valid_token "$tok" || j_die "NEKO_TOKEN không hợp lệ."
    j_ok "Dùng AGENT_TOKEN từ biến môi trường (cách cũ)"
  else
    if [ -n "$cur_tok" ] && [ "$node" = "$cur_node" ] && [ "$J_YES" = 1 ] && [ -z "${NEKO_PASSWORD:-}" ]; then
      tok=$cur_tok; j_ok "VPS đã ở trên panel: dùng lại khoá đang lưu trên máy"
    fi
    n=0
    while [ -z "$tok" ] && [ $n -lt 3 ]; do
      n=$((n + 1))
      if [ -n "${NEKO_PASSWORD:-}" ]; then NEKO_PW=$NEKO_PASSWORD
      else
        if [ "$n" = 1 ]; then
          printf '  Mật khẩu thêm VPS: tạo trong Panel > "Thêm VPS mới". Gõ %stoken%s nếu muốn dùng AGENT_TOKEN cũ.\n' "$C_B" "$C_0"
          [ -n "$cur_tok" ] && [ "$node" = "$cur_node" ] && printf '  VPS này đã ở trên panel: %snhấn Enter%s để giữ khoá đang lưu (không gửi lại tên cấu hình).\n' "$C_B" "$C_0"
        fi
        j_secret NEKO_PW "Mật khẩu thêm VPS (ký tự gõ vào không hiện)"
        if [ -z "$NEKO_PW" ] && [ -n "$cur_tok" ] && [ "$node" = "$cur_node" ]; then
          tok=$cur_tok; j_ok "Giữ khoá đang lưu trên máy"; break
        fi
      fi
      if [ "$NEKO_PW" = token ]; then
        j_secret tok "Dán AGENT_TOKEN"; valid_token "$tok" || { tok=""; printf '  %s✘ Token không hợp lệ%s\n' "$C_R" "$C_0"; }
        continue
      fi
      [ -n "$NEKO_PW" ] || { printf '  %s✘ Chưa nhập mật khẩu%s\n' "$C_R" "$C_0"; continue; }
      export NEKO_PW
      rc=0; tok=$(join_enroll "$panel" "$node" "$pub" "$cfgf" 2>"$cfgf.err") || rc=$?
      unset NEKO_PW
      msg=$(head -c 200 "$cfgf.err" 2>/dev/null || true); rm -f "$cfgf.err"
      case $rc in
        0) j_ok "Panel đã nhận VPS $node và cấp khoá riêng cho VPS này (không hiển thị)" ;;
        2) tok=""; printf '  %s✘ Sai mật khẩu%s\n' "$C_R" "$C_0" ;;
        3) j_die "Panel chưa bật mật khẩu thêm VPS hoặc mật khẩu đã hết hạn." "Vào Panel > Thêm VPS mới > đặt mật khẩu, rồi chạy lại." ;;
        4) j_die "${msg:-Tên $node đang được một VPS khác dùng.}" "Chạy lại và chọn tên khác (NEKO_NODE=tên)." ;;
        5) j_die "${msg:-Thử sai quá nhiều lần.}" "Đợi 15 phút rồi thử lại." ;;
        6) j_die "Panel chưa có tính năng mật khẩu thêm VPS (panel cũ hơn v13)." "Cập nhật panel lên v13, hoặc gõ 'token' ở bước mật khẩu để dùng AGENT_TOKEN." ;;
        *) j_die "Không đăng ký được với panel: ${msg:-lỗi không rõ}" "Kiểm tra mạng của VPS và trạng thái panel." ;;
      esac
      [ -z "${NEKO_PASSWORD:-}" ] || [ -n "$tok" ] || j_die "NEKO_PASSWORD sai."
    done
  fi
  [ -n "$tok" ] || j_die "Chưa xác thực được với panel."
  if [ "${PATCH_MANAGED:-0}" != 0 ] && [ "$installed" = 0 ]; then
    j_yesno "Xray đang có ${PATCH_MANAGED} client dạng xxxxxxxx@neko sẽ do agent quản lý (UUID không có trên panel sẽ bị gỡ). Tiếp tục?" n \
      || j_die "Dừng theo yêu cầu." "Đổi email các client đó rồi chạy lại."
  fi

  j_step "Chuẩn bị Xray (API, thống kê, log)"
  local need_restart=0 api
  if [ "$PATCH_CHANGED" = 1 ]; then
    parse_patch < <(run_patch apply "$conf" "$XLOG_DIR" "$(api_port_pick)" 2>&1)
    [ -z "$PATCH_ERR" ] || j_die "$PATCH_ERR" "$PATCH_HINT"
    [ -z "$PATCH_BACKUP" ] || j_ok "Đã sao lưu cấu hình cũ: $PATCH_BACKUP"
    if xray_test_file "$conf"; then j_ok "Kiểm tra cấu hình mới: hợp lệ"
    else
      printf '%s\n' "$XRAY_TEST_OUT" | tail -5 | sed 's/^/      /'
      [ -n "$PATCH_BACKUP" ] && cp -p "$PATCH_BACKUP" "$conf"
      j_die "Xray báo cấu hình mới không hợp lệ." "Đã trả lại cấu hình cũ. Gửi các dòng lỗi phía trên cho người quản trị."
    fi
    need_restart=1
  fi
  api=${PATCH_API:-127.0.0.1:$API_PORT_DEF}
  port_open "${api##*:}" || need_restart=1
  fix_log_owner
  if [ "$need_restart" = 1 ]; then
    j_info "Khởi động lại Xray để bật API (kết nối đang chạy trên VPS này rớt vài giây)."
    if j_yesno "Khởi động lại Xray bây giờ?" y; then
      systemctl restart "$XRAY_SERVICE" >/dev/null 2>&1 || true
      sleep 2
      if [ "$(systemctl is-active "$XRAY_SERVICE" 2>/dev/null || true)" != active ]; then
        journalctl -u "$XRAY_SERVICE" -n 8 --no-pager 2>/dev/null | cut -c1-200 | sed 's/^/      /' || true
        if [ -n "$PATCH_BACKUP" ]; then cp -p "$PATCH_BACKUP" "$conf"; systemctl restart "$XRAY_SERVICE" >/dev/null 2>&1 || true; fi
        j_die "Xray không khởi động lại được." "Đã trả lại cấu hình cũ. Xem log ở trên."
      fi
      j_ok "Đã khởi động lại Xray"
    else
      j_die "Chưa khởi động lại Xray nên API chưa bật." "Chạy lại mục này khi sẵn sàng." "Cấu hình đã được ghi sẵn."
    fi
  fi
  for n in $(seq 1 15); do port_open "${api##*:}" && break; sleep 1; done
  port_open "${api##*:}" && j_ok "API Xray đang mở tại $api" || j_die "API Xray không mở được ở $api." "Xem: journalctl -u $XRAY_SERVICE -n 30 --no-pager"
  if "$xb" api statsquery --server="$api" >/dev/null 2>&1; then j_ok "API trả lời đúng (statsquery)"
  else j_warn "API đã mở nhưng statsquery chưa trả lời." "Xem: $xb api statsquery --server=$api"; fi

  j_step "Cài Neko Agent v$AGENT_VERSION"
  agent_install_files || j_die "Tệp script bị hỏng (agent nhúng không đúng mã kiểm tra)." "Tải lại neko-setup.sh từ GitHub."
  j_ok "Đã ghi $AGENT_PY và dịch vụ neko-agent"
  agent_write_env "$panel" "$tok" "$node" "$xb" "$conf" "$api" "${PATCH_ACCESS:-$XLOG_DIR/access.log}"
  tok=""
  j_ok "Đã ghi $AGENT_ENV (quyền 600, chỉ root đọc được)"
  case $(ngx_realip_state) in
    old|partial) if ngx_realip_fix quiet && [ "$(ngx_realip_state)" = ok ]; then j_ok "nginx nhận IP thật của thiết bị qua Cloudflare/CloudFront (panel đếm đúng thiết bị)"
         else j_warn "Chưa sửa được nginx để nhận IP thật qua CDN." "Chạy lại ở nekomenu > 19."; fi ;;
    ok) j_ok "nginx đã nhận IP thật của thiết bị qua Cloudflare/CloudFront" ;;
  esac
  local old_pub; old_pub=$(env_get NODE_PUBLIC_IPS)
  if [ -n "$old_pub" ] && [ -n "$pub" ] && [[ ",$old_pub," != *",$pub,"* ]]; then
    sed -i '/^NODE_PUBLIC_IPS=/d' "$AGENT_ENV"; j_ok "Đã xoá NODE_PUBLIC_IPS cũ không khớp IP VPS này"
  fi

  j_step "Đồng bộ lần đầu với panel"
  local aout errl
  aout=$(agent_once)
  errl=$(printf '%s\n' "$aout" | grep -E 'panel tra ve loi|khong noi duoc panel' | head -1 || true)
  if [ -n "$errl" ]; then
    j_fail "Không đồng bộ được: $(printf '%s' "$errl" | cut -c1-120)" "Lỗi 401: khoá không đúng (chạy lại mục này). Lỗi 410: VPS đã bị xoá khỏi panel."
  else
    printf '%s\n' "$aout" | grep -E 'Neko Agent v|inbound quan ly' | cut -c1-200 | sed 's/^/      /' || true
    j_ok "Panel đã nhận dữ liệu từ VPS $node"
  fi
  systemctl enable neko-agent >/dev/null 2>&1 || true
  systemctl restart neko-agent >/dev/null 2>&1 || true
  sleep 2
  if [ "$(systemctl is-active neko-agent 2>/dev/null || true)" = active ]; then j_ok "neko-agent đang chạy và tự chạy cùng VPS"
  else j_fail "neko-agent chưa chạy." "Xem: journalctl -u neko-agent -n 30 --no-pager"; fi

  j_step "Agent tự chữa (giữ API Xray luôn bật)"
  if j_yesno "Bật tự chữa: cấu hình Xray bị ghi đè mất API sẽ được sửa lại ngay?" y; then
    heal_install "$conf" && j_ok "Đã bật tự chữa (kiểm tra mỗi phút và ngay khi cấu hình đổi)" || j_warn "Chưa bật được tự chữa." "Bật lại ở nekomenu > 12."
  else j_info "Bỏ qua. Bật sau ở nekomenu > 12."; fi

  j_step "Tối ưu mạng theo vị trí VPS"
  if [ -f "$NET_CONF" ]; then
    net_load_toggles; net_apply_current >/dev/null 2>&1 || true
    j_ok "Đã tối ưu trước đó (hồ sơ $(net_get PROFILE)), áp dụng lại. Bật/tắt từng mục ở nekomenu > 13."
  elif j_yesno "Tự tối ưu mạng theo vị trí VPS (bật cả 4: giảm ping, giảm lag, phản hồi nhanh, chống ngắt)?" y; then
    if net_apply_auto quiet; then j_ok "Đã áp dụng hồ sơ: $(net_profile_label "$(net_get PROFILE)")"; j_info "Bật/tắt từng mục ở nekomenu > 13."
    else j_warn "Chưa tối ưu được mạng." "Thử lại ở nekomenu > 13."; fi
  else j_info "Bỏ qua. Tối ưu sau ở nekomenu > 13."; fi

  printf '\n%s════════════════════════ KẾT QUẢ ════════════════════════%s\n' "$C_B" "$C_0"
  printf '  VPS     : %s%s%s  ->  %s\n' "$C_B" "$node" "$C_0" "$panel"
  printf '  Xray    : %s, %s cấu hình VLESS, API %s\n' "$("$xb" version 2>/dev/null | head -1 | awk '{print $2}')" "$PATCH_VLESS" "$api"
  printf '  Agent   : v%s, %s\n' "$AGENT_VERSION" "$(systemctl is-active neko-agent 2>/dev/null || echo '?')"
  printf '  Tự chữa : %s\n' "$(heal_state_text)"
  if [ ${#J_FAILS[@]} -gt 0 ]; then printf '\n  %sCần xử lý:%s\n' "$C_R$C_B" "$C_0"; for w in "${J_FAILS[@]}"; do printf '   ✘ %s\n' "$w"; done; fi
  if [ ${#J_WARNS[@]} -gt 0 ]; then printf '\n  %sLưu ý:%s\n' "$C_Y$C_B" "$C_0"; for w in "${J_WARNS[@]}"; do printf '   ⚠ %s\n' "$w"; done; fi
  printf '\n  %sTiếp theo trên panel:%s VPS "%s" hiện trong 10-15 giây với tên cấu hình đã điền sẵn.\n' "$C_B" "$C_0" "$node"
  printf '  Bấm vào VPS > "Phân loại cấu hình" > chọn VN / JP / Cả hai cho từng cấu hình > Lưu. Chưa phân loại thì VPS mới chưa phát cho ai.\n\n'
  [ ${#J_FAILS[@]} -eq 0 ]
}

# kiểm tra nhanh tình trạng node với panel (không thay đổi gì)
agent_status() {
  local conf api xb ok_ver
  section "Tình trạng Neko Agent và kết nối panel"
  if [ ! -f "$AGENT_ENV" ]; then echo "  ${C_Y}VPS này chưa được đưa lên Neko Panel.${C_0} Chọn mục 11 để đưa lên."; return 0; fi
  conf=$(xray_conf_path); xb=$(xray_bin)
  echo "  VPS     : $(env_get NODE_NAME)  ->  $(env_get PANEL_URL)"
  echo "  Agent   : $(menu_svc neko-agent)  (bản $(grep -m1 '^VERSION' "$AGENT_PY" 2>/dev/null | cut -d'"' -f2 || echo '?'))"
  ok_ver=$(grep -m1 '^VERSION' "$AGENT_PY" 2>/dev/null | cut -d'"' -f2 || true)
  [ "$ok_ver" = "$AGENT_VERSION" ] || echo "  ${C_Y}Agent chưa phải bản $AGENT_VERSION: chạy mục 11 để cập nhật.${C_0}"
  parse_patch < <(run_patch inspect "$conf" "$XLOG_DIR" "$(api_port_pick)" 2>&1)
  api=${PATCH_API:-127.0.0.1:$API_PORT_DEF}
  if [ -n "$PATCH_ERR" ]; then echo "  ${C_R}✗${C_0} $PATCH_ERR"
  elif [ "$PATCH_CHANGED" = 1 ]; then echo "  ${C_R}✗${C_0} Cấu hình Xray thiếu: $(IFS='; '; echo "${PATCH_CHANGES[*]}")"
  else echo "  ${C_G}✔${C_0} Cấu hình Xray đủ cho agent"; fi
  if port_open "${api##*:}" && [ -n "$xb" ] && "$xb" api statsquery --server="$api" >/dev/null 2>&1; then echo "  ${C_G}✔${C_0} API Xray $api trả lời"
  else echo "  ${C_R}✗${C_0} API Xray $api không trả lời (panel sẽ báo 'Xray không phản hồi')"; fi
  echo "  Tự chữa : $(heal_state_text)"
  echo "  Nhật ký agent gần đây:"
  journalctl -u neko-agent -n 6 --no-pager -o cat 2>/dev/null | cut -c1-150 | sed 's/^/    /' || true
  return 0
}

agent_uninstall() {
  [ -f "$UNIT_DIR/neko-agent.service" ] || [ -d "$AGENT_DIR" ] || { echo "  Không có Neko Agent trên máy này."; return 0; }
  systemctl disable --now neko-agent >/dev/null 2>&1 || true
  if [ -f "$AGENT_PY" ] && [ -f "$AGENT_ENV" ]; then   # bỏ các luật chặn thiết bị còn nằm trong Xray
    ( while IFS= read -r line; do case "$line" in [A-Za-z_]*=*) export "${line%%=*}=${line#*=}" ;; esac; done < "$AGENT_ENV"
      cd / && timeout 60 python3 -I "$AGENT_PY" --limit-clear >/dev/null 2>&1 ) || true
  fi
  rm -f "$UNIT_DIR/neko-agent.service"; systemctl daemon-reload >/dev/null 2>&1 || true
  rm -rf "$AGENT_DIR"
  heal_uninstall quiet
  rm -f "$AGENT_ENV" "$AGENT_ENV".bak-*
  rm -rf "$AGENT_STATE"
  echo "  ${C_G}✔${C_0} Đã gỡ Neko Agent và tự chữa. Xoá VPS khỏi panel bằng nút \"Xoá VPS\" trên panel."
}

# ------------------------------------------------------------------ AGENT TỰ CHỮA (neko-heal)
heal_get() { [ -f "$HEAL_CONF" ] && grep -m1 "^$1=" "$HEAL_CONF" | cut -d= -f2- || true; }
heal_log() { mkdir -p "$(dirname "$HEAL_LOG")"; printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$HEAL_LOG"
  if [ "$(wc -l < "$HEAL_LOG" 2>/dev/null || echo 0)" -gt 1000 ]; then tail -n 500 "$HEAL_LOG" > "$HEAL_LOG.tmp" && mv -f "$HEAL_LOG.tmp" "$HEAL_LOG"; fi; }
heal_install() {   # heal_install [đường dẫn cấu hình]
  local conf=${1:-$(xray_conf_path)}
  [ -f "$SHARE/neko-setup.sh" ] || install_self || return 1
  mkdir -p "$(dirname "$HEAL_CONF")" "$AGENT_STATE" "$UNIT_DIR"
  printf 'HEAL=1\nXCONF=%s\nMAX_RESTART=3\n' "$conf" > "$HEAL_CONF"
  cat > "$UNIT_DIR/neko-heal.service" <<EOF
[Unit]
Description=Neko tu chua: giu API/thong ke cua Xray cho Neko Panel
After=network-online.target $XRAY_SERVICE.service

[Service]
Type=oneshot
Nice=5
ExecStart=/bin/bash $SHARE/neko-setup.sh --heal --auto
EOF
  cat > "$UNIT_DIR/neko-heal.timer" <<EOF
[Unit]
Description=Neko tu chua: kiem tra moi phut

[Timer]
OnBootSec=90
OnUnitActiveSec=60
AccuracySec=10

[Install]
WantedBy=timers.target
EOF
  cat > "$UNIT_DIR/neko-heal.path" <<EOF
[Unit]
Description=Neko tu chua: theo doi cau hinh Xray

[Path]
PathChanged=$conf
Unit=neko-heal.service

[Install]
WantedBy=paths.target
EOF
  chmod 644 "$UNIT_DIR"/neko-heal.service "$UNIT_DIR"/neko-heal.timer "$UNIT_DIR"/neko-heal.path
  systemctl daemon-reload >/dev/null 2>&1 || true
  systemctl enable --now neko-heal.timer neko-heal.path >/dev/null 2>&1 || return 1
  heal_log "bật tự chữa cho $conf"
  return 0
}
heal_uninstall() {
  systemctl disable --now neko-heal.timer neko-heal.path >/dev/null 2>&1 || true
  rm -f "$UNIT_DIR"/neko-heal.service "$UNIT_DIR"/neko-heal.timer "$UNIT_DIR"/neko-heal.path
  systemctl daemon-reload >/dev/null 2>&1 || true
  [ -f "$HEAL_CONF" ] && sed -i 's/^HEAL=.*/HEAL=0/' "$HEAL_CONF"
  [ "${1:-}" = quiet ] || heal_log "tắt tự chữa"
  return 0
}
heal_state_text() {
  local on t
  on=$(heal_get HEAL)
  if [ "$on" != 1 ]; then printf 'đang tắt'; return 0; fi
  t=$(systemctl is-active neko-heal.timer 2>/dev/null || true)
  [ "$t" = active ] || { printf 'đã bật nhưng bộ hẹn giờ không chạy (%s)' "${t:-?}"; return 0; }
  printf 'đang bật'
  if [ -f "$HEAL_STATE" ]; then
    python3 -I -c 'import json,sys,time
d=json.load(open(sys.argv[1]))
if d.get("last"): print(", lần chữa gần nhất %s (%s), %d lần trong 24 giờ" % (time.strftime("%H:%M %d/%m", time.localtime(d["last"])), d.get("why",""), d.get("n24",0)), end="")
else: print(", chưa phải chữa lần nào", end="")' "$HEAL_STATE" 2>/dev/null || true
  fi
}
heal_write_state() {   # heal_write_state <có hành động 0/1> <lý do> <ok 0/1>
  mkdir -p "$AGENT_STATE"
  python3 -I - "$HEAL_STATE" "$1" "$2" "$3" "$AGENT_STATE/heal-events" <<'PY'
import json, os, sys, time
path, acted, why, ok, ev = sys.argv[1], sys.argv[2] == "1", sys.argv[3], sys.argv[4] == "1", sys.argv[5]
now = int(time.time())
try:
    d = json.load(open(path))
except Exception:
    d = {}
evs = []
try:
    evs = [int(x) for x in open(ev).read().split() if int(x) > now - 86400]
except Exception:
    pass
if acted:
    evs.append(now)
    d["last"], d["why"] = now, why[:160]
d.update({"on": 1, "n24": len(evs), "ok": ok, "checked": now})
open(ev, "w").write(" ".join(map(str, evs)))
tmp = path + ".tmp"
json.dump(d, open(tmp, "w"))
os.replace(tmp, path)
PY
}
heal_restart_allowed() {   # tối đa MAX_RESTART lần khởi động lại Xray mỗi giờ
  local f="$AGENT_STATE/heal-restarts" now max n
  now=$(date +%s); max=$(heal_get MAX_RESTART); [[ $max =~ ^[0-9]+$ ]] || max=3
  touch "$f"
  n=$(awk -v t=$((now - 3600)) '$1>t' "$f" | wc -l)
  [ "$n" -lt "$max" ] || return 1
  awk -v t=$((now - 3600)) '$1>t' "$f" > "$f.tmp"; echo "$now" >> "$f.tmp"; mv -f "$f.tmp" "$f"
  return 0
}
do_heal() {   # do_heal auto|now  (khoá tự chữa được nhả ngay khi xong)
  local rc=0
  heal_run "$@" || rc=$?
  exec 9>&-
  return $rc
}
heal_run() {
  local mode=${1:-now} conf acted=0 why="" ok=1 need=0 api down_f n xb
  [ "$(id -u)" = 0 ] || { echo "Cần quyền root"; return 1; }
  if [ "$mode" = auto ] && [ "$(heal_get HEAL)" != 1 ]; then return 0; fi
  mkdir -p "$AGENT_STATE"
  exec 9>"$AGENT_STATE/heal.lock"
  flock -n 9 || return 0
  [ "$mode" != auto ] || ngx_realip_refresh 9>&- || true
  conf=$(heal_get XCONF); [ -n "$conf" ] || conf=$(xray_conf_path)
  if [ ! -f "$conf" ]; then heal_log "không thấy cấu hình $conf"; return 0; fi
  parse_patch < <(run_patch inspect "$conf" "$XLOG_DIR" "$(api_port_pick)" 2>&1)
  if [ -n "$PATCH_ERR" ]; then
    heal_log "bỏ qua: $PATCH_ERR"; heal_write_state 0 "" 0; [ "$mode" = auto ] || echo "  ${C_R}✗${C_0} $PATCH_ERR"; return 0
  fi
  if [ "$PATCH_CHANGED" = 1 ]; then
    why="cấu hình thiếu: $(IFS='; '; echo "${PATCH_CHANGES[*]}")"
    parse_patch < <(run_patch apply "$conf" "$XLOG_DIR" "$(api_port_pick)" neko-heal 2>&1)
    if [ -n "$PATCH_ERR" ] || ! xray_test_file "$conf"; then
      [ -n "$PATCH_BACKUP" ] && cp -p "$PATCH_BACKUP" "$conf"
      heal_log "THẤT BẠI: vá xong nhưng Xray báo lỗi, đã trả lại cấu hình. $(printf '%s' "${XRAY_TEST_OUT:-$PATCH_ERR}" | tail -1 | cut -c1-160)"
      heal_write_state 1 "không vá được cấu hình" 0
      [ "$mode" = auto ] || echo "  ${C_R}✗${C_0} Vá cấu hình thất bại, đã trả lại bản cũ. Xem: $HEAL_LOG"
      return 0
    fi
    fix_log_owner
    heal_log "đã vá cấu hình ($why), sao lưu: $PATCH_BACKUP"
    acted=1; need=1
  fi
  api=${PATCH_API:-127.0.0.1:$API_PORT_DEF}
  down_f="$AGENT_STATE/heal-apidown"
  local xst; xst=$(systemctl is-active "$XRAY_SERVICE" 2>/dev/null || true)
  if [ "$xst" = failed ]; then
    need=1; why=${why:-"Xray bị dừng do lỗi"}
  elif [ "$xst" != active ]; then
    if [ "$need" != 1 ]; then heal_write_state "$acted" "$why" "$ok"; return 0; fi   # admin chủ động dừng Xray: không đụng
  elif ! port_open "${api##*:}"; then
    n=$(( $(cat "$down_f" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$down_f"
    # API đóng 2 lần kiểm tra liên tiếp (hoặc vừa vá cấu hình) mới khởi động lại, tránh đúng lúc Xray đang khởi động
    if [ "$need" = 1 ] || [ "$n" -ge 2 ] || [ "$mode" = now ]; then need=1; why=${why:-"API Xray không mở"}; fi
  else
    rm -f "$down_f"
  fi
  if [ "$need" = 1 ]; then
    if heal_restart_allowed; then
      systemctl restart "$XRAY_SERVICE" >/dev/null 2>&1 9>&- || true   # 9>&-: tiến trình con không giữ khoá tự chữa
      for n in $(seq 1 15); do port_open "${api##*:}" && break; sleep 1; done
      if port_open "${api##*:}"; then heal_log "đã khởi động lại Xray, API mở lại ($why)"; rm -f "$down_f"
      else heal_log "đã khởi động lại Xray nhưng API vẫn chưa mở ($why)"; ok=0; fi
    else
      heal_log "cần khởi động lại Xray ($why) nhưng đã đạt giới hạn $(heal_get MAX_RESTART) lần/giờ, để lần sau"; ok=0
    fi
    acted=1
  fi
  if [ -f "$AGENT_ENV" ] && svc_has neko-agent && [ "$(systemctl is-active neko-agent 2>/dev/null || true)" = failed ]; then
    systemctl restart neko-agent >/dev/null 2>&1 9>&- || true
    heal_log "neko-agent không chạy, đã khởi động lại"; why=${why:-"neko-agent dừng"}; acted=1
  fi
  heal_write_state "$acted" "$why" "$ok"
  if [ "$mode" != auto ]; then
    xb=$(xray_bin)
    if [ "$acted" = 1 ]; then echo "  ${C_G}✔${C_0} Đã chữa: $why"; else echo "  ${C_G}✔${C_0} Không có gì cần chữa: cấu hình đủ, API $api đang mở"; fi
    [ -z "$xb" ] || { "$xb" api statsquery --server="$api" >/dev/null 2>&1 && echo "  ${C_G}✔${C_0} API trả lời statsquery" || echo "  ${C_Y}⚠${C_0} API chưa trả lời statsquery"; }
  fi
  return 0
}
menu_heal() {
  echo "  Tự chữa: $(heal_state_text)"
  hint "Tự chữa kiểm tra mỗi phút và ngay khi tệp cấu hình Xray thay đổi: nếu bị ghi đè mất API/thống kê/access log"
  hint "thì vá lại (có sao lưu .bak-neko-heal-*, chạy xray -test trước), rồi khởi động lại Xray (tối đa 3 lần/giờ)."
  echo
  echo "   1) Bật tự chữa        2) Tắt tự chữa        3) Chữa ngay        4) Xem nhật ký        0) Quay lại"
  menu_ask "  ▸ Chọn: "
  case $MENU_ANS in
    1) if heal_install; then echo "  ${C_G}✔${C_0} Đã bật tự chữa"; else echo "  ${C_R}✗${C_0} Không bật được (systemd?)"; fi ;;
    2) heal_uninstall; echo "  Đã tắt tự chữa" ;;
    3) do_heal now ;;
    4) if [ -f "$HEAL_LOG" ]; then tail -n 30 "$HEAL_LOG" | sed 's/^/  /'; else echo "  Chưa có nhật ký"; fi ;;
    *) ;;
  esac
  return 0
}

# ------------------------------------------------------------------ IP THẬT CỦA THIẾT BỊ QUA CDN (nginx)
# Các cấu hình đi qua Cloudflare/CloudFront có nginx đứng trước Xray. nginx chỉ tin dải IP của 2 CDN này, lấy IP khách
# ở cuối X-Forwarded-For (bỏ qua các IP CDN) rồi chuyển cho Xray. Khách không giả được IP: IP khách tự ghi vào
# X-Forwarded-For nằm TRƯỚC IP mà CDN thêm vào. Tệp cloudflare.conf (tên cũ của v7.4) được include ở đầu site neko-setup.
NGX_REALIP=${NEKO_NGX_REALIP:-/etc/nginx/cloudflare.conf}
NGX_CFRONT=${NEKO_NGX_CFRONT:-/etc/nginx/neko-cloudfront.conf}
ngx_realip_write() {   # ngx_realip_write <thư mục tạm> : tạo realip.conf + cfront.conf trong thư mục đó, in "CF=.. AWS=.."
  local d=$1
  curl -fsS -m 15 https://www.cloudflare.com/ips-v4 > "$d/cf4" 2>/dev/null || true
  curl -fsS -m 15 https://www.cloudflare.com/ips-v6 > "$d/cf6" 2>/dev/null || true
  curl -fsS -m 40 https://ip-ranges.amazonaws.com/ip-ranges.json > "$d/aws.json" 2>/dev/null || true
  printf '%s\n' "$CF_IPS_BUILTIN" > "$d/cfb"
  cat "$NGX_REALIP" "$NGX_CFRONT" > "$d/old" 2>/dev/null || true
  python3 -I - "$d" "$STAMP" "$VERSION" <<'PYEOF'
import ipaddress, json, os, sys
d, stamp, ver = sys.argv[1:4]
def rd(n):
    try:
        with open(os.path.join(d, n), encoding="utf-8", errors="ignore") as f:
            return f.read()
    except OSError:
        return ""
def nets(text):
    out = []
    for w in text.replace(";", " ").split():
        try:
            n = ipaddress.ip_network(w.strip(), strict=False)
        except ValueError:
            continue
        if n.prefixlen and n.is_global:
            out.append(n)
    return out
cf, src_cf = nets(rd("cf4") + "\n" + rd("cf6")), "tải mới"
if len(cf) < 10:
    cf, src_cf = nets(rd("cfb")), "danh sách có sẵn"
aws, src_aws = [], "tải mới"
try:
    j = json.loads(rd("aws.json"))
    s = {"CLOUDFRONT", "CLOUDFRONT_ORIGIN_FACING"}
    aws = [ipaddress.ip_network(p["ip_prefix"]) for p in j.get("prefixes", []) if p.get("service") in s]
    aws += [ipaddress.ip_network(p["ipv6_prefix"]) for p in j.get("ipv6_prefixes", []) if p.get("service") in s]
except Exception:
    aws = []
if len(aws) < 20:   # không tải được: giữ các dải CloudFront đang có trong cấu hình cũ
    cfs = set(cf)
    aws = [n for n in nets(rd("old")) if n not in cfs]
    src_aws = "giữ danh sách cũ" if aws else "không tải được"
v4 = list(ipaddress.collapse_addresses([n for n in set(cf) | set(aws) if n.version == 4]))
v6 = list(ipaddress.collapse_addresses([n for n in set(cf) | set(aws) if n.version == 6]))
head = ["# neko-realip %d: tạo bởi neko-setup v%s lúc %s" % (2 if aws else 1, ver, stamp),
        "# nginx chỉ tin %d dải IP Cloudflare (%s) và %d dải IP CloudFront (%s)." % (len(set(cf)), src_cf, len(set(aws)), src_aws),
        "# IP khách = IP cuối cùng trong X-Forwarded-For sau khi bỏ qua các IP CDN: khách không tự ghi IP giả được."]
lines = ["set_real_ip_from %s;" % n for n in v4 + v6]
with open(os.path.join(d, "realip.conf"), "w", encoding="utf-8") as f:
    f.write("\n".join(head + lines + ["real_ip_header X-Forwarded-For;", "real_ip_recursive on;", ""]))
with open(os.path.join(d, "cfront.conf"), "w", encoding="utf-8") as f:
    f.write("\n".join(head + lines + [""]))
print("CF=%d AWS=%d" % (len(set(cf)), len(set(aws))))
PYEOF
}
ngx_realip_state() {   # ok | partial (thiếu dải CloudFront) | old (chưa sửa) | none (nginx không include tệp này) | nonginx
  have nginx || { echo nonginx; return 0; }
  grep -Rqs "include $NGX_REALIP" /etc/nginx/nginx.conf /etc/nginx/sites-enabled /etc/nginx/conf.d 2>/dev/null || { echo none; return 0; }
  if ! grep -qs '^real_ip_header X-Forwarded-For;' "$NGX_REALIP"; then echo old
  elif grep -qs '^# neko-realip 2' "$NGX_REALIP"; then echo ok
  elif grep -qs '^# neko-realip 1' "$NGX_REALIP"; then echo partial
  else echo old; fi
}
ngx_realip_fix() {   # ngx_realip_fix [quiet] : ghi lại, kiểm tra nginx -t, nạp lại nginx (không làm rớt kết nối)
  local q=${1:-} st d out
  st=$(ngx_realip_state)
  case $st in
    nonginx) [ "$q" = quiet ] || echo "  VPS này không dùng nginx (chỉ có cấu hình đi thẳng tới Xray): IP luôn là IP thật"; return 0 ;;
    none) [ "$q" = quiet ] || echo "  ${C_Y}!${C_0} nginx không do neko-setup tạo (không include $NGX_REALIP): neko-setup không sửa"; return 0 ;;
  esac
  d=$(mktemp -d)
  [ "$q" = quiet ] || echo "  Đang tải danh sách IP của Cloudflare và CloudFront..."
  out=$(ngx_realip_write "$d" 2>/dev/null || true)
  if [ ! -s "$d/realip.conf" ]; then rm -rf "$d"; [ "$q" = quiet ] || echo "  ${C_R}✗${C_0} Không tạo được cấu hình"; return 1; fi
  [ ! -f "$NGX_REALIP" ] || cp -p "$NGX_REALIP" "$d/bak1"
  [ ! -f "$NGX_CFRONT" ] || cp -p "$NGX_CFRONT" "$d/bak2"
  cat "$d/realip.conf" > "$NGX_REALIP"
  cat "$d/cfront.conf" > "$NGX_CFRONT"
  local terr
  if terr=$(nginx -t 2>&1); then
    systemctl reload nginx >/dev/null 2>&1 || nginx -s reload >/dev/null 2>&1 || true
    [ "$q" = quiet ] || echo "  ${C_G}✔${C_0} nginx nhận IP thật của thiết bị qua Cloudflare và CloudFront (${out//AWS=/CloudFront=}, nạp lại nginx, không rớt kết nối)"
    case $out in *"AWS=0"*) [ "$q" = quiet ] || echo "  ${C_Y}!${C_0} Chưa tải được danh sách IP CloudFront: cấu hình CloudFront chưa nhận IP thật, thử lại sau" ;; esac
    rm -rf "$d"; return 0
  fi
  if [ -f "$d/bak1" ]; then cat "$d/bak1" > "$NGX_REALIP"; else rm -f "$NGX_REALIP"; fi
  if [ -f "$d/bak2" ]; then cat "$d/bak2" > "$NGX_CFRONT"; else rm -f "$NGX_CFRONT"; fi
  [ "$q" = quiet ] || { echo "  ${C_R}✗${C_0} nginx không nhận cấu hình mới, đã trả lại như cũ:"; printf '%s\n' "$terr" | grep -v 'syntax is ok' | tail -3 | sed 's/^/      /'; }
  rm -rf "$d"; return 1
}
ngx_realip_refresh() {   # gọi từ tự chữa: làm mới danh sách IP CDN mỗi 14 ngày (thiếu CloudFront: thử lại mỗi giờ)
  case $(ngx_realip_state) in
    ok) [ -n "$(find "$NGX_REALIP" -mtime +14 2>/dev/null)" ] || return 0 ;;
    partial) [ -n "$(find "$NGX_REALIP" -mmin +60 2>/dev/null)" ] || return 0 ;;
    *) return 0 ;;
  esac
  touch "$NGX_REALIP"
  ngx_realip_fix quiet && heal_log "đã làm mới danh sách IP Cloudflare/CloudFront cho nginx" || true
}
do_ipcheck() {   # kiểm tra panel có nhận đúng IP thiết bị không
  local sec=${1:-60} st
  echo "${C_B}1. nginx nhận IP thật qua Cloudflare/CloudFront${C_0}"
  st=$(ngx_realip_state)
  case $st in
    ok) echo "  ${C_G}✔${C_0} Đã bật ($(sed -n 2p "$NGX_REALIP" | sed 's/^# //'))" ;;
    old|partial) if [ "$st" = old ]; then echo "  ${C_R}✗${C_0} Chưa bật: các cấu hình qua CloudFront chỉ cho Xray thấy IP của CloudFront (panel không đếm được)."
         else echo "  ${C_Y}!${C_0} Lần trước chưa tải được danh sách IP CloudFront: cấu hình CloudFront chưa nhận IP thật."; fi
         if [ "$TTY_OK" = 1 ]; then
           menu_ask "  ▸ Sửa ngay? (chỉ nạp lại nginx, khách không bị rớt) Gõ y: "
           case ${MENU_ANS,,} in y|yes) ngx_realip_fix || true ;; esac
         else ngx_realip_fix || true; fi ;;
    none) echo "  ${C_Y}!${C_0} nginx không do neko-setup tạo: tự cấu hình real_ip cho Cloudflare/CloudFront" ;;
    nonginx) echo "  VPS không dùng nginx: các cấu hình đi thẳng tới Xray luôn thấy IP thật" ;;
  esac
  echo
  echo "${C_B}2. Agent${C_0}"
  if [ ! -f "$AGENT_PY" ]; then echo "  ${C_R}✗${C_0} Chưa cài agent (nekomenu > 11)"; return 1; fi
  echo "  Agent $(grep -m1 '^VERSION = ' "$AGENT_PY" | cut -d'"' -f2), dịch vụ: $(systemctl is-active neko-agent 2>/dev/null || true)"
  echo
  echo "${C_B}3. Theo dõi kết nối ${sec} giây${C_0}"
  (
    local k v
    if [ -f "$AGENT_ENV" ]; then   # tệp kiểu systemd (giá trị có thể có dấu cách): đọc từng dòng, không source
      while IFS='=' read -r k v; do
        [[ $k =~ ^[A-Z_][A-Z0-9_]*$ ]] && export "$k=$v"
      done < "$AGENT_ENV"
    fi
    LINKS_TSV=$LINKS_TSV python3 "$AGENT_PY" --diag "$sec"
  ) || true
}

# ------------------------------------------------------------------ TỐI ƯU MẠNG THEO VỊ TRÍ + 4 NÚT BẬT/TẮT
# Mọi hồ sơ đều tối ưu cho KHÁCH Ở VIỆT NAM; hồ sơ khác nhau ở khoảng cách (RTT) từ VPS về Việt Nam.
# Nền (luôn có khi đã tối ưu): BBR + fq, bộ đệm theo hồ sơ, chịu tải nhiều kết nối.
# 4 nút bật/tắt riêng, có hiệu lực ngay, không khởi động lại Xray. Tắt = trả đúng giá trị mặc định của Linux.
#   PING   giảm ping      : bớt trễ do hàng đợi và CPU bận trên VPS
#   LAG    giảm lag/giật  : gói nhỏ của game/gọi video đi ngay, mất gói thì gửi lại nhanh, Xray được ưu tiên CPU
#   FAST   phản hồi nhanh : mở trang/app nhanh (kết nối không "nguội", lượt gửi đầu lớn hơn)
#   STABLE chống ngắt     : giữ kết nối rảnh, tránh treo do MTU, Xray không bị hệ thống tắt khi hết RAM
NET_FEATS="PING LAG FAST STABLE"
SWAPFILE=${NEKO_SWAPFILE:-/swapfile-neko}
FSTAB=${NEKO_FSTAB:-/etc/fstab}
SWAP_SYSCTL=${NEKO_SWAP_SYSCTL:-/etc/sysctl.d/98-neko-swap.conf}
# điểm đo: máy chủ DNS của nhà mạng Việt Nam (trả lời ping ổn định)
NET_TARGETS="Viettel|203.113.131.3 Viettel-2|203.113.188.1 VNPT/Vinaphone|203.162.4.191 FPT|210.245.24.20"
# giá trị mặc định của Linux cho các khoá mà 4 nút điều khiển (dùng khi tắt)
NET_DEF_PING="net.ipv4.tcp_notsent_lowat=4294967295 net.core.netdev_budget=300 net.core.rps_sock_flow_entries=0"
NET_DEF_LAG="net.ipv4.tcp_autocorking=1 net.ipv4.tcp_thin_linear_timeouts=0 net.ipv4.udp_rmem_min=4096 net.ipv4.udp_wmem_min=4096"
NET_DEF_FAST="net.ipv4.tcp_slow_start_after_idle=1 net.ipv4.tcp_no_metrics_save=0"
NET_DEF_STABLE="net.ipv4.tcp_keepalive_time=7200 net.ipv4.tcp_keepalive_intvl=75 net.ipv4.tcp_keepalive_probes=9 net.ipv4.tcp_mtu_probing=0 net.ipv4.tcp_retries2=15 net.ipv4.tcp_orphan_retries=0"

net_get() { [ -f "$NET_CONF" ] && grep -m1 "^$1=" "$NET_CONF" | cut -d= -f2- | tr -d '"' || true; }
net_profile_label() {
  case $1 in
    vn)   printf 'VPS tại Việt Nam (khách cùng nước, trễ ~5-30ms)' ;;
    asia) printf 'VPS gần Việt Nam: Singapore/Hồng Kông/Thái Lan/Malaysia/Đài Loan... (trễ ~20-60ms)' ;;
    east) printf 'VPS Nhật/Hàn/Trung Quốc (trễ ~50-110ms)' ;;
    far)  printf 'VPS xa: Mỹ/Châu Âu/Úc (trễ trên 150ms)' ;;
    *)    printf 'chưa đặt' ;;
  esac
}
net_profile_short() { case $1 in vn) printf 'Việt Nam' ;; asia) printf 'gần VN' ;; east) printf 'Nhật/Hàn/TQ' ;; far) printf 'xa' ;; *) printf '?' ;; esac; }
net_feat_label() {
  case $1 in
    PING)   printf 'Giảm ping' ;;
    LAG)    printf 'Giảm lag, giật (game, gọi video)' ;;
    FAST)   printf 'Phản hồi nhanh (mở trang, mở app)' ;;
    STABLE) printf 'Chống ngắt, giữ kết nối lâu' ;;
    SWAP)   printf 'Swap chống sập khi hết RAM' ;;
  esac
}
net_feat_key() {   # tên gõ tay → PING/LAG/FAST/STABLE/SWAP
  case ${1,,} in
    ping|giam-ping) echo PING ;;
    lag|giat|game|giam-lag) echo LAG ;;
    fast|nhanh|phan-hoi-nhanh) echo FAST ;;
    stable|chong-ngat|keepalive|giu-ket-noi) echo STABLE ;;
    swap) echo SWAP ;;
    *) return 1 ;;
  esac
}
# trạng thái 4 nút (T_PING...). Chưa từng đặt: theo tham số (mặc định bật). Bản v8.0 lưu GAME: LAG theo GAME.
net_load_toggles() {
  local k v d=${1:-1}
  for k in $NET_FEATS; do
    v=$(net_get "$k")
    if [ -z "$v" ] && [ "$k" = LAG ]; then v=$(net_get GAME); fi
    if [ -z "$v" ] && [ -f "$NET_CONF" ]; then v=1; fi
    [[ $v =~ ^[01]$ ]] || v=$d
    printf -v "T_$k" '%s' "$v"
  done
}
net_onoff() { if [ "$1" = 1 ]; then printf '%s' "${C_G}✔ BẬT${C_0}"; else printf '%s' "${C_D}✗ TẮT${C_0}"; fi; }

net_country() {
  local c
  c=$(curl -fsS -m 6 https://ipinfo.io/country 2>/dev/null | tr -dc 'A-Z' | head -c 2 || true)
  [ ${#c} = 2 ] || c=$(curl -fsS -m 6 'http://ip-api.com/line/?fields=countryCode' 2>/dev/null | tr -dc 'A-Z' | head -c 2 || true)
  [ ${#c} = 2 ] || c=$(curl -fsS -m 6 https://ifconfig.co/country-iso 2>/dev/null | tr -dc 'A-Z' | head -c 2 || true)
  printf '%s' "$c"
}
# độ trễ thấp nhất (ms) tới máy chủ DNS của nhà mạng Việt Nam; rỗng nếu không đo được
net_rtt_vn() {
  have ping || return 0
  local t best="" r
  for t in $NET_TARGETS; do
    r=$(ping -n -c 3 -i 0.3 -W 1 "${t#*|}" 2>/dev/null | awk -F'/' '/^(rtt|round-trip)/{print int($4+0.5)}' || true)
    [[ $r =~ ^[0-9]+$ ]] || continue
    if [ -z "$best" ] || [ "$r" -lt "$best" ]; then best=$r; fi
  done
  printf '%s' "$best"
}
net_profile_of() {   # net_profile_of <mã nước> <rtt ms>
  local c=$1 r=${2:-}
  case $c in
    VN) echo vn; return ;;
    SG|HK|MO|TH|MY|TW|PH|ID|KH|LA|MM|BN) echo asia; return ;;
    JP|KR|CN) echo east; return ;;
  esac
  if [[ $r =~ ^[0-9]+$ ]]; then
    if [ "$r" -lt 15 ]; then echo vn; elif [ "$r" -lt 70 ]; then echo asia; elif [ "$r" -lt 130 ]; then echo east; else echo far; fi
    return
  fi
  if [ -n "$c" ]; then echo far; else echo asia; fi
}
net_ram_mb() { awk '/MemTotal/{print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 1024; }
net_params() {   # net_params <hồ sơ> : NB (bộ đệm tối đa), NCWND (0 = mặc định), NLOWAT (rỗng = mặc định)
  local p=$1 ram; ram=$(net_ram_mb)
  case $p in
    vn)   NB=16; NCWND=16 ;;
    asia) NB=32; NCWND=20 ;;
    *)    NB=64; NCWND=32 ;;
  esac
  if [ "$ram" -lt 1500 ]; then NB=$((NB / 2)); fi
  if [ "$ram" -ge 7500 ] && [ "$NB" -lt 128 ]; then NB=$((NB * 2)); fi
  NB=$((NB * 1024 * 1024))
  [ "${T_FAST:-1}" = 1 ] || NCWND=0
  if [ "${T_LAG:-1}" = 1 ]; then NLOWAT=8192
  elif [ "${T_PING:-1}" = 1 ]; then NLOWAT=16384
  else NLOWAT=""; fi
}
net_xray_dns() {   # máy chủ DNS cho Xray theo hồ sơ (JSON)
  case ${1:-$(net_get PROFILE)} in
    # nhà mạng VN chặn/sửa kết quả DNS ở máy chủ DNS của họ: VPS tại VN hỏi DNS qua HTTPS (DoH) cho chắc
    vn) printf '["https+local://1.1.1.1/dns-query", "https+local://8.8.8.8/dns-query", "localhost"]' ;;
    *)  printf '["1.1.1.1", "8.8.8.8", "localhost"]' ;;
  esac
}
net_iface() { ip -4 route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}' || true; }
net_rps_candidate() {   # card mạng chỉ có 1 hàng nhận + VPS nhiều nhân: nên chia việc cho nhiều nhân
  local ifc q; ifc=$(net_iface)
  [ -n "$ifc" ] && [ "$(nproc 2>/dev/null || echo 1)" -gt 1 ] || return 1
  q=$(find "/sys/class/net/$ifc/queues" -maxdepth 1 -name 'rx-*' 2>/dev/null | wc -l)
  [ "$q" = 1 ]
}
net_write_sysctl() {   # net_write_sysctl <hồ sơ> — dùng T_* và kết quả net_params
  local p=$1 rps=0 g k reset=""
  net_params "$p"
  if [ "$T_PING" = 1 ] && net_rps_candidate; then rps=1; fi
  mkdir -p "$(dirname "$SYSCTL_FILE")"
  {
    echo "# neko-setup v$VERSION, $STAMP: hồ sơ \"$p\" (khách ở Việt Nam). Bật/tắt từng mục: nekomenu > 13"
    echo "# giảm ping=$T_PING  giảm lag=$T_LAG  phản hồi nhanh=$T_FAST  chống ngắt=$T_STABLE"
    cat << SYSEOF

# ===== NỀN: luôn bật khi đã tối ưu =====
# BBR + fq: đẩy dữ liệu đều (pacing), không làm đầy hàng đợi khi mạng 4G/5G chập chờn
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
# bộ đệm theo khoảng cách tới Việt Nam (gấp đôi băng thông x độ trễ), giới hạn theo RAM
net.core.rmem_max = $NB
net.core.wmem_max = $NB
net.ipv4.tcp_rmem = 4096 131072 $NB
net.ipv4.tcp_wmem = 4096 65536 $NB
# chịu được nhiều khách cùng lúc giờ cao điểm (20h-23h): không từ chối kết nối mới
net.ipv4.tcp_rfc1337 = 1
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_synack_retries = 3
net.core.somaxconn = 65535
net.core.netdev_max_backlog = 16384
net.ipv4.tcp_max_syn_backlog = 16384
net.ipv4.ip_local_port_range = 10240 65535
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_max_tw_buckets = 262144
fs.file-max = 2097152
fs.nr_open = 2097152
net.netfilter.nf_conntrack_max = 262144
net.netfilter.nf_conntrack_tcp_timeout_established = 7200
net.netfilter.nf_conntrack_tcp_timeout_time_wait = 30
net.netfilter.nf_conntrack_tcp_timeout_fin_wait = 30
net.netfilter.nf_conntrack_udp_timeout_stream = 180
SYSEOF
    if [ -n "$NLOWAT" ]; then
      echo
      echo "# giữ ít dữ liệu chờ gửi trong socket: gói của game/web không phải xếp sau cả khối tải về"
      echo "net.ipv4.tcp_notsent_lowat = $NLOWAT"
    fi
    if [ "$T_PING" = 1 ]; then
      echo
      echo "# ===== 1. GIẢM PING: xử lý nhiều gói hơn mỗi lượt, không để gói nằm chờ trên VPS ====="
      echo "net.core.netdev_budget = 600"
      [ "$rps" = 0 ] || echo "net.core.rps_sock_flow_entries = 32768"
    fi
    if [ "$T_LAG" = 1 ]; then
      echo
      echo "# ===== 2. GIẢM LAG: gói nhỏ đi ngay; luồng ít gói (game) mất gói thì gửi lại nhanh, không chờ lâu dần ====="
      echo "net.ipv4.tcp_autocorking = 0"
      echo "net.ipv4.tcp_thin_linear_timeouts = 1"
      echo "net.ipv4.udp_rmem_min = 16384"
      echo "net.ipv4.udp_wmem_min = 16384"
    fi
    if [ "$T_FAST" = 1 ]; then
      echo
      echo "# ===== 3. PHẢN HỒI NHANH: kết nối rảnh không bị hạ tốc; không nhớ tốc độ xấu của lần trước (4G đổi trạm liên tục) ====="
      echo "net.ipv4.tcp_slow_start_after_idle = 0"
      echo "net.ipv4.tcp_no_metrics_save = 1"
    fi
    if [ "$T_STABLE" = 1 ]; then
      echo
      echo "# ===== 4. CHỐNG NGẮT: giữ kết nối rảnh qua NAT nhà mạng; tự dò MTU khi gói lớn bị nuốt (4G hay gặp); dọn kết nối chết ~100 giây ====="
      echo "net.ipv4.tcp_keepalive_time = 120"
      echo "net.ipv4.tcp_keepalive_intvl = 30"
      echo "net.ipv4.tcp_keepalive_probes = 5"
      echo "net.ipv4.tcp_mtu_probing = 1"
      echo "net.ipv4.tcp_base_mss = 1024"
      echo "net.ipv4.tcp_retries2 = 8"
      echo "net.ipv4.tcp_orphan_retries = 2"
    fi
  } > "$SYSCTL_FILE"
  mkdir -p /etc/modules-load.d /etc/modprobe.d
  printf 'tcp_bbr\nnf_conntrack\n' > /etc/modules-load.d/neko.conf
  echo "options nf_conntrack hashsize=65536" > /etc/modprobe.d/neko-conntrack.conf
  modprobe tcp_bbr 2>/dev/null || true
  modprobe nf_conntrack 2>/dev/null || true
  [ -w /sys/module/nf_conntrack/parameters/hashsize ] && { echo 65536 > /sys/module/nf_conntrack/parameters/hashsize; } 2>/dev/null || true
  # mục đang tắt: trả giá trị mặc định ngay (không cần khởi động lại VPS); tệp sysctl khác của bạn vẫn được áp dụng lại sau đó
  [ -n "$NLOWAT" ] || reset+=" net.ipv4.tcp_notsent_lowat=4294967295"
  [ "$T_PING" = 1 ] || reset+=" net.core.netdev_budget=300"
  [ "$rps" = 1 ] || reset+=" net.core.rps_sock_flow_entries=0"
  for g in LAG FAST STABLE; do
    k=T_$g; [ "${!k}" = 1 ] || { k=NET_DEF_$g; reset+=" ${!k}"; }
  done
  for k in $reset; do sysctl -qw "$k" >/dev/null 2>&1 || true; done
  sysctl -e --system >/dev/null 2>&1 || true
  NET_EXPECT="net.ipv4.tcp_congestion_control:bbr net.core.default_qdisc:fq net.core.rmem_max:$NB net.core.somaxconn:65535"
  [ -z "$NLOWAT" ] || NET_EXPECT+=" net.ipv4.tcp_notsent_lowat:$NLOWAT"
  [ "$T_PING" = 1 ] && NET_EXPECT+=" net.core.netdev_budget:600"
  [ "$T_LAG" = 1 ] && NET_EXPECT+=" net.ipv4.tcp_autocorking:0 net.ipv4.tcp_thin_linear_timeouts:1"
  [ "$T_FAST" = 1 ] && NET_EXPECT+=" net.ipv4.tcp_slow_start_after_idle:0"
  [ "$T_STABLE" = 1 ] && NET_EXPECT+=" net.ipv4.tcp_keepalive_time:120 net.ipv4.tcp_mtu_probing:1 net.ipv4.tcp_retries2:8"
  NET_RPS=$rps
  return 0
}
# những thứ sysctl không làm được: qdisc fq cho card mạng ngay, initcwnd cho tuyến mặc định,
# RPS chia việc nhận gói cho nhiều nhân CPU. Chạy lại mỗi lần VPS khởi động (neko-net.service).
net_runtime() {
  local ifc cwnd rps qd line base cpus mask f
  ifc=$(net_iface); [ -n "$ifc" ] || return 0
  cwnd=$(net_get INITCWND); rps=$(net_get RPS)
  if have tc; then
    qd=$(tc qdisc show dev "$ifc" root 2>/dev/null | head -1 || true)
    case "$qd" in
      *"qdisc fq "*) ;;
      *"qdisc mq "*) grep -q 'qdisc fq ' <<< "$(tc qdisc show dev "$ifc" 2>/dev/null)" || tc qdisc del dev "$ifc" root 2>/dev/null || true ;;
      *) tc qdisc replace dev "$ifc" root fq 2>/dev/null || true ;;
    esac
  fi
  line=$(grep -m1 " dev $ifc " <<< "$(ip -4 route show default 2>/dev/null)" || true)
  if [ -n "$line" ]; then
    base=$(printf '%s' "$line" | sed -E 's/ initcwnd [0-9]+//; s/ initrwnd [0-9]+//')
    if [[ $cwnd =~ ^[0-9]+$ ]] && [ "$cwnd" -gt 10 ]; then
      # shellcheck disable=SC2086
      ip route change $base initcwnd "$cwnd" initrwnd "$cwnd" 2>/dev/null || true
    elif [ "$base" != "$line" ]; then
      # shellcheck disable=SC2086
      ip route change $base 2>/dev/null || true
    fi
  fi
  cpus=$(nproc 2>/dev/null || echo 1)
  for f in /sys/class/net/"$ifc"/queues/rx-*/rps_cpus; do
    [ -w "$f" ] || continue
    if [ "$rps" = 1 ] && [ "$cpus" -gt 1 ]; then
      mask=$(printf '%x' $(( (1 << (cpus > 31 ? 31 : cpus)) - 1 )))
      echo "$mask" > "$f" 2>/dev/null || true
      echo 4096 > "${f%rps_cpus}rps_flow_cnt" 2>/dev/null || true
    elif [ "${NET_RPS_RESET:-0}" = 1 ]; then
      echo 0 > "$f" 2>/dev/null || true
      echo 0 > "${f%rps_cpus}rps_flow_cnt" 2>/dev/null || true
    fi
  done
  return 0
}
# ---- ưu tiên CPU (LAG) và chống bị tắt khi hết RAM (STABLE) cho Xray/nginx: có hiệu lực ngay + giữ sau khi khởi động lại
net_pids_of() {   # MainPID của dịch vụ + tiến trình con (worker nginx)
  local m
  m=$(systemctl show -p MainPID --value "$1" 2>/dev/null || true)
  [[ $m =~ ^[1-9][0-9]*$ ]] || return 0
  echo "$m"; pgrep -P "$m" 2>/dev/null || true
}
net_proc_tune() {   # net_proc_tune <nice|-> <oom_score_adj|-> <pid>...
  [ $# -gt 2 ] || return 0
  python3 -I - "$@" <<'PYEOF' 2>/dev/null || true
import os, sys
nice, oom = sys.argv[1], sys.argv[2]
for pid in sys.argv[3:]:
    try:
        tids = os.listdir("/proc/%s/task" % pid)
    except OSError:
        continue
    if nice != "-":
        for t in tids:
            try:
                os.setpriority(os.PRIO_PROCESS, int(t), int(nice))
            except OSError:
                pass
    if oom != "-":
        try:
            with open("/proc/%s/oom_score_adj" % pid, "w") as f:
                f.write(oom)
        except OSError:
            pass
PYEOF
}
net_dropin() {   # net_dropin <dịch vụ> <tên> <nội dung|rỗng = xoá> : trả 0 nếu có thay đổi
  local d="$UNIT_DIR/$1.service.d" f
  f="$d/$2.conf"
  if [ -n "$3" ]; then
    [ "$(cat "$f" 2>/dev/null || true)" = "$3" ] && return 1
    mkdir -p "$d"; printf '%s\n' "$3" > "$f"; chmod 644 "$f"; return 0
  fi
  [ -f "$f" ] || return 1
  rm -f "$f"; rmdir "$d" 2>/dev/null || true
  return 0
}
net_procs() {
  local ch=0 xs=$XRAY_SERVICE ng="" pids
  if have nginx && systemctl cat nginx.service >/dev/null 2>&1; then ng=nginx; fi
  if [ "$T_LAG" = 1 ]; then
    if net_dropin "$xs" neko-lag "$(printf '[Service]\nNice=-5')"; then ch=1; fi
    if [ -n "$ng" ] && net_dropin nginx neko-lag "$(printf '[Service]\nNice=-5')"; then ch=1; fi
    pids="$(net_pids_of "$xs") $( [ -z "$ng" ] || net_pids_of nginx)"
    # shellcheck disable=SC2086
    net_proc_tune -5 - $pids
  else
    # shellcheck disable=SC2046
    if net_dropin "$xs" neko-lag ""; then ch=1; net_proc_tune 0 - $(net_pids_of "$xs"); fi
    # shellcheck disable=SC2046
    if [ -n "$ng" ] && net_dropin nginx neko-lag ""; then ch=1; net_proc_tune 0 - $(net_pids_of nginx); fi
  fi
  if [ "$T_STABLE" = 1 ]; then
    if net_dropin "$xs" neko-stable "$(printf '[Service]\nOOMScoreAdjust=-900\nRestart=always\nRestartSec=3\nLimitNOFILE=1048576')"; then ch=1; fi
    if [ -n "$ng" ] && net_dropin nginx neko-stable "$(printf '[Service]\nOOMScoreAdjust=-500')"; then ch=1; fi
    # shellcheck disable=SC2046
    net_proc_tune - -900 $(net_pids_of "$xs")
    # shellcheck disable=SC2046
    [ -z "$ng" ] || net_proc_tune - -500 $(net_pids_of nginx)
  else
    # shellcheck disable=SC2046
    if net_dropin "$xs" neko-stable ""; then ch=1; net_proc_tune - 0 $(net_pids_of "$xs"); fi
    # shellcheck disable=SC2046
    if [ -n "$ng" ] && net_dropin nginx neko-stable ""; then ch=1; net_proc_tune - 0 $(net_pids_of nginx); fi
  fi
  [ "$ch" = 0 ] || systemctl daemon-reload >/dev/null 2>&1 || true
  return 0
}
# ---- giữ kết nối trong cấu hình Xray: connIdle (kết nối rảnh) và nhịp WebSocket (giữ kết nối qua Cloudflare/CloudFront)
net_xray_ka() {   # net_xray_ka inspect|apply <cấu hình> : in IDLE=, WS=, WSHB=, CHANGED=
  python3 -I - "$1" "$2" <<'PYEOF'
import json, sys
mode, path = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding="utf-8") as f:
        cfg = json.load(f)
except Exception as e:
    print("ERR=%s" % type(e).__name__)
    sys.exit(0)
changed = 0
pol = cfg.get("policy") if isinstance(cfg.get("policy"), dict) else {}
lv = (pol.get("levels") or {}).get("0") if isinstance(pol.get("levels"), dict) else None
idle = lv.get("connIdle") if isinstance(lv, dict) else None
ws = [i for i in (cfg.get("inbounds") or []) if isinstance(i, dict)
      and ((i.get("streamSettings") or {}).get("network") in ("ws", "websocket"))]
def hb(i):
    try:
        return int(((i.get("streamSettings") or {}).get("wsSettings") or {}).get("heartbeatPeriod") or 0)
    except (TypeError, ValueError):
        return 0
if mode == "apply":
    if not isinstance(idle, int) or idle < 600:
        cfg.setdefault("policy", {}).setdefault("levels", {}).setdefault("0", {})["connIdle"] = 1800
        idle = 1800; changed = 1
    for i in ws:
        if hb(i) <= 0:
            ss = i["streamSettings"]
            if not isinstance(ss.get("wsSettings"), dict):
                ss["wsSettings"] = {}
            ss["wsSettings"]["heartbeatPeriod"] = 30
            changed = 1
    if changed:
        with open(path + ".neko-ka.json", "w", encoding="utf-8") as f:
            json.dump(cfg, f, ensure_ascii=False, indent=2)
            f.write("\n")
print("IDLE=%s" % (idle if isinstance(idle, int) else ""))
print("WS=%d" % len(ws))
print("WSHB=%d" % sum(1 for i in ws if hb(i) > 0))
print("CHANGED=%d" % changed)
PYEOF
}
net_ka_ok() {   # 0 nếu cấu hình Xray đã giữ kết nối tốt (connIdle >= 600, mọi WS có nhịp)
  local conf out idle ws whb
  conf=$(xray_conf_path); [ -f "$conf" ] || return 0
  out=$(net_xray_ka inspect "$conf" 2>/dev/null || true)
  [[ $out != *ERR=* ]] || return 0   # không đọc được (JSON có chú thích...): không nhắc
  idle=$(sed -n 's/^IDLE=//p' <<< "$out"); ws=$(sed -n 's/^WS=//p' <<< "$out"); whb=$(sed -n 's/^WSHB=//p' <<< "$out")
  [[ $idle =~ ^[0-9]+$ ]] && [ "$idle" -ge 600 ] && [ "${ws:-0}" = "${whb:-0}" ]
}
net_ka_fix() {   # thêm connIdle 1800 + nhịp WS 30 giây vào cấu hình Xray, kiểm tra rồi khởi động lại Xray
  local conf out
  conf=$(xray_conf_path)
  [ -f "$conf" ] || { echo "  Không tìm thấy cấu hình Xray"; return 1; }
  xray_conf_is_dir && { echo "  Xray dùng nhiều tệp cấu hình (-confdir): sửa tay"; return 1; }
  out=$(net_xray_ka apply "$conf")
  [[ $out != *ERR=* ]] || { echo "  Không đọc được $conf (không phải JSON thuần): sửa tay"; return 1; }
  [ "$(sed -n 's/^CHANGED=//p' <<< "$out")" = 1 ] || { rm -f "$conf.neko-ka.json"; echo "  Cấu hình Xray đã có sẵn, không cần sửa"; return 0; }
  if ! xray_test_file "$conf.neko-ka.json"; then
    rm -f "$conf.neko-ka.json"; echo "  ${C_R}✗${C_0} Xray không nhận cấu hình mới, giữ nguyên cấu hình cũ"; return 1
  fi
  cp -p "$conf" "$conf.bak-neko-net-$STAMP"
  cat "$conf.neko-ka.json" > "$conf"; rm -f "$conf.neko-ka.json"
  systemctl restart "$XRAY_SERVICE" 9>&- || true
  sleep 1
  if [ "$(systemctl is-active "$XRAY_SERVICE" 2>/dev/null || true)" = active ]; then
    echo "  ${C_G}✔${C_0} Đã thêm giữ kết nối vào Xray (sao lưu: $conf.bak-neko-net-$STAMP)"
  else
    cp -p "$conf.bak-neko-net-$STAMP" "$conf"; systemctl restart "$XRAY_SERVICE" 9>&- || true
    echo "  ${C_R}✗${C_0} Xray không chạy với cấu hình mới: đã trả lại cấu hình cũ"; return 1
  fi
}
# ---- v8.3: routing "AsIs" không chặn được tên miền trỏ về IP nội bộ (127.0.0.1, 10.x...): đổi sang IPIfNonMatch
net_route_py() {   # in OK | CHANGED | ERR ; CHANGED thì ghi cấu hình mới vào <cấu hình>.neko-rt.json
  python3 -I - "$1" <<'PYEOF'
import json, sys
path = sys.argv[1]
try:
    with open(path, encoding="utf-8") as f:
        cfg = json.load(f)
except Exception:
    print("ERR"); sys.exit(0)
rt = cfg.get("routing")
if not isinstance(rt, dict) or rt.get("domainStrategy", "AsIs") != "AsIs":
    print("OK"); sys.exit(0)
rules = rt.get("rules") if isinstance(rt.get("rules"), list) else []
blk = any(isinstance(r, dict) and r.get("outboundTag") == "block" and "geoip:private" in (r.get("ip") or []) for r in rules)
if not blk:
    print("OK"); sys.exit(0)
rt["domainStrategy"] = "IPIfNonMatch"
with open(path + ".neko-rt.json", "w", encoding="utf-8") as f:
    json.dump(cfg, f, ensure_ascii=False, indent=2)
    f.write("\n")
print("CHANGED")
PYEOF
}
net_route_fix() {   # sửa cấu hình Xray đã cài: kiểm tra, sao lưu, khởi động lại, lỗi thì trả lại bản cũ
  local conf out
  conf=$(xray_conf_path); [ -f "$conf" ] || return 0
  xray_conf_is_dir && return 0
  out=$(net_route_py "$conf")
  [ "$out" = CHANGED ] || { rm -f "$conf.neko-rt.json"; return 0; }
  if ! xray_test_file "$conf.neko-rt.json"; then
    rm -f "$conf.neko-rt.json"; echo "  ${C_Y}⚠${C_0} Xray không nhận cấu hình routing mới, giữ nguyên cấu hình cũ"; return 1
  fi
  cp -p "$conf" "$conf.bak-neko-rt-$STAMP"
  cat "$conf.neko-rt.json" > "$conf"; rm -f "$conf.neko-rt.json"
  systemctl restart "$XRAY_SERVICE" 9>&- || true
  sleep 1
  if [ "$(systemctl is-active "$XRAY_SERVICE" 2>/dev/null || true)" = active ]; then
    echo "  ${C_G}✔${C_0} Đã chặn tên miền trỏ về IP nội bộ (routing IPIfNonMatch, sao lưu: $conf.bak-neko-rt-$STAMP)"
  else
    cp -p "$conf.bak-neko-rt-$STAMP" "$conf"; systemctl restart "$XRAY_SERVICE" 9>&- || true
    echo "  ${C_R}✗${C_0} Xray không chạy với routing mới: đã trả lại cấu hình cũ"; return 1
  fi
}
# ---- swap: VPS ít RAM hết bộ nhớ thì hệ thống tắt Xray (khách rớt hết). Swap làm chỗ dự phòng.
net_swap_state() {   # "neko <MB>" | "other <MB>" | "none"
  local t
  if grep -q "^$SWAPFILE " /proc/swaps 2>/dev/null; then
    echo "neko $(awk -v f="$SWAPFILE" '$1==f{print int($3/1024)}' /proc/swaps)"; return 0
  fi
  t=$(awk 'NR>1{s+=$3} END{print int(s/1024)}' /proc/swaps 2>/dev/null || echo 0)
  if [ "${t:-0}" -gt 0 ]; then echo "other $t"; else echo none; fi
}
net_swap_hint() {   # "<trạng thái>  Swap chống sập khi hết RAM <ghi chú>"
  local st ram l="Swap chống sập khi hết RAM"; st=$(net_swap_state); ram=$(net_ram_mb)
  case $st in
    neko*)  printf '%s  %s (%s MB)' "$(net_onoff 1)" "$l" "${st#neko }" ;;
    other*) printf '%s  %s %s' "${C_G}✔ CÓ  ${C_0}" "$l" "${C_D}(VPS có sẵn ${st#other } MB)${C_0}" ;;
    *) if [ "$ram" -lt 2000 ]; then printf '%s  %s %s' "$(net_onoff 0)" "$l" "${C_Y}(nên bật: RAM ${ram} MB)${C_0}"
       else printf '%s  %s %s' "$(net_onoff 0)" "$l" "${C_D}(RAM ${ram} MB, không cần)${C_0}"; fi ;;
  esac
}
net_swap_on() {
  local st ram size free
  st=$(net_swap_state)
  case $st in
    neko*)  echo "  Swap đang bật (${st#neko } MB)"; return 0 ;;
    other*) echo "  VPS đã có swap ${st#other } MB (không do neko tạo): giữ nguyên"; return 0 ;;
  esac
  ram=$(net_ram_mb); size=$ram
  [ "$size" -ge 1024 ] || size=1024
  [ "$size" -le 2048 ] || size=2048
  free=$(df -Pm "$(dirname "$SWAPFILE")" 2>/dev/null | awk 'NR==2{print $4}')
  if [ "${free:-0}" -lt $((size + 2048)) ]; then
    echo "  ${C_R}✗${C_0} Ổ đĩa còn ${free:-?} MB trống, cần ít nhất $((size + 2048)) MB để tạo swap $size MB"; return 1
  fi
  echo "  Đang tạo swap $size MB..."
  local ok=0
  if fallocate -l "${size}M" "$SWAPFILE" 2>/dev/null; then
    chmod 600 "$SWAPFILE"
    if mkswap "$SWAPFILE" >/dev/null 2>&1 && swapon "$SWAPFILE" 2>/dev/null; then ok=1; fi
  fi
  if [ "$ok" = 0 ]; then
    rm -f "$SWAPFILE"
    if dd if=/dev/zero of="$SWAPFILE" bs=1M count="$size" status=none 2>/dev/null; then
      chmod 600 "$SWAPFILE"
      if mkswap "$SWAPFILE" >/dev/null 2>&1 && swapon "$SWAPFILE" 2>/dev/null; then ok=1; fi
    fi
  fi
  if [ "$ok" = 0 ]; then
    rm -f "$SWAPFILE"
    echo "  ${C_R}✗${C_0} VPS không cho tạo swap (thường gặp ở VPS dạng container OpenVZ/LXC)"; return 1
  fi
  grep -q "^$SWAPFILE " "$FSTAB" 2>/dev/null || echo "$SWAPFILE none swap sw 0 0" >> "$FSTAB"
  printf '# neko-setup: chỉ dùng swap khi gần hết RAM\nvm.swappiness = 10\n' > "$SWAP_SYSCTL"
  sysctl -qw vm.swappiness=10 >/dev/null 2>&1 || true
  echo "  ${C_G}✔${C_0} Đã bật swap $size MB (chỉ dùng khi gần hết RAM, giữ sau khi khởi động lại)"
}
net_swap_off() {
  local st used avail
  st=$(net_swap_state)
  case $st in neko*) ;; *) echo "  Không có swap do neko tạo"; return 0 ;; esac
  used=$(awk -v f="$SWAPFILE" '$1==f{print int($4/1024)}' /proc/swaps)
  avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
  if [ "${used:-0}" -gt 0 ] && [ "${avail:-0}" -lt $((used + 200)) ]; then
    echo "  ${C_R}✗${C_0} Swap đang chứa ${used} MB mà RAM trống chỉ còn ${avail} MB: tắt lúc này có thể làm Xray bị tắt. Để lúc vắng khách."; return 1
  fi
  swapoff "$SWAPFILE" 2>/dev/null || { echo "  ${C_R}✗${C_0} Không tắt được swap"; return 1; }
  sed -i "\|^$SWAPFILE |d" "$FSTAB" 2>/dev/null || true
  rm -f "$SWAPFILE" "$SWAP_SYSCTL"
  sysctl -qw vm.swappiness=60 >/dev/null 2>&1 || true
  sysctl -e --system >/dev/null 2>&1 || true
  echo "  Đã tắt và xoá swap của neko"
}

net_service_install() {
  [ -f "$SHARE/neko-setup.sh" ] || install_self || return 0
  cat > "$UNIT_DIR/neko-net.service" <<EOF
[Unit]
Description=Neko: ap dung toi uu mang (qdisc fq, initcwnd, RPS) sau khi khoi dong
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/bin/bash $SHARE/neko-setup.sh --net-boot

[Install]
WantedBy=multi-user.target
EOF
  chmod 644 "$UNIT_DIR/neko-net.service"
  systemctl daemon-reload >/dev/null 2>&1 || true
  systemctl enable neko-net.service >/dev/null 2>&1 || true
}
net_apply() {   # net_apply <hồ sơ> <mã nước> <rtt> [hồ sơ chọn tay] — theo T_PING..T_STABLE hiện tại
  local p=$1 c=${2:-} r=${3:-} man=${4:-} old_rps
  [ -n "${T_PING:-}" ] || net_load_toggles
  old_rps=$(net_get RPS)
  net_write_sysctl "$p"
  mkdir -p "$(dirname "$NET_CONF")"
  cat > "$NET_CONF" << EOF
PROFILE=$p
PING=$T_PING
LAG=$T_LAG
FAST=$T_FAST
STABLE=$T_STABLE
COUNTRY=$c
RTT_VN=$r
INITCWND=$NCWND
RPS=$NET_RPS
BUF=$NB
APPLIED=$STAMP
NET_EXPECT="$NET_EXPECT"
EOF
  [ -z "$man" ] || echo "PROFILE_MANUAL=$man" >> "$NET_CONF"
  NET_RPS_RESET=0
  if [ "$old_rps" = 1 ] && [ "$NET_RPS" != 1 ]; then NET_RPS_RESET=1; fi
  net_runtime
  net_procs
  net_service_install
  return 0
}
net_apply_auto() {   # tự nhận vị trí (giữ hồ sơ chọn tay và trạng thái các nút)
  local c r p man
  [ -n "${T_PING:-}" ] || net_load_toggles
  c=$(net_country); r=$(net_rtt_vn)
  man=$(net_get PROFILE_MANUAL)
  p=${man:-$(net_profile_of "$c" "$r")}
  net_apply "$p" "$c" "$r" "$man"
  [ "${1:-}" = quiet ] || net_show
  return 0
}
net_apply_current() {   # áp dụng lại theo hồ sơ đang lưu (sau khi bật/tắt một nút)
  local p; p=$(net_get PROFILE)
  if [ -z "$p" ]; then
    echo "  Đang đo vị trí VPS và độ trễ tới Việt Nam..."
    net_apply_auto quiet; return 0
  fi
  net_apply "$p" "$(net_get COUNTRY)" "$(net_get RTT_VN)" "$(net_get PROFILE_MANUAL)"
}
net_set() {   # net_set <PING|LAG|FAST|STABLE|SWAP> <0|1> [hỏi]
  local k=$1 v=$2 ask=${3:-}
  if [ "$k" = SWAP ]; then
    if [ "$v" = 1 ]; then net_swap_on; else net_swap_off; fi
    return
  fi
  net_load_toggles 0
  printf -v "T_$k" '%s' "$v"
  net_apply_current
  echo "  ${C_G}✔${C_0} $(net_feat_label "$k"): $(net_onoff "$v") (có hiệu lực ngay, không cần khởi động lại Xray)"
  if [ "$k" = STABLE ] && [ "$v" = 1 ] && ! net_ka_ok; then
    echo "  ${C_Y}!${C_0} Cấu hình Xray chưa giữ kết nối rảnh (connIdle) hoặc WebSocket chưa có nhịp giữ kết nối."
    if [ "$ask" = ask ]; then
      menu_ask "  ▸ Thêm vào cấu hình Xray? Xray khởi động lại, khách rớt vài giây. Gõ y để thêm: "
      case ${MENU_ANS,,} in y|yes) net_ka_fix || true ;; *) echo "  Bỏ qua" ;; esac
    else
      echo "    Thêm bằng lệnh: neko-net fix-xray (Xray khởi động lại, khách rớt vài giây)"
    fi
  fi
  return 0
}
net_all_on() {
  local ram st
  net_load_toggles
  T_PING=1; T_LAG=1; T_FAST=1; T_STABLE=1
  net_apply_current
  echo "  ${C_G}✔${C_0} Đã bật: giảm ping, giảm lag, phản hồi nhanh, chống ngắt"
  ram=$(net_ram_mb); st=$(net_swap_state)
  if [ "$st" = none ] && [ "$ram" -lt 2000 ]; then net_swap_on || true; fi
  return 0
}
net_all_off() {
  net_load_toggles
  T_PING=0; T_LAG=0; T_FAST=0; T_STABLE=0
  net_apply_current
  echo "  Đã tắt 4 mục (vẫn giữ nền: BBR + fq và bộ đệm theo hồ sơ)"
}
net_revert() {
  local ifc line base f k
  rm -f "$SYSCTL_FILE" /etc/modprobe.d/neko-conntrack.conf
  for k in $NET_DEF_PING $NET_DEF_LAG $NET_DEF_FAST $NET_DEF_STABLE; do sysctl -qw "$k" >/dev/null 2>&1 || true; done
  T_LAG=0; T_STABLE=0; net_procs
  systemctl disable neko-net.service >/dev/null 2>&1 || true
  rm -f "$UNIT_DIR/neko-net.service"; systemctl daemon-reload >/dev/null 2>&1 || true
  ifc=$(net_iface)
  if [ -n "$ifc" ]; then
    line=$(grep -m1 " dev $ifc " <<< "$(ip -4 route show default 2>/dev/null)" || true)
    base=$(printf '%s' "$line" | sed -E 's/ initcwnd [0-9]+//; s/ initrwnd [0-9]+//')
    # shellcheck disable=SC2086
    [ "$base" = "$line" ] || ip route change $base 2>/dev/null || true
    if [ "$(net_get RPS)" = 1 ]; then
      for f in /sys/class/net/"$ifc"/queues/rx-*/rps_cpus; do [ -w "$f" ] && echo 0 > "$f" 2>/dev/null; done
    fi
  fi
  rm -f "$NET_CONF"
  unset T_PING T_LAG T_FAST T_STABLE
  sysctl --system >/dev/null 2>&1 || true
  return 0
}
net_status_line() {   # một dòng cho đầu menu
  [ -f "$NET_CONF" ] || { printf '%s' "${C_Y}chưa tối ưu${C_0} (mục 13)"; return 0; }
  net_load_toggles
  local s="" k; local -A lbl=([PING]=ping [LAG]=lag [FAST]=nhanh [STABLE]="chống ngắt")
  for k in $NET_FEATS; do
    local v="T_$k"
    if [ "${!v}" = 1 ]; then s+="${C_G}✔${C_0}${lbl[$k]} "; else s+="${C_D}✗${lbl[$k]}${C_0} "; fi
  done
  printf '%s · %s' "${C_B}$(net_profile_short "$(net_get PROFILE)")${C_0}" "$s"
  case $(net_swap_state) in neko*) printf '%s' "· swap" ;; esac
}
net_show() {
  local k exp cur bad=0 ifc
  net_load_toggles
  echo "  Hồ sơ    : ${C_B}$(net_profile_label "$(net_get PROFILE)")${C_0}$( [ -n "$(net_get PROFILE_MANUAL)" ] && echo " (chọn tay)" || echo " (tự nhận)")"
  echo "  Vị trí   : nước ${C_B}$(net_get COUNTRY | sed 's/^$/không rõ/')${C_0}, trễ tới nhà mạng VN ${C_B}$(net_get RTT_VN | sed 's/^$/không đo được/; s/^[0-9]*$/& ms/')${C_0}"
  echo "  Nền      : BBR + fq, bộ đệm $(( $(net_get BUF | sed 's/^$/0/') / 1048576 )) MB"
  ifc=$(net_iface)
  [ -z "$ifc" ] || echo "  Card mạng: $ifc, qdisc $(tc qdisc show dev "$ifc" root 2>/dev/null | awk '{print $2}' | head -1), initcwnd $(net_get INITCWND | sed 's/^0$/mặc định (10)/; s/^$/mặc định (10)/'), RPS $( [ "$(net_get RPS)" = 1 ] && echo bật || echo 'không cần')"
  for k in $(net_get NET_EXPECT); do
    exp=${k##*:}; cur=$(sysctl -n "${k%%:*}" 2>/dev/null | tr -s '\t ' ' ' || true)
    if [ "$cur" != "$exp" ]; then
      local by; by=$(grep -rls "^[[:space:]]*${k%%:*}[[:space:]]*=" /etc/sysctl.conf /etc/sysctl.d 2>/dev/null | grep -v "$SYSCTL_FILE" | tr '\n' ' ' || true)
      bad=1; echo "  ${C_R}✗${C_0} ${k%%:*} = ${cur:-?} (cần $exp) — ${by:+bị tệp khác ghi đè: $by}${by:-kernel của VPS không nhận giá trị này}"
    fi
  done
  [ "$bad" = 1 ] || echo "  ${C_G}✔${C_0} Các giá trị đang có hiệu lực đúng như đã chọn"
  return 0
}
net_explain() {
  local ka=""
  net_load_toggles
  if net_ka_ok; then ka="${C_G}có${C_0}"; else ka="${C_Y}chưa có${C_0} (thêm: gõ neko-net fix-xray)"; fi
  cat << EOF
  ${C_B}1) Giảm ping${C_0} — $(net_onoff "$T_PING")
     Ping chủ yếu do khoảng cách và tuyến cáp giữa khách và VPS; mục này bớt phần trễ
     sinh ra trên chính VPS: gói không nằm chờ trong hàng đợi, VPS nhiều nhân thì chia
     việc nhận gói cho các nhân (RPS), xử lý nhiều gói hơn mỗi lượt.
  ${C_B}2) Giảm lag, giật${C_0} — $(net_onoff "$T_LAG")
     Gói nhỏ của game, gọi video được gửi ngay (không gom), dữ liệu chờ gửi giữ ở mức
     thấp; luồng ít gói như game mất gói thì gửi lại đều đặn thay vì chờ lâu dần.
     Xray và nginx được ưu tiên CPU vừa phải (nice -5): VPS bận thì Xray vẫn chạy mượt.
  ${C_B}3) Phản hồi nhanh${C_0} — $(net_onoff "$T_FAST")
     Kết nối để rảnh không bị hạ tốc lúc dùng lại; lượt gửi đầu lớn hơn (initcwnd
     $(net_get INITCWND | sed 's/^0$/mặc định/')) nên trang và app mở nhanh hơn; không nhớ tốc độ xấu của lần trước.
  ${C_B}4) Chống ngắt, giữ kết nối lâu${C_0} — $(net_onoff "$T_STABLE")
     Gửi gói giữ kết nối mỗi 2 phút cho kết nối rảnh (SSH, kết nối bật keepalive) để NAT nhà mạng
     không cắt; tự dò MTU khi gói lớn bị nuốt (4G hay gặp, kết nối treo); kết nối chết
     được dọn sau khoảng 100 giây. Xray không bị hệ thống tắt đầu tiên khi hết RAM và tự
     chạy lại nếu bị dừng. Trong cấu hình Xray: giữ kết nối rảnh 30 phút, WebSocket gửi
     nhịp 30 giây qua Cloudflare/CloudFront: $ka.
  ${C_B}5) $(net_swap_hint)${C_0}
     Chỗ dự phòng trên ổ đĩa khi RAM đầy, tránh hệ thống tắt Xray làm khách rớt hết.
EOF
}
# ---- đo chất lượng tuyến về Việt Nam
net_quality() {   # net_quality [IP thêm]
  local t ip name d out loss av md mx rate n=0
  if ! have ping; then
    echo "  Đang cài lệnh ping..."
    apt-get install -y iputils-ping >/dev/null 2>&1 || true
    have ping || { echo "  ${C_R}✗${C_0} Không có lệnh ping (apt-get install -y iputils-ping)"; return 1; }
  fi
  d=$(mktemp -d)
  for t in $NET_TARGETS ${1:+"Bạn nhập|$1"}; do
    n=$((n + 1))
    ( ping -n -q -c 20 -i 0.2 -W 1 "${t#*|}" > "$d/$n" 2>/dev/null || true ) &
  done
  echo "  Đang đo 20 gói tới mỗi nhà mạng (khoảng 5 giây)..."
  wait
  echo
  n=0
  for t in $NET_TARGETS ${1:+"Bạn nhập|$1"}; do
    n=$((n + 1)); name=${t%%|*}; ip=${t#*|}; av=""; mx=""; md=""
    out=$(cat "$d/$n" 2>/dev/null || true)
    loss=$(grep -oE '[0-9.]+% packet loss' <<< "$out" | cut -d% -f1 | cut -d. -f1 || true)
    read -r av mx md <<< "$(awk -F' = ' '/^(rtt|round-trip)/{split($2,a,"/"); printf "%d %d %.1f", a[2]+0.5, a[3]+0.5, a[4]}' <<< "$out")"
    if [ -z "$av" ]; then
      echo "  ${C_B}$name${C_0} ($ip): ${C_D}không trả lời ping${C_0}"
      continue
    fi
    loss=${loss:-0}
    if [ "$loss" -ge 5 ]; then rate="${C_R}kém (mất gói)${C_0}"
    elif [ "$av" -le 40 ] && awk -v j="$md" 'BEGIN{exit !(j<=5)}' && [ "$loss" = 0 ]; then rate="${C_G}tốt${C_0}"
    elif [ "$av" -le 80 ] && awk -v j="$md" 'BEGIN{exit !(j<=15)}' && [ "$loss" -lt 2 ]; then rate="${C_Y}khá${C_0}"
    else rate="${C_Y}chậm/giật${C_0}"; fi
    echo "  ${C_B}$name${C_0} ($ip): $rate"
    echo "     ping $av ms, cao nhất $mx ms, giật $md ms, mất gói $loss%"
  done
  rm -rf "$d"
  echo
  echo "  ${C_D}Giật: độ dao động của ping (càng thấp chơi game càng mượt)."
  echo "  Ping và giật ở đây do tuyến mạng VPS ↔ nhà mạng (khoảng cách, cáp quang biển), không chỉnh"
  echo "  được bằng cài đặt trên VPS. Mobifone không có máy chủ công khai trả lời ping nên không đo.${C_0}"
}
net_cli() {   # neko-net <lệnh>
  local a=${1:-} b=${2:-} k
  case ${a,,} in
    status|xem) if [ -f "$NET_CONF" ]; then net_show; echo; net_explain; else echo "Chưa tối ưu mạng. Chạy: neko-net all"; fi ;;
    test|do)    if [ -n "${2:-}" ] && ! [[ $2 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then echo "IP không hợp lệ: $2"; return 1; fi
                net_quality "${2:-}" ;;
    all|on-all|bat-het) net_all_on ;;
    off-all|tat-het)    net_all_off ;;
    auto)   sed -i '/^PROFILE_MANUAL=/d' "$NET_CONF" 2>/dev/null || true; net_load_toggles; net_apply_auto ;;
    revert|go)  net_revert; echo "Đã bỏ tối ưu mạng của neko-setup" ;;
    fix-xray)   net_ka_fix ;;
    *)
      k=$(net_feat_key "$a") || { net_cli_help; return 1; }
      case ${b,,} in
        on|bat|1)  net_set "$k" 1 ;;
        off|tat|0) net_set "$k" 0 ;;
        *) net_cli_help; return 1 ;;
      esac ;;
  esac
}
net_cli_help() {
  cat << 'EOF'
Cách dùng: neko-net                 mở menu tối ưu mạng
           neko-net status          xem đang bật gì
           neko-net all             bật tất cả (khuyên dùng)
           neko-net off-all         tắt cả 4 mục
           neko-net ping on|off     giảm ping
           neko-net lag on|off      giảm lag, giật
           neko-net fast on|off     phản hồi nhanh
           neko-net stable on|off   chống ngắt, giữ kết nối lâu
           neko-net swap on|off     swap chống sập khi hết RAM
           neko-net test [IP]       đo ping, giật, mất gói về Viettel/VNPT/FPT
           neko-net auto            tự nhận lại vị trí VPS
           neko-net fix-xray        thêm giữ kết nối vào cấu hình Xray (nếu thiếu)
           neko-net revert          bỏ toàn bộ tối ưu mạng
EOF
}
menu_net() {
  local ip k
  while :; do
    printf '\033[H\033[2J'
    echo "${C_B}${C_C}================ TỐI ƯU MẠNG & KẾT NỐI ================${C_0}"
    if [ -f "$NET_CONF" ]; then
      net_load_toggles
      echo "  Hồ sơ: ${C_B}$(net_profile_label "$(net_get PROFILE)")${C_0}"
    else
      T_PING=0; T_LAG=0; T_FAST=0; T_STABLE=0
      echo "  ${C_Y}Chưa tối ưu. Chọn 6 để bật tất cả (tự nhận vị trí VPS).${C_0}"
    fi
    echo "${C_C}-------------------------------------------------------${C_0}"
    echo "   1) $(net_onoff "$T_PING")  Giảm ping"
    echo "   2) $(net_onoff "$T_LAG")  Giảm lag, giật (game, gọi video)"
    echo "   3) $(net_onoff "$T_FAST")  Phản hồi nhanh (mở trang, mở app)"
    echo "   4) $(net_onoff "$T_STABLE")  Chống ngắt, giữ kết nối lâu"
    echo "   5) $(net_swap_hint)"
    echo "   6) Bật tất cả (khuyên dùng)"
    echo "   7) Tắt cả 4 mục 1-4 (giữ BBR + bộ đệm)"
    echo "   8) Đổi hồ sơ vị trí VPS (tự nhận / chọn tay)"
    echo "   9) Đo ping, giật, mất gói về Viettel / VNPT / FPT"
    echo "  10) Xem từng mục đang làm gì + kiểm tra giá trị"
    echo "  11) Bỏ toàn bộ tối ưu mạng (về mặc định Linux)"
    echo "   0) Quay lại"
    echo "${C_C}=======================================================${C_0}"
    menu_ask "  ▸ Chọn: "
    echo
    case $MENU_ANS in
      1|2|3|4)
        local feats cur
        read -r -a feats <<< "$NET_FEATS"
        k=${feats[$((MENU_ANS - 1))]}; cur="T_$k"
        if [ "${!cur}" = 1 ]; then net_set "$k" 0 ask; else net_set "$k" 1 ask; fi ;;
      5) case $(net_swap_state) in
           neko*) menu_ask "  ▸ Tắt và xoá swap? Gõ y để tắt: "; case ${MENU_ANS,,} in y|yes) net_swap_off || true ;; esac ;;
           other*) echo "  VPS đã có swap riêng, neko không đụng tới" ;;
           *) net_swap_on || true ;;
         esac ;;
      6) net_all_on ;;
      7) net_all_off ;;
      8) echo "   1) Tự nhận vị trí VPS (khuyên dùng)"
         echo "   2) $(net_profile_label vn)"; echo "   3) $(net_profile_label asia)"
         echo "   4) $(net_profile_label east)"; echo "   5) $(net_profile_label far)"
         menu_ask "  ▸ Chọn: "
         local p=""
         case $MENU_ANS in
           1) sed -i '/^PROFILE_MANUAL=/d' "$NET_CONF" 2>/dev/null || true
              echo "  Đang đo vị trí và độ trễ tới Việt Nam..."; net_load_toggles; net_apply_auto ;;
           2) p=vn ;; 3) p=asia ;; 4) p=east ;; 5) p=far ;;
         esac
         if [ -n "$p" ]; then
           net_load_toggles
           net_apply "$p" "$(net_get COUNTRY)" "$(net_get RTT_VN)" "$p"; net_show
         fi ;;
      9) menu_ask "  ▸ Đo thêm một IP của bạn (vd IP wifi nhà, Enter để bỏ qua): "
         ip=$MENU_ANS
         if [ -n "$ip" ] && ! [[ $ip =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then echo "  IP không hợp lệ, bỏ qua"; ip=""; fi
         net_quality "$ip" ;;
      10) if [ -f "$NET_CONF" ]; then net_show; echo; fi; net_explain ;;
      11) menu_ask "  ▸ Gõ y để bỏ toàn bộ tối ưu mạng (BBR, bộ đệm giữ tới lần khởi động lại VPS): "
          case ${MENU_ANS,,} in y|yes) net_revert; echo "  Đã bỏ tối ưu mạng (swap, nếu có, vẫn giữ: tắt ở mục 5)" ;; esac ;;
      0|q|Q|"") return 0 ;;
      *) echo "  ${C_R}✗ Chỉ nhập số từ 0 đến 11${C_0}" ;;
    esac
    menu_pause
  done
}

# ------------------------------------------------------------------ CẬP NHẬT neko-setup TỪ GITHUB
do_self_update() {
  local t cur nv
  mkdir -p "$SHARE"; cur=$SHARE/neko-setup.sh
  t=$(mktemp "$SHARE/.neko-setup.XXXXXX")
  echo "  Đang tải bản mới: $SELF_URL"
  if ! self_fetch "$t" 90; then
    rm -f "$t"; echo "  ${C_R}✗${C_0} Không tải hoặc không xác minh được bản mới, giữ bản đang dùng"; return 1
  fi
  nv=$(grep -m1 '^VERSION="' "$t" | cut -d'"' -f2)
  if [ -f "$cur" ] && [ "$(sha_of "$t")" = "$(sha_of "$cur")" ]; then
    rm -f "$t"; echo "  ${C_G}✔${C_0} Đang dùng bản mới nhất (v$nv)"
    bash "$cur" --post-update
    return 0
  fi
  local had=0
  if [ -f "$cur" ]; then cp -p "$cur" "$cur.bak"; had=1; fi
  chmod 755 "$t"; mv -f "$t" "$cur"
  echo "  SHA256 đã xác minh: $(sha_of "$cur")"
  if [ "$had" = 1 ]; then echo "  ${C_G}✔${C_0} Đã cập nhật neko-setup lên v$nv (bản cũ lưu ở $cur.bak)"
  else echo "  ${C_G}✔${C_0} Đã cài neko-setup v$nv"; fi
  bash "$cur" --post-update
}
limit_ready_fix() {   # agent v2.7: Xray cần RoutingService + outbound neko-limit để từ chối thiết bị vượt giới hạn
  [ -f "$AGENT_ENV" ] || return 0
  local conf; conf=$(heal_get XCONF 2>/dev/null || true); [ -n "$conf" ] || conf=$(xray_conf_path)
  [ -f "$conf" ] || return 0
  parse_patch < <(run_patch inspect "$conf" "$XLOG_DIR" "$(api_port_pick)" 2>&1)
  if [ -n "$PATCH_ERR" ]; then echo "  ${C_R}✗${C_0} Chưa bật được giới hạn thiết bị: $PATCH_ERR"; return 0; fi
  if [ "$PATCH_CHANGED" = 1 ]; then
    echo "  Bổ sung cấu hình Xray cho giới hạn thiết bị (có sao lưu, chạy thử trước; kết nối đang chạy rớt vài giây)"
    ( set +eE +o pipefail; trap - ERR; do_heal now ) || true
    parse_patch < <(run_patch inspect "$conf" "$XLOG_DIR" "$(api_port_pick)" 2>&1)
  fi
  if [ "$PATCH_CHANGED" = 0 ]; then echo "  ${C_G}✔${C_0} Giới hạn thiết bị: Xray đã sẵn sàng, bật/tắt trên Panel > Kết nối"
  else echo "  ${C_R}✗${C_0} Xray chưa nhận cấu hình giới hạn thiết bị (UUID vẫn chạy bình thường): xem nhật ký ở nekomenu > 12 > 4"; fi
  return 0
}
do_post_update() {   # chạy bằng bản MỚI ngay sau khi cập nhật
  install_commands >/dev/null 2>&1 || true
  echo "  ${C_G}✔${C_0} Lệnh nekomenu, neko-net, neko-heal... dùng bản v$VERSION"
  if [ -f "$AGENT_PY" ] && [ "$(sha_of "$AGENT_PY")" != "$AGENT_SHA256" ]; then
    if agent_install_files; then
      systemctl restart neko-agent >/dev/null 2>&1 || true
      echo "  ${C_G}✔${C_0} Agent đã lên v$AGENT_VERSION"
    else echo "  ${C_R}✗${C_0} Chưa cập nhật được agent"; fi
  fi
  limit_ready_fix
  if [ -f "$ENVF" ]; then ( set +eE +o pipefail; trap - ERR; net_route_fix ) || true; fi
  if [ -f "$NET_CONF" ]; then
    net_load_toggles
    if net_apply_current >/dev/null 2>&1; then echo "  ${C_G}✔${C_0} Áp dụng lại tối ưu mạng (giữ các mục bạn đã bật/tắt)"; fi
  fi
  if [ "$(ngx_realip_state)" = old ] || [ "$(ngx_realip_state)" = partial ]; then
    if ngx_realip_fix quiet && [ "$(ngx_realip_state)" = ok ]; then echo "  ${C_G}✔${C_0} nginx nhận IP thật của thiết bị qua Cloudflare/CloudFront (panel đếm đúng thiết bị)"
    else echo "  ${C_R}✗${C_0} Chưa sửa xong nginx để nhận IP thật qua CDN (thường do chưa tải được danh sách IP CloudFront): chạy lại nekomenu > 19"; fi
  fi
  return 0
}
# ------------------------------------------------------------------ DỌN DUNG LƯỢNG Ổ ĐĨA
do_clean() {
  local before after al
  before=$(df -Pm / | awk 'NR==2{print $4}')
  echo "  Ổ đĩa: còn trống ${before} MB trước khi dọn"
  if have journalctl && journalctl --vacuum-size=100M >/dev/null 2>&1; then echo "  ${C_G}✔${C_0} Nhật ký hệ thống: giữ 100 MB gần nhất"; fi
  if have apt-get && apt-get clean >/dev/null 2>&1; then echo "  ${C_G}✔${C_0} Xoá gói cài đặt đã tải về (apt)"; fi
  al=$(du -m "$XLOG_DIR/access.log" 2>/dev/null | cut -f1 || true)
  if [ -f /etc/logrotate.d/xray-neko ] && [ "${al:-0}" -ge 50 ] && have logrotate; then
    logrotate -f /etc/logrotate.d/xray-neko >/dev/null 2>&1 && echo "  ${C_G}✔${C_0} Nén nhật ký truy cập Xray (${al} MB)"
  fi
  after=$(df -Pm / | awk 'NR==2{print $4}')
  echo "  Xong: giải phóng $(( after - before > 0 ? after - before : 0 )) MB, còn trống ${after} MB"
  echo "  ${C_D}Không xoá cấu hình, bản sao lưu hay nhật ký truy cập đang dùng.${C_0}"
}

parse_args() {
  while [ $# -gt 0 ]; do
    case $1 in
      -c|--config) [ $# -ge 2 ] || die "$1 cần tên file"; CONFIG_FILE=$2; shift ;;
      -y|--yes)    ASSUME_YES=1 ;;
      --uninstall|-u) MODE=uninstall ;;
      --new-uuid)  MODE=newuuid; if [ $# -ge 2 ] && [[ $2 != -* ]]; then ARG_UUID=$2; shift; fi ;;
      --cert)      MODE=cert ;;
      --menu)      MODE=menu ;;
      --join)      MODE="join" ;;
      --heal)      MODE=heal ;;
      --auto)      HEAL_MODE=auto ;;
      --net)       MODE=net; while [ $# -ge 2 ] && [[ $2 != -* ]]; do NET_ARGS+=("$2"); shift; done ;;
      --update)    MODE=update ;;
      --post-update) MODE=postupdate ;;
      --clean)     MODE=clean ;;
      --ip-check)  MODE=ipcheck; if [[ ${2:-} =~ ^[0-9]+$ ]]; then IPCHECK_SEC=$2; shift; fi ;;
      --net-boot)  MODE=netboot ;;
      --net-auto)  MODE=netauto ;;
      --agent-status) MODE=agentstatus ;;
      --agent-uninstall) MODE=agentuninstall ;;
      -h|--help)   usage ;;
      *) die "Tham số không hợp lệ: $1 (xem -h)" ;;
    esac
    shift
  done
}

menu_pause() {
  local _x
  echo
  read -r -p "  ▸ Nhấn Enter để quay lại menu: " _x </dev/tty || exit 0
  return 0
}
menu_ask() {
  MENU_ANS=""
  read -r -p "$1" MENU_ANS </dev/tty || MENU_ANS=""
  MENU_ANS=$(trim "$MENU_ANS")
  return 0
}
menu_svc() {
  local st; st=$(systemctl is-active "$1" 2>/dev/null || true)
  if [ "$st" = active ]; then printf '%s' "${C_G}đang chạy${C_0}"; else printf '%s' "${C_R}${st:-không chạy}${C_0}"; fi
}
menu_uses_nginx() { command -v nginx >/dev/null && [ -e /etc/nginx/sites-enabled/vpn ]; }
menu_header() {
  local xv n=0 nd
  printf '\033[H\033[2J'
  echo "${C_B}${C_C}===================== NEKO MENU =====================${C_0}"
  echo "  ${C_D}neko-setup v$VERSION${C_0}"
  if [ -f "$CONF" ]; then
    xv=$(xray version 2>/dev/null | head -1 | awk '{print $2}' || true)
    [ -s "$LINKS" ] && n=$(grep -c '^vless://' "$LINKS" || true)
    echo "  Xray   : $(menu_svc xray)${xv:+  ${C_D}(Xray $xv)${C_0}}"
    if menu_uses_nginx; then echo "  nginx  : $(menu_svc nginx)"; fi
    echo "  Link   : $n cấu hình"
  else
    echo "  ${C_Y}VPS chưa có cấu hình VLESS do neko-setup cài. Chọn 9 để cài, hoặc 11 nếu đã có Xray.${C_0}"
  fi
  if [ -f "$AGENT_ENV" ]; then
    nd=$(grep -m1 '^NODE_NAME=' "$AGENT_ENV" 2>/dev/null | cut -d= -f2- || true)
    echo "  Panel  : ${C_B}${nd:-?}${C_0}, agent $(menu_svc neko-agent), tự chữa $( [ "$(systemctl is-active neko-heal.timer 2>/dev/null || true)" = active ] && echo "${C_G}bật${C_0}" || echo "${C_Y}tắt${C_0}")"
  else
    echo "  Panel  : ${C_Y}chưa đưa lên Neko Panel${C_0} (mục 11)"
  fi
  echo "  Mạng   : $(relaxed net_status_line)"
  echo "${C_C}-----------------------------------------------------${C_0}"
  cat << MENU
  ${C_B}NODE VLESS${C_0}
   1) Kiểm tra các đường                 6) Khởi động lại Xray và nginx
   2) Xem link VLESS                     7) Xem nhật ký Xray (50 dòng cuối)
   3) Đổi UUID tất cả cấu hình           8) Chẩn đoán lỗi kết nối
   4) Đổi Origin Certificate             9) Thay đổi cấu hình / cài lại
   5) Xem kết nối và tải                10) Cập nhật Xray-core
  ${C_B}NEKO PANEL${C_0}
  11) Đưa VPS lên Neko Panel (nhập mật khẩu tạo trên panel)
  12) Agent tự chữa (giữ API Xray luôn bật)
  13) Tối ưu mạng: giảm ping, giảm lag, phản hồi nhanh, chống ngắt
  14) Tình trạng agent và kết nối panel
  15) Gỡ agent khỏi VPS này
  ${C_B}CẤU HÌNH XRAY${C_0}
  21) Xem cấu hình Xray (ẩn UUID, khoá)  22) Sửa cấu hình Xray (an toàn, có khôi phục)
  ${C_B}KHÁC${C_0}
  16) Đo ping, giật về Viettel/VNPT/FPT  18) Dọn dung lượng ổ đĩa
  17) Cập nhật nekomenu từ GitHub        19) Kiểm tra IP thiết bị kết nối
  20) Gỡ toàn bộ                          0) Thoát
MENU
  echo "${C_C}=====================================================${C_0}"
  return 0
}
menu_need_node() {
  [ -f "$CONF" ] && return 0
  echo "  ${C_Y}VPS chưa có node do neko-setup cài. Chọn 9 để cài trước.${C_0}"
  return 1
}
menu_restart() {
  menu_need_node || return 0
  if systemctl restart xray; then echo "  ${C_G}✔${C_0} Đã khởi động lại Xray"; else echo "  ${C_R}✗${C_0} Không khởi động lại được Xray. Xem mục 7"; fi
  if menu_uses_nginx; then
    if nginx -t >/dev/null 2>&1; then
      if systemctl restart nginx; then echo "  ${C_G}✔${C_0} Đã khởi động lại nginx"; else echo "  ${C_R}✗${C_0} Không khởi động lại được nginx. Xem: systemctl status nginx"; fi
    else
      echo "  ${C_R}✗${C_0} Cấu hình nginx đang lỗi, không khởi động lại nginx:"; nginx -t 2>&1 | sed 's/^/      /' || true
    fi
  fi
  sleep 1
  echo "  Xray : $(menu_svc xray)"
  if menu_uses_nginx; then echo "  nginx: $(menu_svc nginx)"; fi
  return 0
}
menu_uuid() {
  local ns=$1
  menu_need_node || return 0
  echo "  ${C_Y}Đổi UUID: tất cả link cũ ngừng hoạt động ngay, khách hàng phải nhập link mới.${C_0}"
  menu_ask "  ▸ Gõ y = tạo UUID ngẫu nhiên, hoặc dán UUID muốn dùng (Enter = huỷ): "
  case ${MENU_ANS,,} in
    "") echo "  Đã huỷ, giữ nguyên UUID" ;;
    y|yes) bash "$ns" --new-uuid || true ;;
    *) bash "$ns" --new-uuid "$MENU_ANS" || true ;;
  esac
  return 0
}
menu_update_xray() {
  menu_need_node || return 0
  local bin cur new tmp
  bin=$(command -v xray || true)
  [ -n "$bin" ] || { echo "  ${C_R}✗${C_0} Không tìm thấy xray"; return 0; }
  cur=$(xray version 2>/dev/null | head -1 | awk '{print $2}' || true)
  echo "  Phiên bản đang dùng: Xray ${cur:-không rõ}"
  menu_ask "  ▸ Gõ y để cập nhật lên bản mới nhất (Enter = huỷ): "
  case ${MENU_ANS,,} in y|yes) ;; *) echo "  Đã huỷ"; return 0 ;; esac
  tmp=$(mktemp); NEKO_TMP+=("$tmp")
  echo "  Đang tải trình cài Xray..."
  if ! curl -fsSL -m 60 -o "$tmp" https://github.com/XTLS/Xray-install/raw/main/install-release.sh; then
    echo "  ${C_R}✗${C_0} Không tải được trình cài Xray, giữ nguyên bản cũ"; rm -f "$tmp"; return 0
  fi
  cp -a "$bin" "$bin.bak-neko"
  echo "  Đang cài bản mới (nhật ký: $LOG)..."
  if ! bash "$tmp" install >> "$LOG" 2>&1; then
    mv -f "$bin.bak-neko" "$bin"; rm -f "$tmp"
    systemctl restart xray || true
    echo "  ${C_R}✗${C_0} Trình cài Xray báo lỗi, giữ nguyên Xray $cur. Xem: $LOG"
    return 0
  fi
  if xray run -test -c "$CONF" >> "$LOG" 2>&1 && systemctl restart xray && sleep 1 \
     && [ "$(systemctl is-active xray 2>/dev/null || true)" = active ]; then
    new=$(xray version 2>/dev/null | head -1 | awk '{print $2}' || true)
    rm -f "$bin.bak-neko" "$tmp"
    if [ "$new" = "$cur" ]; then echo "  ${C_G}✔${C_0} Xray $cur đã là bản mới nhất"
    else echo "  ${C_G}✔${C_0} Đã cập nhật Xray: $cur -> $new"; fi
  else
    mv -f "$bin.bak-neko" "$bin"; rm -f "$tmp"
    systemctl restart xray || true
    echo "  ${C_R}✗${C_0} Bản mới không chạy được với cấu hình hiện tại, đã trả về Xray $cur. Xem: $LOG"
  fi
  return 0
}
# ---- v8.4: xem và sửa cấu hình Xray ngay trong nekomenu (mục 21 và 22) ----
# lọc stdin -> stdout: ẩn UUID (giữ 8 ký tự đầu), khoá riêng, mật khẩu và decryption của VLESS Encryption
xray_mask() {
  local py
  IFS= read -r -d '' py <<'PY' || true
import re, sys
t = sys.stdin.read()
t = re.sub(r"\b([0-9a-fA-F]{8})-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b", r"\1-****-****-****-************", t)
t = re.sub(r'("(?:privateKey|password|secret|seed|mldsa65Seed)"\s*:\s*")[^"]+(")', r"\1***ẨN***\2", t)
t = re.sub(r'("decryption"\s*:\s*")(?!none")[^"]+(")', r"\1***ẨN***\2", t)
sys.stdout.write(t)
PY
  python3 -I -c "$py"
}
# xem nội dung theo trang nếu dài (less), ngắn thì in thẳng
xray_page() {
  if [ "$TTY_OK" = 1 ] && command -v less >/dev/null; then less -FRX "$1" </dev/tty >/dev/tty 2>&1 || true; else cat "$1"; fi
}
xray_summary() {   # xray_summary <cấu hình>: mỗi inbound một dòng
  python3 -I - "$1" <<'PY'
import json, sys
try:
    c = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    print("    (cấu hình có chú thích hoặc không phải JSON thuần, không tóm tắt được; xem toàn bộ ở mục 1 bên dưới)")
    sys.exit(0)
key = {"ws": "wsSettings", "xhttp": "xhttpSettings", "splithttp": "xhttpSettings", "tcp": "tcpSettings",
       "grpc": "grpcSettings", "httpupgrade": "httpupgradeSettings"}
for i in c.get("inbounds", []):
    ss = i.get("streamSettings") or {}
    net = ss.get("network", "tcp"); sec = ss.get("security", "none")
    st = ss.get(key.get(net, str(net) + "Settings")) or {}
    ex = []
    for k in ("path", "host", "mode"):
        if st.get(k): ex.append("%s=%s" % (k, st[k]))
    if net == "ws" and any(str(k).lower() == "host" for k in (st.get("headers") or {})):
        ex.append("⚠ headers.Host đã lỗi thời, nên dùng host")
    n = len((i.get("settings") or {}).get("clients") or [])
    left = "%s:%s" % (i.get("listen", "0.0.0.0"), i.get("port", "?"))
    print("    %-16s %-18s %-8s %-12s %s%s" % (i.get("tag", "(không tag)"), left, i.get("protocol", "?"),
          "%s/%s" % (net, sec), " ".join(ex), ("  clients=%d" % n) if n else ""))
print("    outbound: %s | routing: %d luật" % (", ".join(str(o.get("tag", "?")) for o in c.get("outbounds", [])),
      len((c.get("routing") or {}).get("rules") or [])))
PY
}
menu_xray_view() {
  menu_need_node || return 0
  local conf tmp
  conf=$(xray_conf_path)
  [ -f "$conf" ] || { echo "  ${C_R}✗${C_0} Không thấy cấu hình Xray ($conf)"; return 0; }
  command -v python3 >/dev/null || { echo "  ${C_R}✗${C_0} Cần python3 để ẩn khoá khi xem (apt install python3)"; return 0; }
  echo "  Tệp      : $conf ($(stat -c %s "$conf") byte, sửa lần cuối $(date -r "$conf" '+%F %T'))"
  xray_conf_is_dir && echo "  ${C_Y}Xray đang dùng nhiều tệp cấu hình (-confdir): đây chỉ là một tệp trong đó${C_0}"
  if xray_test_file "$conf"; then echo "  Kiểm tra : ${C_G}hợp lệ${C_0} (xray -test)"
  else echo "  Kiểm tra : ${C_R}Xray báo lỗi${C_0}"; printf '%s\n' "$XRAY_TEST_OUT" | tail -n 8 | xray_mask | sed 's/^/      /'; fi
  echo; echo "  ${C_B}Các inbound${C_0}  (tag, địa chỉ:cổng, giao thức, transport/bảo mật, path/host)"
  xray_summary "$conf"
  echo
  echo "   1) Xem toàn bộ cấu hình (đã ẩn UUID và khoá)"
  echo "   2) Xem toàn bộ cấu hình, HIỆN đầy đủ UUID và khoá"
  echo "   Enter) Quay lại"
  menu_ask "  ▸ Chọn: "
  case $MENU_ANS in
    1) tmp=$(mktemp); chmod 600 "$tmp"; xray_mask < "$conf" > "$tmp" || echo "  ${C_R}✗${C_0} Không ẩn được khoá nên không hiển thị"; xray_page "$tmp"; rm -f "$tmp" ;;
    2) echo "  ${C_Y}Trong đó có UUID và khoá riêng. Đừng chụp màn hình hay gửi cho người khác.${C_0}"
       menu_ask "  ▸ Gõ y để hiện đầy đủ (Enter = huỷ): "
       case ${MENU_ANS,,} in y|yes) xray_page "$conf" ;; *) echo "  Đã huỷ" ;; esac ;;
    *) ;;
  esac
  return 0
}
xray_prune_backups() {   # chỉ giữ 10 bản sao lưu .bak-neko-edit-* mới nhất
  local f
  ls -1t "$1".bak-neko-edit-* 2>/dev/null | tail -n +11 | while IFS= read -r f; do rm -f "$f"; done
  return 0
}
# xray_apply <cấu hình> <tệp mới>: sao lưu bản cũ, ghi bản mới, khởi động lại Xray, tự khôi phục nếu Xray không chạy
xray_apply() {
  local conf=$1 new=$2 ts bak
  ts=$(date +%Y%m%d-%H%M%S); bak="$conf.bak-neko-edit-$ts"
  cp -p "$conf" "$bak" || { echo "  ${C_R}✗${C_0} Không sao lưu được cấu hình cũ, chưa thay đổi gì"; return 1; }
  cat "$new" > "$conf"
  systemctl restart "$XRAY_SERVICE" 9>&- || true
  sleep 2
  if [ "$(systemctl is-active "$XRAY_SERVICE" 2>/dev/null || true)" = active ]; then
    echo "  ${C_G}✔${C_0} Đã áp dụng, Xray đang chạy. Bản cũ lưu ở: $bak"
    xray_prune_backups "$conf"
    return 0
  fi
  cat "$bak" > "$conf"
  systemctl restart "$XRAY_SERVICE" 9>&- || true
  sleep 1
  echo "  ${C_R}✗${C_0} Xray không chạy với cấu hình mới, đã trả về cấu hình cũ (Xray: $(menu_svc "$XRAY_SERVICE"))"
  echo "    Xem lỗi: journalctl -u $XRAY_SERVICE -n 30 --no-pager"
  return 1
}
xray_edit_run() {   # xray_edit_run <cấu hình> <trình soạn thảo>
  local conf=$1 draft gone
  local -a ed
  read -r -a ed <<< "$2"
  draft=$(mktemp --suffix=.json); chmod 600 "$draft"
  cat "$conf" > "$draft"
  while :; do
    "${ed[@]}" "$draft" </dev/tty >/dev/tty 2>&1 || true
    if cmp -s "$conf" "$draft"; then echo "  Không có thay đổi nào, giữ nguyên cấu hình"; rm -f "$draft"; return 0; fi
    if xray_test_file "$draft"; then break; fi
    echo "  ${C_R}✗${C_0} Xray không nhận cấu hình vừa sửa, cấu hình đang chạy chưa bị đụng tới:"
    printf '%s\n' "$XRAY_TEST_OUT" | tail -n 12 | xray_mask | sed 's/^/      /'
    menu_ask "  ▸ Enter = mở lại để sửa tiếp, gõ h = huỷ bỏ mọi thay đổi: "
    case ${MENU_ANS,,} in h|huy|huỷ) echo "  Đã huỷ, giữ nguyên cấu hình"; rm -f "$draft"; return 0 ;; esac
  done
  echo "  ${C_G}✔${C_0} Xray nhận cấu hình mới. Các thay đổi:"
  diff -u "$conf" "$draft" | tail -n +3 | xray_mask | head -n 80 | sed 's/^/      /' || true
  gone=$(python3 -I - "$conf" "$draft" <<'PY' 2>/dev/null || true
import json, sys
try:
    a = json.load(open(sys.argv[1], encoding="utf-8")); b = json.load(open(sys.argv[2], encoding="utf-8"))
except Exception:
    sys.exit(0)
ta = {i.get("tag") for i in a.get("inbounds", []) if i.get("tag")}
tb = {i.get("tag") for i in b.get("inbounds", []) if i.get("tag")}
print(",".join(sorted(ta - tb)))
PY
)
  [ -z "$gone" ] || echo "  ${C_Y}Cảnh báo: bạn đã xoá inbound: $gone. Nếu là inbound api hoặc inbound VLESS gắn với panel thì Neko Agent sẽ mất quản lý.${C_0}"
  echo "  ${C_Y}Áp dụng sẽ khởi động lại Xray: khách rớt vài giây, user do panel tạo được agent nạp lại sau khoảng 1 phút.${C_0}"
  echo "  ${C_Y}Đổi cổng hoặc path của inbound thì nginx cũng phải khớp (cách an toàn hơn: nekomenu > 9).${C_0}"
  menu_ask "  ▸ Gõ y để áp dụng (Enter = huỷ): "
  case ${MENU_ANS,,} in
    y|yes) xray_apply "$conf" "$draft" || true ;;
    *) echo "  Đã huỷ, giữ nguyên cấu hình" ;;
  esac
  rm -f "$draft"
  return 0
}
xray_restore_run() {   # khôi phục từ bản sao lưu .bak-neko-*
  local conf=$1 f i=0 pick
  local -a list=()
  while IFS= read -r f; do list+=("$f"); done < <(ls -1t "$conf".bak-neko-* 2>/dev/null | head -n 15 || true)
  if [ "${#list[@]}" = 0 ]; then echo "  Chưa có bản sao lưu nào ($conf.bak-neko-*)"; return 0; fi
  echo "  Các bản sao lưu (mới nhất ở trên):"
  for f in "${list[@]}"; do
    i=$((i+1)); printf '   %2d) %s  (%s)\n' "$i" "${f#"$conf".bak-neko-}" "$(date -r "$f" '+%F %T')"
  done
  menu_ask "  ▸ Chọn số bản cần khôi phục (Enter = huỷ): "
  [[ $MENU_ANS =~ ^[0-9]+$ ]] && [ "$MENU_ANS" -ge 1 ] && [ "$MENU_ANS" -le "${#list[@]}" ] || { echo "  Đã huỷ"; return 0; }
  pick=${list[$((MENU_ANS-1))]}
  if ! xray_test_file "$pick"; then
    echo "  ${C_R}✗${C_0} Bản này Xray không nhận, không khôi phục:"; printf '%s\n' "$XRAY_TEST_OUT" | tail -n 8 | xray_mask | sed 's/^/      /'; return 0
  fi
  echo "  ${C_Y}Khôi phục sẽ khởi động lại Xray (khách rớt vài giây). Cấu hình hiện tại được sao lưu trước.${C_0}"
  menu_ask "  ▸ Gõ y để khôi phục (Enter = huỷ): "
  case ${MENU_ANS,,} in y|yes) xray_apply "$conf" "$pick" || true ;; *) echo "  Đã huỷ" ;; esac
  return 0
}
menu_xray_edit() {
  menu_need_node || return 0
  local conf edname="" c
  conf=$(xray_conf_path)
  [ -f "$conf" ] || { echo "  ${C_R}✗${C_0} Không thấy cấu hình Xray ($conf)"; return 0; }
  if xray_conf_is_dir; then echo "  ${C_Y}Xray đang dùng nhiều tệp cấu hình (-confdir), menu chưa sửa được. Sửa tay trong thư mục đó.${C_0}"; return 0; fi
  command -v python3 >/dev/null || { echo "  ${C_R}✗${C_0} Cần python3 (apt install python3)"; return 0; }
  [ "$TTY_OK" = 1 ] || { echo "  ${C_R}✗${C_0} Cần chạy trong terminal"; return 0; }
  echo "  Tệp cấu hình: $conf"
  echo "   1) Sửa cấu hình bằng trình soạn thảo (sửa bản nháp, kiểm tra bằng xray -test, sao lưu, tự khôi phục nếu lỗi)"
  echo "   2) Khôi phục từ bản sao lưu"
  echo "   Enter) Quay lại"
  menu_ask "  ▸ Chọn: "
  case $MENU_ANS in
    1) if [ -n "${EDITOR:-}" ] && command -v "${EDITOR%% *}" >/dev/null; then edname=$EDITOR
       else for c in nano vim vi; do if command -v "$c" >/dev/null; then edname=$c; break; fi; done; fi
       [ -n "$edname" ] || { echo "  ${C_R}✗${C_0} Không có trình soạn thảo. Cài: apt install nano"; return 0; }
       echo "  Mở bằng: $edname (nano: Ctrl+O lưu rồi Enter, Ctrl+X thoát)"
       echo "  ${C_Y}Lưu ý: chạy lại nekomenu > 9 sẽ tạo lại cấu hình từ thông tin đã lưu và ghi đè phần sửa tay.${C_0}"
       menu_ask "  ▸ Nhấn Enter để mở (gõ h = huỷ): "
       case ${MENU_ANS,,} in h|huy|huỷ) echo "  Đã huỷ"; return 0 ;; esac
       xray_edit_run "$conf" "$edname" ;;
    2) xray_restore_run "$conf" ;;
    *) ;;
  esac
  return 0
}
menu_diag() {
  menu_need_node || return 0
  echo "  Chẩn đoán: bật nhật ký chi tiết của Xray và nginx trong lúc bạn test trên app, rồi tóm tắt."
  echo "  ${C_Y}Xray khởi động lại 2 lần (lúc bắt đầu và kết thúc), kết nối đang chạy bị ngắt vài giây.${C_0}"
  menu_ask "  ▸ Gõ y để bắt đầu (Enter = huỷ): "
  case ${MENU_ANS,,} in y|yes) ;; *) echo "  Đã huỷ"; return 0 ;; esac
  local dlog=/var/log/xray/neko-diag.log nlog=/var/log/nginx/error.log alog=/var/log/nginx/neko-diag.log
  local sw=/etc/nginx/conf.d/neko-diag.conf nsize=0 u out n_ok n_err n_eof n_wsf ngx=0 nx=0
  out=/root/neko-diag-$(date +%Y%m%d-%H%M%S).txt
  mkdir -p /var/log/xray
  u=$(systemctl show -p User --value xray 2>/dev/null || true); [ -n "$u" ] || u=root
  install -m 644 /dev/null "$dlog"; chown "$u" "$dlog" 2>/dev/null || true
  DIAG_BAK=$CONF.bak-diag
  cp -a "$CONF" "$DIAG_BAK"
  if ! python3 -c 'import json,sys
c=json.load(open(sys.argv[1])); l=c.setdefault("log",{})
l["loglevel"]="info"; l["error"]=sys.argv[2]
json.dump(c,open(sys.argv[1],"w"),indent=2)' "$CONF" "$dlog" || ! xray run -test -c "$CONF" >/dev/null 2>&1; then
    mv -f "$DIAG_BAK" "$CONF"; DIAG_BAK=""
    echo "  ${C_R}✗${C_0} Không bật được nhật ký chi tiết, giữ nguyên cấu hình"; return 0
  fi
  if [ -f "$nlog" ]; then nsize=$(stat -c %s "$nlog" 2>/dev/null || echo 0); fi
  if [ -f "$sw" ] && menu_uses_nginx; then
    : > "$alog"; chown www-data "$alog" 2>/dev/null || true
    printf 'map $host $neko_diag { default 1; }\n' > "$sw"
    if nginx -t >/dev/null 2>&1 && systemctl reload nginx; then ngx=1
    else printf 'map $host $neko_diag { default 0; }\n' > "$sw"; fi
  fi
  systemctl restart xray || true
  sleep 1
  if [ "$(systemctl is-active xray 2>/dev/null || true)" != active ]; then
    mv -f "$DIAG_BAK" "$CONF"; DIAG_BAK=""; systemctl restart xray || true
    diag_ngx_off "$ngx"
    echo "  ${C_R}✗${C_0} Xray không chạy được với nhật ký chi tiết, đã trả lại cấu hình cũ"; return 0
  fi
  echo "  ${C_G}✔${C_0} Đã bật nhật ký chi tiết."
  echo "  Bây giờ mở app: test Real delay 2-3 lần và thử kết nối các cấu hình bị timeout."
  menu_ask "  ▸ Làm xong thì nhấn Enter để dừng và xem kết quả: "
  mv -f "$DIAG_BAK" "$CONF"; DIAG_BAK=""
  diag_ngx_off "$ngx"
  systemctl restart xray || true
  {
    echo "neko-diag $(date '+%F %T') - neko-setup v$VERSION - $(xray version 2>/dev/null | head -1)"
    echo "== Xray"; cat "$dlog"
    echo "== nginx error.log"; if [ -f "$nlog" ]; then tail -c +$((nsize + 1)) "$nlog"; fi
    echo "== nginx (Cloudflare/CloudFront -> VPS)"; if [ "$ngx" = 1 ]; then cat "$alog"; fi
  } > "$out" 2>/dev/null
  chmod 600 "$out"; rm -f "$dlog"; : > "$alog" 2>/dev/null || true
  n_ok=$(grep -c 'proxy/vless/inbound: received request' "$out" || true)
  n_err=$(diag_errors "$out" | wc -l)
  n_eof=$(grep -cE 'handshake failed > (EOF|unexpected EOF)$' "$out" || true)
  n_wsf=$(grep -cE 'handshake failed > websocket:' "$out" || true)
  echo
  echo "  Kết nối VLESS tới được VPS (bắt tay thành công): ${C_B}$n_ok${C_0}"
  echo "  Lỗi ghi nhận trên VPS: ${C_B}$n_err${C_0}"
  if [ "$n_err" -gt 0 ]; then
    echo "  Các lỗi gặp nhiều nhất:"
    diag_errors "$out" | sed -E 's/^[0-9/]+ [0-9:.]+ //; s/\[[0-9]+\] //; s/^\[(error|warn|crit|alert)\] [0-9]+#[0-9]+: \*[0-9]+ //; s/, client: .*//; s/([0-9]{1,3}\.){3}[0-9]{1,3}(:[0-9]+)?/IP/g' \
      | cut -c1-160 | sort | uniq -c | sort -rn | head -8 | sed 's/^/   /'
  fi
  if [ "$ngx" = 1 ]; then
    echo "  Theo nginx (yêu cầu từ Cloudflare/CloudFront tới VPS):"
    sed -n '/^== nginx (Cloudflare/,$p' "$out" | diag_ngx_table
    nx=$(sed -n '/^== nginx (Cloudflare/,$p' "$out" | diag_ngx_table nopost)
  fi
  if [ "$n_eof" -gt 0 ]; then
    echo "  - ${C_B}handshake failed > EOF${C_0} ($n_eof): kết nối được mở nhưng bị đóng trước khi có dữ liệu VLESS."
    echo "    Không phải sai khoá. Thường do app bỏ cuộc vì chờ quá lâu (timeout), hoặc máy quét trên Internet dò cổng TCP trực tiếp."
    if [ "$ngx" = 1 ]; then
      echo "    Phiên XHTTP có tải xuống nhưng không có dữ liệu tải lên: ${C_B}$nx${C_0}."
      if [ "$nx" -gt 0 ]; then echo "    -> Khoảng $nx lỗi do dữ liệu chiều lên của XHTTP không tới được VPS (bị chặn/trễ trên đường đi)."; fi
      if [ "$n_eof" -gt "$nx" ]; then echo "    -> Khoảng $((n_eof - nx)) lỗi còn lại đến từ cổng trực tiếp (REALITY/TCP), thường là máy quét dò cổng, vô hại."; fi
    fi
  fi
  if [ "$n_wsf" -gt 0 ]; then
    echo "  - ${C_B}WebSocket đóng trước khi có dữ liệu${C_0} ($n_wsf): app bỏ cuộc vì chờ quá lâu, hoặc CDN không chuyển dữ liệu đầu (early data)."
    echo "    Nếu xảy ra nhiều ở cấu hình CloudFront 443, thử xoá ?ed=2048 khỏi path trong app."
  fi
  diag_hints "$out"
  if [ "$n_err" -eq 0 ]; then
    if [ "$n_ok" -eq 0 ]; then
      echo "  ${C_Y}Không có yêu cầu nào tới VPS trong lúc test: các lần timeout không đi tới được VPS.${C_0}"
    else
      echo "  ${C_G}Không có lỗi trên VPS.${C_0} Nếu app vẫn báo timeout, các yêu cầu đó không tới được VPS."
    fi
    echo "  Nguyên nhân nằm trên đường đi (address, nhà mạng, Cloudflare/CloudFront), không phải ở VPS."
  fi
  echo "  Nhật ký đầy đủ: $out"
  return 0
}
diag_ngx_off() {
  [ "$1" = 1 ] || return 0
  printf 'map $host $neko_diag { default 0; }\n' > /etc/nginx/conf.d/neko-diag.conf
  systemctl reload nginx || true
  return 0
}
diag_ngx_table() {
  awk -v mode="${1:-table}" '
    NF >= 7 && $1 ~ /^[0-9.]+$/ {
      k = $2 " " $3
      if ($6 == 101) { ws[k]++; keys[k] = 1; next }
      sid = ""
      if (match($5, /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/)) sid = substr($5, RSTART, RLENGTH)
      keys[k] = 1
      if ($6 >= 400) err[k]++
      if ($4 == "GET") { get[k]++; if (sid != "") g[k SUBSEP sid] = 1 }
      else if ($4 == "POST") { post[k]++; if (sid != "") pst[k SUBSEP sid] = 1 }
    }
    END {
      for (x in g) { split(x, a, SUBSEP); if (!(x in pst)) nop[a[1]]++ }
      total = 0
      for (k in keys) {
        total += nop[k] + 0
        if (mode == "table")
          printf "   %-28s WS %d | XHTTP: GET %d, POST %d, phiên không có tải lên %d, lỗi 4xx/5xx %d\n", k, ws[k] + 0, get[k] + 0, post[k] + 0, nop[k] + 0, err[k] + 0
      }
      if (mode == "nopost") print total + 0
      else if (length(keys) == 0) print "   (không có yêu cầu nào qua nginx)"
    }'
}
diag_errors() {
  grep -E 'inbound: connection ends|handshake failed|replay detected|expired ticket|invalid|failed to (open|dial|lookup|read|find|handle)|app/dns: .*fail|splithttp: .*(fail|err)|\[Warning\]|\[Error\]|\[(error|crit|alert)\]' "$1" \
    | awk '/handshake failed|replay detected|expired ticket/ { print; next }
           /core: Xray .* started|listening|close 1006|body closed by handler|context canceled|use of closed network connection|io: read\/write on closed pipe|SSL_do_handshake\(\) failed|client sent invalid|setrlimit/ { next }
           { print }' || true
}
diag_hints() {
  local f=$1
  if grep -q 'message authentication failed' "$f"; then echo "  - message authentication failed: app dùng link cũ/sai khoá VLESS Encryption. Nhập lại link mới (mục 2)."; fi
  if grep -q 'replay detected' "$f"; then echo "  - replay detected: dữ liệu bắt tay bị gửi lặp lại (mạng/CDN gửi lại), Xray chặn để chống tấn công."; fi
  if grep -q 'expired ticket' "$f"; then echo "  - expired ticket: bình thường ngay sau khi Xray khởi động lại, app tự bắt tay lại."; fi
  if grep -qiE 'invalid padding|x_padding' "$f"; then echo "  - padding: app không gửi xPaddingBytes như link, hãy nhập lại link mới."; fi
  if grep -qE 'app/dns: .*fail|failed to lookup' "$f"; then echo "  - DNS: VPS không phân giải được tên miền, kiểm tra mạng của VPS."; fi
  if grep -qE 'failed to (open|dial).*(timeout|refused|unreachable)' "$f"; then echo "  - VPS không kết nối được tới trang đích (mạng của VPS hoặc trang đích chặn)."; fi
  if grep -qE 'upstream (prematurely|timed out)|connect\(\) failed' "$f"; then echo "  - nginx không chuyển được yêu cầu tới Xray (Xray dừng hoặc đang khởi động lại)."; fi
  return 0
}
do_menu() {
  [ "$TTY_OK" = 1 ] || die "Cần terminal để dùng menu"
  local had=0 ns
  [ -x /usr/local/bin/nekomenu ] && had=1
  install_commands
  ns=$(self_path); [ -n "$ns" ] || ns=$0
  if [ "$had" = 0 ] && [ -x /usr/local/bin/nekomenu ]; then
    echo "  ${C_G}✔${C_0} Đã cài lệnh nekomenu: lần sau chỉ cần gõ nekomenu"; sleep 2
  fi
  while :; do
    menu_header
    menu_ask "  ▸ Nhập số thứ tự rồi Enter: "
    echo
    case $MENU_ANS in
      1) if command -v neko-check >/dev/null; then neko-check || true; else menu_need_node || true; fi ;;
      2) if [ -s "$LINKS" ]; then cat "$LINKS"; echo; echo "  ${C_D}(đã lưu ở $LINKS)${C_0}"; else menu_need_node && echo "  Không tìm thấy $LINKS"; fi ;;
      3) menu_uuid "$ns" ;;
      4) bash "$ns" --cert || true ;;
      5) if command -v neko-diag >/dev/null; then neko-diag || true; else menu_need_node || true; fi ;;
      6) menu_restart ;;
      7) if menu_need_node; then journalctl -u xray -n 50 --no-pager 2>&1 || true; fi ;;
      8) menu_diag ;;
      9) bash "$ns" || true ;;
      10) menu_update_xray ;;
      11) bash "$ns" --join || true ;;
      12) relaxed menu_heal || true ;;
      13) relaxed menu_net || true ;;
      14) relaxed agent_status || true ;;
      15) menu_ask "  ▸ Gỡ Neko Agent khỏi VPS này? VPS sẽ hiện 'mất kết nối' trên panel. Gõ y để gỡ: "
          case ${MENU_ANS,,} in y|yes) relaxed agent_uninstall || true ;; *) echo "  Đã huỷ" ;; esac ;;
      16) relaxed net_quality || true ;;
      17) if bash "$ns" --update; then
            echo; echo "  Mở lại menu bằng bản mới..."; sleep 2; exec bash "$SHARE/neko-setup.sh" --menu
          fi ;;
      18) relaxed do_clean || true ;;
      19) relaxed do_ipcheck 60 || true ;;
      21) relaxed menu_xray_view || true ;;
      22) relaxed menu_xray_edit || true ;;
      20) bash "$ns" --uninstall || true
          if [ ! -f "$CONF" ] && [ ! -e "$SHARE/neko-setup.sh" ]; then echo "  Đã gỡ xong, thoát menu."; exit 0; fi ;;
      0|q|Q) exit 0 ;;
      "") continue ;;
      *) echo "  ${C_R}✗ Chỉ nhập số từ 0 đến 22${C_0}"; sleep 1; continue ;;
    esac
    menu_pause
  done
}

main() {
  parse_args "$@"
  [ "$(id -u)" = 0 ] || die "Hãy chạy bằng root (sudo bash $0)"
  (: </dev/tty) 2>/dev/null && TTY_OK=1
  load_state_defaults
  case $MODE in
    uninstall) do_uninstall; exit 0 ;;
    newuuid)   do_new_uuid;  exit 0 ;;
    cert)      do_cert;      exit 0 ;;
    menu)      do_menu;      exit 0 ;;
    join)      J_YES=$ASSUME_YES; install_commands >/dev/null 2>&1 || true; if relaxed do_join; then exit 0; else exit 1; fi ;;
    heal)      relaxed do_heal "${HEAL_MODE:-now}"; exit 0 ;;
    net)       if [ ${#NET_ARGS[@]} -gt 0 ]; then
                 if relaxed net_cli "${NET_ARGS[@]}"; then exit 0; else exit 1; fi
               fi
               [ "$TTY_OK" = 1 ] || die "Cần terminal (hoặc dùng: neko-net help)"; relaxed menu_net; exit 0 ;;
    update)    if relaxed do_self_update; then exit 0; else exit 1; fi ;;
    postupdate) relaxed do_post_update; exit 0 ;;
    clean)     relaxed do_clean; exit 0 ;;
    ipcheck)   relaxed do_ipcheck "${IPCHECK_SEC:-60}"; exit 0 ;;
    netauto)   relaxed net_apply_auto; exit 0 ;;
    netboot)   relaxed net_runtime; exit 0 ;;
    agentstatus) relaxed agent_status; exit 0 ;;
    agentuninstall) relaxed agent_uninstall; exit 0 ;;
  esac
  WARN_FILE=$(mktemp)
  [[ $VLESS_ENC =~ ^[01]$ ]] || die "NEKO_VLESS_ENC chỉ nhận 0 hoặc 1"
  [[ $CONN_IDLE =~ ^[0-9]+$ ]] && [ "$CONN_IDLE" -ge 60 ] || die "NEKO_CONN_IDLE phải là số giây, ít nhất 60"
  [[ $WS_ED =~ ^[0-9]+$ ]] && [ "$WS_ED" -le 8192 ] || die "NEKO_WS_ED phải là số từ 0 đến 8192"
  pad_ok "$VLESS_PAD" || die "NEKO_VLESS_PAD không hợp lệ (ví dụ 100-111-555, hoặc default)"
  [[ $BLOCK_QUIC =~ ^[01]$ ]] || die "NEKO_BLOCK_QUIC chỉ nhận 0 hoặc 1"
  need_openssl

  if [ -n "$CONFIG_FILE" ]; then load_config "$CONFIG_FILE"
  elif [ -f "$SAVED" ]; then load_config "$SAVED"; fi

  if [ "$ASSUME_YES" = 1 ]; then
    [ -n "$CONFIG_FILE" ] || die "-y cần đi kèm -c file.conf"
    local id any=0
    for id in "${CFG_IDS[@]}"; do enabled "$id" && any=1; done
    [ "$any" = 1 ] || for id in "${CFG_IDS[@]}"; do printf -v "EN_${id^^}" 1; done
    validate_all || die "Cấu hình không hợp lệ, xem lỗi ở trên"
    cert_coverage_check
  else
    [ "$TTY_OK" = 1 ] || die "Không có terminal để nhập. Dùng: bash $0 -c file.conf -y"
    PUBLIC_IP=$(detect_ip)
    echo "${C_B}neko-setup v$VERSION${C_0} — cài node VLESS đa giao thức"
    if [ -f "$CONF" ] && [ ! -f "$SAVED" ] && [ ! -f "$STATE" ]; then
      echo "${C_Y}VPS đang có cấu hình Xray không do neko-setup tạo ($CONF).${C_0}"
      echo "Cài đặt sẽ thay toàn bộ inbound bằng các cấu hình của neko-setup (bản cũ được sao lưu)."
      [ ! -f "$AGENT_ENV" ] || echo "VPS đang ở trên Neko Panel: tên cổng đổi thì phải phân loại lại cấu hình trên panel."
      local go; read -r -p "Gõ y để tiếp tục, Enter để huỷ: " go </dev/tty || go=""
      case ${go,,} in y|yes) ;; *) echo "Đã huỷ, chưa thay đổi gì."; exit 0 ;; esac
    fi
    echo "${C_D}Enter để chấp nhận giá trị mặc định/giá trị đang có trong [ ].${C_0}"
    setup_cert 0 || true
    pause_after_paste
    while :; do
      collect_inputs
      if has_nginx && ! cert_ok; then
        echo; echo "  ${C_Y}Các cấu hình 1-5 cần Origin Certificate, hãy dán chứng chỉ (hoặc chỉ chọn cấu hình 6, 7).${C_0}"
        setup_cert 0 || true
        pause_after_paste
      fi
      if ! validate_all; then
        echo; echo "Vui lòng nhập lại. Lỗi trùng cổng/trùng tên miền hoặc cổng sai cần chọn chế độ 2 (Tuỳ chỉnh) để sửa."; continue
      fi
      show_summary
      local yn; read -r -p $'\nÁp dụng cấu hình này? [y = bắt đầu cài / n = nhập lại / q = thoát]: ' yn </dev/tty
      case ${yn,,} in
        y|yes) break ;;
        q|quit)
          if [ "$CERT_PASTED" != 0 ]; then echo "Đã huỷ. Origin Certificate vừa dán vẫn được lưu ở $CERT_FILE, ngoài ra chưa thay đổi gì."
          else echo "Đã huỷ, chưa thay đổi gì."; fi
          exit 0 ;;
        *) continue ;;
      esac
    done
  fi
  save_config
  compute_routes
  run_installation
  print_result
}

main "$@"
