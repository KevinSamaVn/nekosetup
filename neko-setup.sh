#!/usr/bin/env bash
set -Eeuo pipefail
trap 'echo "Lỗi ở dòng $LINENO (lệnh: $BASH_COMMAND)" >&2' ERR

VERSION="7.4"

XDIR=/usr/local/etc/xray
CONF=$XDIR/config.json
ENVF=/root/neko-secrets.env
SAVED=/root/neko-setup.conf
LINKS=/root/neko-links.txt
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

ASSUME_YES=0; CONFIG_FILE=""; TTY_OK=0; QUICK=1; PUBLIC_IP=""; MODE="install"; ARG_UUID=""
STATE=/etc/neko-setup.state
SHARE=/usr/local/share/neko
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
  bash neko-setup.sh -h                       xem trợ giúp

Sau khi cài có sẵn lệnh: nekomenu, neko-check, neko-diag, neko-cert, neko-uuid, neko-uninstall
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
  field WS_ADDR addr "Address" "Tên miền/IP app kết nối tới" "vnpt.nekotunnel.shop"
  field WS_PORT wsport "Port" "Cổng nginx lắng nghe và cũng là cổng trong link" "443"
  field WS_HOST host "WebSocket Host" "Tên miền đã bật Cloudflare Proxy (mây CAM) và trỏ về IP VPS"
  field WS_PATH path "WebSocket Path" "Đường dẫn WebSocket" "/nekopat"
  field WS_SNI host "SNI" "Để trống = dùng luôn WebSocket Host" "$WS_HOST"
  field WS_NAME name "Tên cấu hình" "Tên hiện trong app (phần sau dấu # của link)" "$(default_name ws)"
}
collect_xq() {
  cfg_header 4 "$(cfg_name xq)"
  field XQ_ADDR addr "Address" "Tên miền/IP app kết nối tới" "vnpt.nekotunnel.shop"
  field XQ_PORT wsport "Port" "Cổng trong link. Cloudflare chỉ nhận HTTP/3 (QUIC) ở cổng 443, nên phải là 443" "443"
  field XQ_HOST host "XHTTP Host" "Tên miền đã bật Cloudflare Proxy (mây CAM). Có thể trùng host WS, nginx tách theo path"
  field XQ_PATH path "XHTTP Path" "Đường dẫn XHTTP" "/nekopat"
  field XQ_SNI host "SNI" "Để trống = dùng luôn XHTTP Host" "$XQ_HOST"
  field XQ_NAME name "Tên cấu hình" "Tên hiện trong app (phần sau dấu # của link)" "$(default_name xq)"
  hint "App nói HTTP/3 (QUIC) với Cloudflare, chế độ packet-up. Cloudflare: bật Speed > Settings > HTTP/3. VPS không cần mở UDP"
}
collect_xa() {
  cfg_header 5 "$(cfg_name xa)"
  field XA_ADDR addr "Address" "Tên miền/IP app kết nối tới" "vnpt.nekotunnel.shop"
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
    curl -fsSL -o /tmp/xray-install.sh https://github.com/XTLS/Xray-install/raw/main/install-release.sh
    bash /tmp/xray-install.sh install
    rm -f /tmp/xray-install.sh
    command -v xray >/dev/null || die "Cài Xray thất bại"
  fi
  xray version | sed -n 1p
  mkdir -p "$XDIR"
  if [ ! -f "$ENVF" ]; then
    local u
    u=$(python3 -c 'import json,sys
for i in json.load(open(sys.argv[1]))["inbounds"]:
    if i.get("protocol")=="vless": print(i["settings"]["clients"][0]["id"]); break' "$CONF" 2>/dev/null || true)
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
  if ! grep -qs '^set_real_ip_from' /etc/nginx/cloudflare.conf; then
    local cfips u re_net='^[0-9a-fA-F:.]+/[0-9]+$'
    cfips=$(for u in ips-v4 ips-v6; do curl -fsS -m 10 "https://www.cloudflare.com/$u" 2>/dev/null || true; echo; done)
    grep -qE "$re_net" <<< "$cfips" || { echo "Không tải được danh sách IP Cloudflare, dùng danh sách có sẵn"; cfips=$CF_IPS_BUILTIN; }
    { grep -E "$re_net" <<< "$cfips" | awk '{print "set_real_ip_from "$1";"}' || true
      echo "real_ip_header CF-Connecting-IP;"; } > /etc/nginx/cloudflare.conf
  fi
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
  local behind='"sockopt": { "trustedXForwardedFor": ["X-Real-IP"] }'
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
  local joined="" n=0 quic_rule=""
  for p in "${INB[@]}"; do [ "$n" = 0 ] || joined+=","$'\n'; joined+="    $p"; n=$((n+1)); done
  if [ "$BLOCK_QUIC" = 1 ]; then quic_rule=',
      { "type": "field", "network": "udp", "port": "443", "outboundTag": "block" }'; fi
  cat > "$XDIR/config.new.json" << XRAYEOF
{
  "log": { "loglevel": "warning", "access": "none" },
  "policy": {
    "levels": { "0": { "handshake": 8, "connIdle": $CONN_IDLE } }
  },
  "dns": {
    "servers": ["1.1.1.1", "8.8.8.8", "localhost"],
    "queryStrategy": "UseIPv4",
    "enableParallelQuery": true,
    "serveStale": true,
    "serveExpiredTTL": 600
  },
  "inbounds": [
$joined
  ],
  "outbounds": [
    { "tag": "direct", "protocol": "freedom", "streamSettings": { "sockopt": { "domainStrategy": "UseIPv4" } } },
    { "tag": "block", "protocol": "blackhole" }
  ],
  "routing": {
    "domainStrategy": "AsIs",
    "rules": [
      { "type": "field", "ip": ["geoip:private"], "outboundTag": "block" },
      { "type": "field", "protocol": ["bittorrent"], "outboundTag": "block" }$quic_rule
    ]
  }
}
XRAYEOF
  echo "Đã tạo $n inbound"
}

listen_ports() {
  local ports=()
  has_nginx && ports+=(80 443)
  enabled ws && ports+=("$WS_PORT"); enabled xa && ports+=("$XA_PORT"); enabled xq && ports+=("$XQ_PORT")
  enabled re && ports+=("$RE_PORT"); enabled tcp && ports+=("$TCP_PORT")
  printf '%s\n' "${ports[@]}" | awk '!s[$0]++' | tr '\n' ' '
}

stage_network_firewall() {
  modprobe tcp_bbr 2>/dev/null || true
  modprobe nf_conntrack 2>/dev/null || true
  echo nf_conntrack > /etc/modules-load.d/neko.conf
  echo "options nf_conntrack hashsize=65536" > /etc/modprobe.d/neko-conntrack.conf
  [ -w /sys/module/nf_conntrack/parameters/hashsize ] && echo 65536 > /sys/module/nf_conntrack/parameters/hashsize 2>/dev/null || true
  cat > /etc/sysctl.d/99-neko.conf << 'SYSEOF'
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
net.core.rmem_max = 33554432
net.core.wmem_max = 33554432
net.ipv4.tcp_rmem = 4096 131072 33554432
net.ipv4.tcp_wmem = 4096 65536 33554432
net.ipv4.tcp_notsent_lowat = 16384
net.ipv4.tcp_fastopen = 3
net.core.somaxconn = 65535
net.core.netdev_max_backlog = 16384
net.ipv4.tcp_max_syn_backlog = 16384
net.ipv4.ip_local_port_range = 10240 65535
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_max_tw_buckets = 262144
net.ipv4.tcp_keepalive_time = 300
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 5
fs.file-max = 2097152
fs.nr_open = 2097152
net.netfilter.nf_conntrack_max = 262144
net.netfilter.nf_conntrack_tcp_timeout_established = 7200
SYSEOF
  sysctl -e --system >/dev/null 2>&1 || true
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
    for p in 8388/tcp 8388/udp 443/udp; do ufw delete allow "$p" >/dev/null 2>&1 || true; done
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
echo "== Tối ưu hệ thống"
for k in net.ipv4.tcp_congestion_control:bbr net.core.default_qdisc:fq net.ipv4.tcp_slow_start_after_idle:0 net.ipv4.tcp_mtu_probing:1 net.ipv4.tcp_notsent_lowat:16384 net.ipv4.tcp_fastopen:3 net.core.somaxconn:65535; do
  chk "${k%%:*}" "${k##*:}" "$(sysctl -n "${k%%:*}" 2>/dev/null)"
done
CHECKEOF
  chmod +x /usr/local/bin/neko-check
}
install_commands() {
  mkdir -p "$SHARE"
  local self; self=$(readlink -f "$0" 2>/dev/null || true)
  if [ -f "$self" ] && [[ $self != /dev/* && $self != /proc/* && $self != "$SHARE/neko-setup.sh" ]]; then install -m 755 "$self" "$SHARE/neko-setup.sh"; fi
  local c f
  for c in "neko-uuid:--new-uuid" "neko-uninstall:--uninstall" "neko-cert:--cert" "nekomenu:--menu"; do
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

stage_links() {
  load_secrets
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
  run_stage "Tạo các inbound VLESS"                   stage_configure_xray
  run_stage "Áp dụng cài đặt mạng, tường lửa, công cụ" stage_network_tools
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
    - Tối ưu hệ thống (sysctl, giới hạn file, drop-in systemd)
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
    if curl -fsSL -o /tmp/xray-install.sh https://github.com/XTLS/Xray-install/raw/main/install-release.sh; then
      bash /tmp/xray-install.sh remove --purge >/dev/null 2>&1; rm -f /tmp/xray-install.sh
    else warn "Không tải được trình gỡ Xray chính thức, Xray vẫn còn trên máy"; fi
  else
    systemctl disable xray 2>/dev/null
  fi
  rm -f "$CONF" "$XDIR/config.new.json" "$CONF".bak-* "$ENVF".bak-*
  rm -f /etc/sysctl.d/99-neko.conf /etc/modules-load.d/neko.conf /etc/modprobe.d/neko-conntrack.conf /etc/security/limits.d/99-neko.conf \
        /etc/systemd/system/xray.service.d/neko-limits.conf /etc/systemd/system/nginx.service.d/neko-limits.conf
  rmdir /etc/systemd/system/xray.service.d /etc/systemd/system/nginx.service.d 2>/dev/null
  systemctl daemon-reload 2>/dev/null; sysctl --system >/dev/null 2>&1
  local p
  if command -v ufw >/dev/null; then for p in $(state_get UFW_PORTS); do ufw delete allow "$p/tcp" >/dev/null 2>&1; done; fi
  rm -f "$ENVF" "$SAVED" "$LINKS" "$STATE" /root/nginx-vpn.bak-* /root/nginx.conf.orig "$LOG" /tmp/neko-setup.log /etc/neko-check.conf \
        /usr/local/bin/neko-check /usr/local/bin/neko-diag /usr/local/bin/neko-uuid /usr/local/bin/neko-uninstall /usr/local/bin/neko-cert \
        /usr/local/bin/nekomenu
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

parse_args() {
  while [ $# -gt 0 ]; do
    case $1 in
      -c|--config) [ $# -ge 2 ] || die "$1 cần tên file"; CONFIG_FILE=$2; shift ;;
      -y|--yes)    ASSUME_YES=1 ;;
      --uninstall|-u) MODE=uninstall ;;
      --new-uuid)  MODE=newuuid; if [ $# -ge 2 ] && [[ $2 != -* ]]; then ARG_UUID=$2; shift; fi ;;
      --cert)      MODE=cert ;;
      --menu)      MODE=menu ;;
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
  local xv n=0
  printf '\033[H\033[2J'
  echo "${C_B}${C_C}==================== NEKO MENU ====================${C_0}"
  echo "  ${C_D}neko-setup v$VERSION${C_0}"
  if [ -f "$CONF" ]; then
    xv=$(xray version 2>/dev/null | head -1 | awk '{print $2}' || true)
    [ -s "$LINKS" ] && n=$(grep -c '^vless://' "$LINKS" || true)
    echo "  Xray  : $(menu_svc xray)${xv:+  ${C_D}(Xray $xv)${C_0}}"
    if menu_uses_nginx; then echo "  nginx : $(menu_svc nginx)"; fi
    echo "  Link  : $n cấu hình"
  else
    echo "  ${C_Y}VPS chưa có node do neko-setup cài. Chọn 9 để cài.${C_0}"
  fi
  echo "${C_C}---------------------------------------------------${C_0}"
  cat << MENU
   1) Kiểm tra các đường
   2) Xem link VLESS
   3) Đổi UUID tất cả cấu hình (áp dụng ngay)
   4) Đổi Origin Certificate
   5) Xem kết nối và tải
   6) Khởi động lại Xray và nginx
   7) Xem nhật ký Xray (50 dòng cuối)
   8) Chẩn đoán lỗi kết nối (ghi nhật ký khi test trên app)
   9) Thay đổi cấu hình / cài lại
  10) Cập nhật Xray-core lên bản mới nhất
  11) Gỡ toàn bộ
   0) Thoát
MENU
  echo "${C_C}===================================================${C_0}"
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
l["loglevel"]="info"; l["error"]=sys.argv[2]; l["access"]="none"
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
  if [ -f "$CONF" ]; then install_commands; fi
  ns=$SHARE/neko-setup.sh
  [ -x "$ns" ] || ns=$(readlink -f "$0" 2>/dev/null || echo "$0")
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
      11) bash "$ns" --uninstall || true
          if [ ! -f "$CONF" ] && [ ! -e "$SHARE/neko-setup.sh" ]; then echo "  Đã gỡ xong, thoát menu."; exit 0; fi ;;
      0|q|Q) exit 0 ;;
      "") continue ;;
      *) echo "  ${C_R}✗ Chỉ nhập số từ 0 đến 11${C_0}"; sleep 1; continue ;;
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
