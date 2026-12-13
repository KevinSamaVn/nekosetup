#!/usr/bin/env bash
# =============================================================================
# neko-setup v6 — dựng node Xray đa giao thức trên VPS Ubuntu/Debian
#
# 7 cấu hình VLESS độc lập (cả 7 đều dùng VLESS Encryption), tự chọn cái nào cần cài:
#   1) VLESS WEBSOCKET 80 ENCRYPTION CLOUDFRONT
#   2) VLESS WEBSOCKET 443 ENCRYPTION TLS CLOUDFRONT
#   3) VLESS WEBSOCKET 443 ENCRYPTION TLS CLOUDFLARE PROXY
#   4) VLESS XHTTP 443 ENCRYPTION QUIC TLS PACKET-UP CLOUDFLARE PROXY
#   5) VLESS XHTTP 8443 ENCRYPTION TLS CLOUDFLARE PROXY
#   6) VLESS XHTTP 2443 ENCRYPTION REALITY
#   7) VLESS TCP 2053 ENCRYPTION
# Kèm: nginx + trang mạo danh, tối ưu giữ kết nối lâu dài, neko-check / neko-diag.
#
# Cách dùng:
#   sudo bash neko-setup.sh                 # chọn cấu hình, nhập thông tin, xem lại rồi mới cài
#   sudo bash neko-setup.sh -c file.conf    # nạp giá trị từ file (làm gợi ý)
#   sudo bash neko-setup.sh -c file.conf -y # không hỏi, cài luôn (tự động hoá)
#   sudo bash neko-setup.sh --new-uuid [UUID]  # đổi UUID của tất cả link, in link mới ngay
#   sudo bash neko-setup.sh --uninstall        # gỡ toàn bộ những gì script đã cài (hỏi xác nhận)
#   bash neko-setup.sh -h                   # xem trợ giúp
# Sau khi cài có sẵn lệnh: neko-uuid, neko-uninstall, neko-check, neko-diag
#
# Yêu cầu: root; Cloudflare Origin cert nếu dùng cấu hình qua nginx
#          (/etc/ssl/cloudflare/origin.pem + origin.key, đổi bằng NEKO_CERT_FILE / NEKO_KEY_FILE).
#          Xray sẽ được tự cài nếu chưa có.
# =============================================================================
set -Eeuo pipefail
trap 'echo "Lỗi ở dòng $LINENO (lệnh: $BASH_COMMAND)" >&2' ERR

VERSION="6.0"

# ----------------------------- Hằng số hệ thống ------------------------------
XDIR=/usr/local/etc/xray
CONF=$XDIR/config.json
ENVF=/root/neko-secrets.env          # UUID + khoá (giữ nguyên khi chạy lại)
SAVED=/root/neko-setup.conf          # giá trị đã nhập (làm gợi ý cho lần chạy sau)
LINKS=/root/neko-links.txt
DECOY=/var/www/decoy
LOG=${NEKO_LOG:-/var/log/neko-setup.log}
CERT_FILE=${NEKO_CERT_FILE:-/etc/ssl/cloudflare/origin.pem}
KEY_FILE=${NEKO_KEY_FILE:-/etc/ssl/cloudflare/origin.key}
VLESS_ENC=${NEKO_VLESS_ENC:-1}       # 1 = bật VLESS Encryption cho cả 7 cấu hình (0 = tắt hết)
CONN_IDLE=${NEKO_CONN_IDLE:-1800}    # giây giữ một kết nối không có dữ liệu (mặc định của Xray là 300)
XPAD="100-1000"                      # xPaddingBytes của các cấu hình XHTTP (server và link phải khớp nhau)
STAMP=$(date +%Y%m%d-%H%M%S)

# Cổng nội bộ 127.0.0.1 giữa nginx và Xray (10000-10199 được giữ riêng)
PORT_XA=10001; PORT_XQ=10005; PORT_WS_BASE=10100
CF_HTTPS_PORTS=" 443 2053 2083 2087 2096 8443 "   # cổng HTTPS Cloudflare Proxy hỗ trợ

# ------------------------------ Bảng cấu hình --------------------------------
# Mỗi khoá có kiểu kiểm tra: flag|host|addr|path|tpath|port|lport|wsport|target|name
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
# Tên mặc định của từng cấu hình (theo cổng đang chọn); cũng là tên hiện trong app (phần sau dấu # của link)
default_name() {
  local e=" ENCRYPTION"; [ "$VLESS_ENC" = 1 ] || e=""
  case $1 in
    cf80)  echo "VLESS WEBSOCKET ${CF80_PORT:-80}$e CLOUDFRONT" ;;
    cf443) echo "VLESS WEBSOCKET ${CF443_PORT:-443}$e TLS CLOUDFRONT" ;;
    ws)    echo "VLESS WEBSOCKET ${WS_PORT:-443}$e TLS CLOUDFLARE PROXY" ;;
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
STATE=/etc/neko-setup.state          # ghi lại những gì script đã tự cài (để gỡ đúng)
SHARE=/usr/local/share/neko
IS_TTY=0; [ -t 1 ] && IS_TTY=1
WARN_FILE=""

# =============================================================================
# Tiện ích hiển thị
# =============================================================================
if [ "$IS_TTY" = 1 ]; then C_B=$'\e[1m'; C_G=$'\e[32m'; C_R=$'\e[31m'; C_Y=$'\e[33m'; C_D=$'\e[2m'; C_C=$'\e[36m'; C_0=$'\e[0m'
else C_B=""; C_G=""; C_R=""; C_Y=""; C_D=""; C_C=""; C_0=""; fi
die()     { echo "${C_R}LỖI:${C_0} $*" >&2; exit 1; }
warn()    { echo "${C_Y}CẢNH BÁO:${C_0} $*" >&2; [ -z "$WARN_FILE" ] || echo "$*" >> "$WARN_FILE"; return 0; }
section() { printf '\n%s== %s ==%s\n' "$C_B" "$1" "$C_0"; }
hint()    { printf '      %s%s%s\n' "$C_D" "$1" "$C_0"; }
usage()   { awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1{exit}' "$0"; exit 0; }

# =============================================================================
# Kiểm tra và chuẩn hoá dữ liệu nhập
# =============================================================================
RE_DOMAIN='^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$'
RE_IPV4='^([0-9]{1,3}\.){3}[0-9]{1,3}$'

trim() { local v=$1; v=${v#"${v%%[![:space:]]*}"}; v=${v%"${v##*[![:space:]]}"}; printf '%s' "$v"; }

is_ipv4() {
  [[ $1 =~ $RE_IPV4 ]] || return 1
  local o x; IFS=. read -ra o <<< "$1"
  for x in "${o[@]}"; do [ "$((10#$x))" -le 255 ] || return 1; done
}

normalize() { # normalize KIỂU GIÁ_TRỊ
  case $1 in
    host|addr|target) printf '%s' "${2,,}" ;;
    path|tpath) local p=$2; while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do p=${p%/}; done; printf '%s' "$p" ;;
    *) printf '%s' "$2" ;;
  esac
}

validate() { # validate KIỂU GIÁ_TRỊ -> in lý do lỗi ra stdout nếu sai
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

# Kiểm tra giá trị của các cấu hình ĐÃ CHỌN và các ràng buộc chéo. Trả về 1 nếu có lỗi.
validate_all() {
  local id s var kind val msg bad=0 any=0
  for id in "${CFG_IDS[@]}"; do
    enabled "$id" || continue
    any=1
    for s in $(cfg_spec "$id"); do
      var=${s%%:*}; kind=${s##*:}; val=${!var:-}
      if [ -z "$val" ]; then
        [ "$kind" = name ] && continue   # tên để trống = dùng tên mặc định
        echo "  ${C_R}✗${C_0} [$(cfg_name "$id")] $var: chưa có giá trị"; bad=1; continue
      fi
      if ! msg=$(validate "$kind" "$val"); then echo "  ${C_R}✗${C_0} [$(cfg_name "$id")] $var=\"$val\": $msg"; bad=1; fi
    done
  done
  [ "$any" = 1 ] || { echo "  ${C_R}✗${C_0} Chưa chọn cấu hình VLESS nào"; return 1; }
  [ "$bad" = 0 ] || return 1

  # Các cổng mà máy chủ lắng nghe phải khác nhau
  local seen=" " ports=() p label
  enabled ws  && ports+=("WS_PORT:$WS_PORT")
  enabled xa  && ports+=("XA_PORT:$XA_PORT")
  # WS và XHTTP QUIC có thể cùng cổng 443 (nginx tách theo Host/path); các trường hợp khác không được trùng
  if enabled xq && ! { enabled ws && [ "$XQ_PORT" = 443 ] && [ "$WS_PORT" = 443 ]; }; then ports+=("XQ_PORT:$XQ_PORT"); fi
  enabled re  && ports+=("RE_PORT:$RE_PORT")
  enabled tcp && ports+=("TCP_PORT:$TCP_PORT")
  for p in "${ports[@]:-}"; do
    [ -n "$p" ] || continue
    label=${p%%:*}; val=${p##*:}
    if [[ $seen == *" $val "* ]]; then echo "  ${C_R}✗${C_0} Cổng $val bị dùng cho hai cấu hình khác nhau ($label)"; bad=1; fi
    seen+="$val "
  done
  # Host Cloudflare Proxy (mây cam) không được trùng tên miền của CloudFront (Origin phải để mây xám)
  local h id2 hv
  if has_cf; then
    for id2 in ws xq xa; do
      enabled "$id2" || continue
      hv="${id2^^}_HOST"
      for h in "$CF_ORIGIN" "$CF80_HOST" "$CF443_HOST"; do
        [ -z "$h" ] || [ "$h" != "${!hv}" ] || { echo "  ${C_R}✗${C_0} [$(cfg_name "$id2")] Host ${!hv} không được trùng Origin/Host của CloudFront (Origin để mây xám, host Cloudflare Proxy phải mây cam)"; bad=1; }
      done
    done
  fi
  if has_cf; then
    for h in "$CF80_HOST" "$CF443_HOST"; do
      [ -z "$h" ] || [ "$h" != "$CF_ORIGIN" ] || { echo "  ${C_R}✗${C_0} Host CloudFront ($h) không được trùng Origin"; bad=1; }
    done
  fi
  if enabled xq && [ "$XQ_PORT" != 443 ]; then
    echo "  ${C_R}✗${C_0} [$(cfg_name xq)] Port $XQ_PORT: Cloudflare chỉ nhận HTTP/3 (QUIC) ở cổng 443, hãy đặt 443"; bad=1
  fi
  # Cảnh báo (không chặn)
  for p in "ws:$WS_PORT" "xa:$XA_PORT" "xq:$XQ_PORT"; do
    enabled "${p%%:*}" || continue
    [[ $CF_HTTPS_PORTS == *" ${p##*:} "* ]] || warn "Cổng ${p##*:} (${p%%:*}) không nằm trong danh sách cổng HTTPS Cloudflare Proxy hỗ trợ (443, 2053, 2083, 2087, 2096, 8443)"
  done
  return $bad
}

# =============================================================================
# Nhập liệu tương tác
# =============================================================================
detect_ip() {
  local ip u
  for u in https://api.ipify.org https://ifconfig.me https://ipv4.icanhazip.com; do
    ip=$(curl -4 -fsS -m4 "$u" 2>/dev/null | tr -d '[:space:]') && is_ipv4 "$ip" && { echo "$ip"; return; }
  done
  ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="src"){print $(i+1); exit}}')
  is_ipv4 "${ip:-x}" && echo "$ip" || true
}

# field BIẾN KIỂU "Nhãn" "Giải thích" ["mặc định"]
# Ở chế độ Nhanh: ô đã có giá trị (hoặc có mặc định) được áp dụng luôn, chỉ hỏi ô còn trống.
field() {
  local var=$1 kind=$2 label=$3 desc=$4 def=${5:-} cur ans msg
  cur=${!var:-}; [ -n "$cur" ] || cur=$def
  cur=$(normalize "$kind" "$cur")
  if [ "$QUICK" = 1 ] && [ -n "$cur" ] && validate "$kind" "$cur" >/dev/null; then
    printf -v "$var" '%s' "$cur"
    local pad=$((25 - ${#label})); [ "$pad" -ge 1 ] || pad=1   # căn cột theo số ký tự (printf đếm byte, lệch với tiếng Việt)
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

cfg_header() { # cfg_header số "Tên"
  printf '\n  %s[%s] %s%s\n' "$C_B$C_G" "$1" "$2" "$C_0"
}

collect_cf80() {
  cfg_header 1 "$(cfg_name cf80)"
  field CF80_ADDR addr "Address" "Tên miền/IP app kết nối tới. Phải phân giải ra IP của CloudFront" "url.e.tiktok.com"
  field CF80_PORT port "Port" "Cổng kết nối của app (CloudFront nhận HTTP ở cổng 80)" "80"
  field CF80_HOST host "WebSocket Host" "Tên miền distribution bạn đã tạo, dạng dxxxx.cloudfront.net"
  field CF80_PATH path "WebSocket Path" "Đường dẫn WebSocket, phải khớp phía server" "/nekopat"
  field CF_ORIGIN host "Origin (dùng chung 2 cấu hình CloudFront)" "Tên miền đặt làm Origin trong CloudFront; phải trỏ về IP VPS này, nên để mây XÁM"
  field CF80_NAME name "Tên cấu hình" "Tên hiện trong app (phần sau dấu # của link)" "$(default_name cf80)"
}
collect_cf443() {
  cfg_header 2 "$(cfg_name cf443)"
  field CF443_ADDR addr "Address" "Tên miền/IP app kết nối tới. Phải phân giải ra IP của CloudFront" "url.e.tiktok.com"
  field CF443_PORT port "Port" "Cổng kết nối của app (CloudFront nhận HTTPS ở cổng 443)" "443"
  field CF443_HOST host "WebSocket Host" "Tên miền distribution bạn đã tạo, dạng dxxxx.cloudfront.net"
  field CF443_PATH path "WebSocket Path" "Đường dẫn WebSocket, phải khớp phía server" "/nekopat"
  field CF443_SNI host "SNI" "Để trống = dùng luôn WebSocket Host" "$CF443_HOST"
  field CF_ORIGIN host "Origin (dùng chung 2 cấu hình CloudFront)" "Tên miền đặt làm Origin trong CloudFront; phải trỏ về IP VPS này"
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
  section "Bước 1: chọn cấu hình VLESS cần cài"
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
    read -r -p "  ▸ Nhập số cấu hình cần cài, cách nhau bằng dấu phẩy (ví dụ 1,2,6), 'all' = tất cả, Enter = giữ như trên: " ans </dev/tty || die "Không đọc được dữ liệu nhập"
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
  section "Bước 2: chọn cách nhập thông tin"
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
  # Tên đang bằng tên mặc định thì xoá, để khi đổi cổng (nhập lại) tên mặc định đi theo cổng mới
  local id v
  for id in "${CFG_IDS[@]}"; do v="${id^^}_NAME"; [ "${!v:-}" != "$(default_name "$id")" ] || printf -v "$v" '%s' ""; done
  select_configs
  select_mode
  section "Bước 3: nhập thông tin từng cấu hình"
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
      xa)    echo "     address=$XA_ADDR  port=$XA_PORT  host=$XA_HOST  path=$XA_PATH  sni=$XA_SNI  alpn=h2  mode=packet-up" ;;
      re)    echo "     address=$RE_ADDR  port=$RE_PORT  host=$RE_HOST  path=$RE_PATH  sni=$RE_SNI  target=$RE_TARGET" ;;
      tcp)   echo "     address=$TCP_ADDR  port=$TCP_PORT  host=$TCP_HOST  path=$TCP_PATH" ;;
    esac
  done
  if [ "$VLESS_ENC" = 1 ]; then echo; echo "  ${C_D}Cả 7 cấu hình dùng VLESS Encryption; XHTTP thêm xPaddingBytes $XPAD.${C_0}"; fi
  # Cảnh báo sớm nếu address của CloudFront chưa phân giải được
  local a
  for a in $(enabled cf80 && echo "$CF80_ADDR"; enabled cf443 && echo "$CF443_ADDR"); do
    getent ahostsv4 "$a" >/dev/null 2>&1 || warn "$a chưa phân giải được từ VPS này, link CloudFront sẽ không chạy nếu tên này không trỏ tới IP CloudFront"
  done
  return 0
}

# =============================================================================
# Đọc / lưu cấu hình
# =============================================================================
load_config() { # chỉ nhận KHOÁ=GIÁ_TRỊ trong bảng KEYSPEC, không thực thi file
  local f=$1 line key val kind legacy=0
  [ -r "$f" ] || die "Không đọc được file cấu hình: $f"
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(trim "$line"); [[ -z $line || $line == \#* || $line != *=* ]] && continue
    key=${line%%=*}; val=${line#*=}; val=$(trim "$val")
    val=${val#\"}; val=${val%\"}; val=${val#\'}; val=${val%\'}
    # Bản v5: ô số 4 là stream-up (XS_*), nay là XHTTP QUIC (XQ_*); cổng không chuyển sang vì QUIC cần 443
    case $key in EN_XS) key=EN_XQ; legacy=1 ;; XS_ADDR|XS_HOST|XS_PATH|XS_SNI) key=XQ_${key#XS_} ;; esac
    kind=$(kind_of "$key"); [ -n "$kind" ] || continue
    printf -v "$key" '%s' "$(normalize "$kind" "$val")"
  done < "$f"
  if [ "$legacy" = 1 ] && [ -z "$XQ_PORT" ]; then XQ_PORT=443; fi
  return 0
}

save_config() {
  { echo "# Cấu hình neko-setup v$VERSION, tạo lúc $STAMP. Dùng lại: bash neko-setup.sh -c $SAVED"
    local s k v id
    for s in "${KEYSPEC[@]}"; do
      k=${s%%:*}; v=${!k:-}
      if [ "${s##*:}" = name ]; then id=${k%_NAME}; [ "$v" != "$(default_name "${id,,}")" ] || v=""; fi  # tên mặc định: để trống
      printf '%s="%s"\n' "$k" "$v"
    done; } > "$SAVED"
  chmod 600 "$SAVED"
}

# =============================================================================
# Đường đi WebSocket dùng chung: mỗi path WS khác nhau có một inbound riêng (cổng nội bộ riêng).
# =============================================================================
WS_PATHS=(); CF_HOSTS=()
uniq_add() { # uniq_add MẢNG GIÁ_TRỊ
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

# Mã hoá phần trăm từng byte (an toàn với tiếng Việt) cho tên cấu hình và tham số extra của link
urlenc() {
  local LC_ALL=C s=$1 out="" c i
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case $c in [A-Za-z0-9._~-]) out+=$c ;; *) printf -v c '%%%02X' "'$c"; out+=$c ;; esac
  done
  printf '%s' "$out"
}

# =============================================================================
# Ghi nhận thứ script đã cài (phục vụ gỡ cài đặt)
# =============================================================================
state_get() { [ -f "$STATE" ] || return 0; grep -m1 "^$1=" "$STATE" | cut -d= -f2- || true; }
state_once() { touch "$STATE"; grep -q "^$1=" "$STATE" 2>/dev/null || echo "$1=$2" >> "$STATE"; }
state_set()  { touch "$STATE"; sed -i "/^$1=/d" "$STATE"; echo "$1=$2" >> "$STATE"; }
state_add_port() { # state_add_port CỔNG: thêm vào danh sách cổng script đã mở trên ufw
  touch "$STATE"
  local cur; cur=$(state_get UFW_PORTS); [[ " $cur " == *" $1 "* ]] && return 0
  sed -i '/^UFW_PORTS=/d' "$STATE"; echo "UFW_PORTS=$(echo "$cur $1" | xargs)" >> "$STATE"
}

# =============================================================================
# Các giai đoạn cài đặt (mỗi hàm chạy trong run_stage, log ghi vào $LOG)
# =============================================================================
load_secrets() {
  # shellcheck disable=SC1090
  . "$ENVF"
  if [ "$VLESS_ENC" = 1 ]; then DEC=$ENC_DEC; ENCP=$ENC_ENC; else DEC=none; ENCP=none; fi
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
    [ -f "$CERT_FILE" ] && [ -f "$KEY_FILE" ] \
      || die "Thiếu Cloudflare Origin cert: $CERT_FILE / $KEY_FILE (đổi đường dẫn bằng NEKO_CERT_FILE, NEKO_KEY_FILE)"
  fi
  # Cổng đang bị chương trình khác chiếm (chỉ nginx/xray là chấp nhận được khi chạy lại)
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
    command -v xray >/dev/null || die "Cài Xray thất bại"
  fi
  xray version | sed -n 1p
  mkdir -p "$XDIR"
  # UUID, khoá REALITY và khoá VLESS Encryption: tạo một lần, các lần chạy sau giữ nguyên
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

# ----------------------------- nginx -----------------------------------------
ngx_ge() { # ngx_ge 1.19.7 -> đúng nếu nginx đang cài có phiên bản >= 1.19.7
  local v a b c x y z
  v=$(nginx -v 2>&1 | sed -n 's#.*nginx/\([0-9][0-9.]*\).*#\1#p')
  [ -n "$v" ] || return 1
  IFS=. read -r a b c <<< "$v"; IFS=. read -r x y z <<< "$1"
  [ $((10#${a:-0} * 1000000 + 10#${b:-0} * 1000 + 10#${c:-0})) -ge $((10#$x * 1000000 + 10#$y * 1000 + 10#$z)) ]
}

# Giữ kết nối Cloudflare/CloudFront -> nginx lâu hơn thời gian Cloudflare giữ (900 giây) để tránh lỗi 520
# và không ngắt sau một số yêu cầu (XHTTP packet-up gửi rất nhiều yêu cầu nhỏ).
ka_lines() {
  echo "    keepalive_timeout 1000s;"
  echo "    keepalive_requests 100000;"
  if [ "$NGX_OLD_H2" = 1 ]; then echo "    http2_idle_timeout 1000s;"; echo "    http2_max_requests 100000;"; fi
}

xh_location() { # xh_location PATH ID: chuyển XHTTP sang Xray qua kết nối giữ sẵn
  cat << EOF

    location $1/ {
        access_log off;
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
    echo "# Kết nối nginx -> Xray giữ sẵn cho XHTTP ($id)"
    echo "upstream neko_$id {"
    echo "    server 127.0.0.1:$(xh_port "$id");"
    echo "    keepalive 64;"
    if ngx_ge 1.15.3; then echo "    keepalive_requests 100000;"; echo "    keepalive_timeout 600s;"; fi
    echo "}"
  done
  echo
  echo '# Truy cập bằng IP hoặc tên lạ: hiện trang mạo danh'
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

  # XHTTP QUIC cùng cổng 443 và cùng host với WS thì gộp vào một server (tách theo path)
  local names=() xq_merge=0
  if enabled ws; then uniq_add names "$WS_HOST"; fi
  if has_cf; then uniq_add names "$CF_ORIGIN"; for h in "${CF_HOSTS[@]}"; do uniq_add names "$h"; done; fi
  if enabled xq && [ "$XQ_PORT" = 443 ] && [ "${#names[@]}" -gt 0 ] && [[ " ${names[*]} " == *" $XQ_HOST "* ]]; then xq_merge=1; fi

  if has_cf || enabled ws; then
    echo
    echo '# VLESS WS: cổng 80/443 (đường CloudFront) và cổng WS TLS (Cloudflare Proxy)'
    echo 'server {'
    echo '    listen 80;'
    echo '    listen 443 ssl http2;'
    if enabled ws && [ "$WS_PORT" != 443 ]; then echo "    listen $WS_PORT ssl http2;"; fi
    cat << EOF
    server_name ${names[*]};

    ssl_certificate     $CERT_FILE;
    ssl_certificate_key $KEY_FILE;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 1d;
    root $DECOY;
EOF
    ka_lines
    for p in "${WS_PATHS[@]}"; do
      cat << EOF

    location = $p {
        error_page 418 = @decoy;
        if (\$http_upgrade !~* "^websocket\$") { return 418; }
        access_log off;
        proxy_pass http://127.0.0.1:$(ws_port "$p");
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
    done
    if [ "$xq_merge" = 1 ]; then
      echo
      echo "    # XHTTP QUIC dùng chung cổng 443 và host với WS (tách theo path)"
      xh_location "$XQ_PATH" xq | sed 1d
    fi
    cat << 'EOF'

    location @decoy { try_files /index.html =404; }
    location / { try_files $uri /index.html; }
}
EOF
  fi

  # XHTTP: mỗi cấu hình một server riêng (trừ khi đã gộp ở trên)
  for id in xq xa; do
    enabled "$id" || continue
    if [ "$id" = xq ] && [ "$xq_merge" = 1 ]; then continue; fi
    local host port path title
    if [ "$id" = xa ]; then host=$XA_HOST; port=$XA_PORT; path=$XA_PATH; title="XHTTP HTTP/2"
    else                    host=$XQ_HOST; port=$XQ_PORT; path=$XQ_PATH; title="XHTTP QUIC (Cloudflare nói HTTP/2 hoặc HTTP/1.1 với VPS)"; fi
    cat << EOF

# VLESS $title: $port
server {
    listen $port ssl http2;
    server_name $host;

    ssl_certificate     $CERT_FILE;
    ssl_certificate_key $KEY_FILE;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 1d;
    root $DECOY;
EOF
    ka_lines
    xh_location "$path" "$id"
    cat << 'EOF'

    location / { try_files $uri /index.html; }
}
EOF
  done
}

stage_configure_nginx() {
  has_nginx || { echo "Không có cấu hình nào dùng nginx, bỏ qua"; return 0; }
  mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled /etc/ssl/private "$DECOY"
  [ -f /etc/nginx/sites-available/vpn ] && cp -a /etc/nginx/sites-available/vpn "/root/nginx-vpn.bak-$STAMP"
  [ -f /root/nginx.conf.orig ] || cp -a /etc/nginx/nginx.conf /root/nginx.conf.orig
  [ -f /etc/ssl/certs/default.crt ] || openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj /CN=default \
    -keyout /etc/ssl/private/default.key -out /etc/ssl/certs/default.crt 2>/dev/null
  if [ ! -f /etc/nginx/cloudflare.conf ]; then
    { for u in ips-v4 ips-v6; do curl -fsS "https://www.cloudflare.com/$u"; echo; done; } \
      | awk 'NF{print "set_real_ip_from "$1";"}' > /tmp/cf.conf
    echo "real_ip_header CF-Connecting-IP;" >> /tmp/cf.conf
    mv /tmp/cf.conf /etc/nginx/cloudflare.conf
  fi
  # Trang mạo danh (không ghi đè nếu bạn đã tự thay)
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
  printf 'server_tokens off;\nreset_timedout_connection on;\n' > /etc/nginx/conf.d/neko.conf
  gen_nginx_site > /etc/nginx/sites-available/vpn
  ln -sf /etc/nginx/sites-available/vpn /etc/nginx/sites-enabled/vpn
  rm -f /etc/nginx/sites-enabled/default
}

# ----------------------------- Xray ------------------------------------------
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
  # Sau nginx: lấy IP thật của người dùng. Kết nối thẳng: bật TCP keepalive để giữ đường qua NAT nhà mạng
  local behind='"sockopt": { "trustedXForwardedFor": ["X-Real-IP"] }'
  local direct='"sockopt": { "tcpKeepAliveIdle": 60, "tcpKeepAliveInterval": 30 }'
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
    if [ "$id" = xq ]; then xpath=$XQ_PATH; xmode=packet-up; else xpath=$XA_PATH; xmode=auto; fi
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
    # Nhận cả path đã nhập và "/" để link bị app làm mất path vẫn kết nối được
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
  local joined="" n=0
  for p in "${INB[@]}"; do [ "$n" = 0 ] || joined+=","$'\n'; joined+="    $p"; n=$((n+1)); done
  cat > "$XDIR/config.new.json" << XRAYEOF
{
  "log": { "loglevel": "warning", "access": "none" },
  "policy": {
    "levels": { "0": { "handshake": 8, "connIdle": $CONN_IDLE } }
  },
  "dns": { "servers": ["1.1.1.1", "8.8.8.8", "localhost"], "queryStrategy": "UseIPv4" },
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
      { "type": "field", "protocol": ["bittorrent"], "outboundTag": "block" }
    ]
  }
}
XRAYEOF
  echo "Đã tạo $n inbound"
}

# --------------------- Mạng, tường lửa, công cụ ------------------------------
listen_ports() { # các cổng TCP cần mở ra ngoài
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
# Thuật toán điều khiển tốc độ + hàng đợi
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mtu_probing = 1
# Bộ đệm TCP lớn hơn: giữ tốc độ ổn định khi đường truyền có độ trễ hoặc mất gói (dùng cùng BBR)
net.core.rmem_max = 33554432
net.core.wmem_max = 33554432
net.ipv4.tcp_rmem = 4096 131072 33554432
net.ipv4.tcp_wmem = 4096 65536 33554432
# Hàng đợi chấp nhận kết nối
net.core.somaxconn = 65535
net.core.netdev_max_backlog = 16384
net.ipv4.tcp_max_syn_backlog = 16384
# Cổng tạm cho kết nối nginx -> xray và xray -> internet
net.ipv4.ip_local_port_range = 10240 65535
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_max_tw_buckets = 262144
# Dọn kết nối chết sớm
net.ipv4.tcp_keepalive_time = 300
net.ipv4.tcp_keepalive_intvl = 30
net.ipv4.tcp_keepalive_probes = 5
# Số file mở tối đa của hệ thống
fs.file-max = 2097152
fs.nr_open = 2097152
# Bảng theo dõi kết nối (nếu tường lửa dùng conntrack)
net.netfilter.nf_conntrack_max = 262144
net.netfilter.nf_conntrack_tcp_timeout_established = 7200
SYSEOF
  sysctl -e --system >/dev/null 2>&1 || true
  mkdir -p /etc/systemd/system/xray.service.d /etc/systemd/system/nginx.service.d
  printf '[Service]\nLimitNOFILE=1048576\nLimitNPROC=65535\nTasksMax=infinity\n' > /etc/systemd/system/xray.service.d/neko-limits.conf
  printf '[Service]\nLimitNOFILE=1048576\n' > /etc/systemd/system/nginx.service.d/neko-limits.conf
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
  # Dọn dấu vết bản v1/v2 (Shadowsocks, Hysteria2); không đụng tới chứng chỉ của bạn
  rm -f /etc/letsencrypt/renewal-hooks/deploy/neko-xray.sh /etc/letsencrypt/renewal-hooks/deploy/neko-nginx.sh \
        "$XDIR/certs/hy.crt" "$XDIR/certs/hy.key"
  sed -i '/^SS_KEY=/d; /^HY_AUTH=/d' "$ENVF"
  return 0
}

write_tools() {
  # --- neko-check.conf: danh sách các đoạn đường cần kiểm tra ---
  local ws_tests="" cf_tests="" xh_tests="" dns="" cf_addrs="" ngx_ports="" xr_ports="" h
  enabled cf80  && { cf_tests+="$CF80_HOST|$CF80_PATH ";   cf_addrs+="$CF80_ADDR|$CF80_HOST ";   ws_tests+="$CF80_HOST|$CF80_PATH $CF_ORIGIN|$CF80_PATH "; dns+="$CF_ORIGIN "; }
  enabled cf443 && { cf_tests+="$CF443_HOST|$CF443_PATH "; cf_addrs+="$CF443_ADDR|$CF443_HOST "; ws_tests+="$CF443_HOST|$CF443_PATH $CF_ORIGIN|$CF443_PATH "; dns+="$CF_ORIGIN "; }
  enabled ws    && { ws_tests+="$WS_HOST|$WS_PATH "; dns+="$WS_HOST "; ngx_ports+="$WS_PORT "; }
  enabled xq    && { xh_tests+="xq|$XQ_HOST|$XQ_PORT|$XQ_PATH "; dns+="$XQ_HOST "; ngx_ports+="$XQ_PORT "; }
  enabled xa    && { xh_tests+="xa|$XA_HOST|$XA_PORT|$XA_PATH "; dns+="$XA_HOST "; ngx_ports+="$XA_PORT "; }
  enabled re    && { dns+="$RE_ADDR "; xr_ports+="$RE_PORT "; }
  enabled tcp   && { dns+="$TCP_ADDR "; xr_ports+="$TCP_PORT "; }
  has_nginx && ngx_ports="80 443 $ngx_ports"
  local d_origin=""; has_cf && d_origin=$CF_ORIGIN
  cat > /etc/neko-check.conf << CHECKCONF
WS_TESTS="$ws_tests"
CF_TESTS="$cf_tests"
CF_ADDRS="$cf_addrs"
DNS_HOSTS="$(printf '%s\n' $dns | awk '!s[$0]++' | tr '\n' ' ')"
NGX_PORTS="$(printf '%s\n' $ngx_ports | awk 'NF && !s[$0]++' | tr '\n' ' ')"
XRAY_PORTS="$xr_ports"
XH_TESTS="$xh_tests"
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
# Kiểm tra từng đoạn đường của các link. Chạy lại bất cứ lúc nào: neko-check
. /etc/neko-check.conf
UP=(-H 'Upgrade: websocket' -H 'Connection: Upgrade' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' -H 'Sec-WebSocket-Version: 13')
ok(){ printf '  [OK]   %s\n' "$1"; }
bad(){ printf '  [LỖI]  %s\n' "$1"; }
chk(){ if [ "$3" = "$2" ]; then ok "$1 ($3)"; else bad "$1: cần $2, nhận được ${3:-không có}"; fi; }
# curl trả 101 rồi treo đến hết giờ (exit 28) là bình thường, chỉ lấy mã HTTP
code(){ curl -s -m "$1" -o /dev/null -w '%{http_code}' "${@:2}" 2>/dev/null || true; }
echo "== Dịch vụ và cổng"
for s in xray nginx; do
  [ "$s" = nginx ] && [ -z "$NGX_PORTS" ] && continue
  [ "$(systemctl is-active $s 2>/dev/null)" = active ] && ok "$s đang chạy" || bad "$s không chạy"
done
for p in $NGX_PORTS $XRAY_PORTS; do [ -n "$(ss -Hltn "sport = :$p" 2>/dev/null)" ] && ok "TCP $p đang nghe" || bad "TCP $p không nghe"; done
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
  echo "== Address của link CloudFront"
  for t in $CF_ADDRS; do
    a=${t%%|*}; h=${t##*|}
    ip=$(getent ahostsv4 "$a" | awk 'NR==1{print $1}')
    if [ -z "$ip" ]; then bad "$a không phân giải được"
    else chk "$a ($ip) dẫn tới distribution $h" 200 "$(code 10 --resolve "$h:80:$ip" "http://$h/")"; fi
  done
fi
# XHTTP: Xray trả 400 cho yêu cầu thử (không có padding), nghĩa là yêu cầu đã đi tới được Xray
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
for k in net.ipv4.tcp_congestion_control:bbr net.core.default_qdisc:fq net.ipv4.tcp_slow_start_after_idle:0 net.ipv4.tcp_mtu_probing:1 net.core.somaxconn:65535; do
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
  for c in "uuid:--new-uuid" "uninstall:--uninstall"; do
    f=/usr/local/bin/neko-${c%%:*}
    cat > "$f" << WRAPEOF
#!/usr/bin/env bash
S=$SHARE/neko-setup.sh
[ -x "\$S" ] || { echo "Không tìm thấy \$S. Tải lại neko-setup.sh rồi chạy: bash neko-setup.sh ${c##*:}"; exit 1; }
exec bash "\$S" ${c##*:} "\$@"
WRAPEOF
    chmod +x "$f"
  done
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
  local x tp=""; x=$(urlenc "{\"xPaddingBytes\":\"$XPAD\"}")
  [ "$TCP_PATH" = / ] || tp="&path=$(urlenc "$TCP_PATH")"
  {
    if enabled cf80;  then echo "vless://$UUID@$CF80_ADDR:$CF80_PORT?encryption=$ENCP&security=none&type=ws&host=$CF80_HOST&path=$(urlenc "$CF80_PATH")#$(urlenc "$(cfg_name cf80)")"; fi
    if enabled cf443; then echo "vless://$UUID@$CF443_ADDR:$CF443_PORT?encryption=$ENCP&security=tls&sni=$CF443_SNI&type=ws&host=$CF443_HOST&path=$(urlenc "$CF443_PATH")#$(urlenc "$(cfg_name cf443)")"; fi
    if enabled ws;    then echo "vless://$UUID@$WS_ADDR:$WS_PORT?encryption=$ENCP&security=tls&sni=$WS_SNI&type=ws&host=$WS_HOST&path=$(urlenc "$WS_PATH")#$(urlenc "$(cfg_name ws)")"; fi
    if enabled xq;    then echo "vless://$UUID@$XQ_ADDR:$XQ_PORT?encryption=$ENCP&security=tls&sni=$XQ_SNI&alpn=h3&type=xhttp&host=$XQ_HOST&path=$(urlenc "$XQ_PATH")&mode=packet-up&extra=$x#$(urlenc "$(cfg_name xq)")"; fi
    if enabled xa;    then echo "vless://$UUID@$XA_ADDR:$XA_PORT?encryption=$ENCP&security=tls&sni=$XA_SNI&alpn=h2&type=xhttp&host=$XA_HOST&path=$(urlenc "$XA_PATH")&mode=packet-up&extra=$x#$(urlenc "$(cfg_name xa)")"; fi
    if enabled re;    then echo "vless://$UUID@$RE_ADDR:$RE_PORT?encryption=$ENCP&security=reality&sni=$RE_SNI&fp=chrome&pbk=$RE_PUBLIC&sid=$RE_SID&type=xhttp&host=$RE_HOST&path=$(urlenc "$RE_PATH")&mode=auto&extra=$x#$(urlenc "$(cfg_name re)")"; fi
    if enabled tcp;   then echo "vless://$UUID@$TCP_ADDR:$TCP_PORT?encryption=$ENCP&security=none&type=tcp&headerType=http&host=$TCP_HOST$tp#$(urlenc "$(cfg_name tcp)")"; fi
  } > "$LINKS"
  chmod 600 "$LINKS"
  echo "Đã tạo $(wc -l < "$LINKS") link"
}

# =============================================================================
# Khung chạy giai đoạn: hiệu ứng chờ + thanh tiến độ thật (theo số giai đoạn đã xong)
# =============================================================================
STAGE_TOTAL=11; STAGE_NO=0
bar() { # bar đã_xong tổng  ->  [####------] 3/11 27%
  local d=$1 t=$2 w=10 f; f=$((d * w / t))
  printf '[%s%s] %d/%d %d%%' "$(printf '%*s' "$f" '' | tr ' ' '#')" "$(printf '%*s' "$((w - f))" '' | tr ' ' '-')" "$d" "$t" "$((d * 100 / t))"
}
term_cols() { local c; c=$(tput cols 2>/dev/null || true); [[ $c =~ ^[0-9]+$ ]] && [ "$c" -ge 20 ] && echo "$c" || echo 72; }
# status_line TIỀN_TỐ TIÊU_ĐỀ THANH: chỉ nối thanh tiến độ nếu vừa một dòng (tránh xuống dòng trên màn hình hẹp)
status_line() {
  local pre=$1 title=$2 b=$3 cols vl; cols=$(term_cols)
  vl() { local x; x=$(printf '%s' "$1" | sed $'s/\x1b\\[[0-9;]*m//g'); echo "${#x}"; }
  if [ $(( $(vl "$pre") + ${#title} + $(vl "$b") + 4 )) -lt "$cols" ]; then printf '%s %s  %s' "$pre" "$title" "$b"
  else printf '%s %s' "$pre" "$title"; fi
}

run_stage() { # run_stage "Mô tả" hàm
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
    ( "$@" ) >> "$LOG" 2>&1 && rc=0 || rc=$?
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
  [ -f "$STATE" ] && sed -i '/^VERSION=/d' "$STATE"   # chỉ ghi lại khi cài xong (neko-uuid dựa vào đây)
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
  state_set VERSION "$VERSION"; state_set VLESS_ENC "$VLESS_ENC"   # neko-uuid dựa vào đây để tạo lại link đúng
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
                 $CF_ORIGIN mây cam -> Protocol "HTTPS only", cổng 443
                 Behavior: Viewer = HTTP and HTTPS | Methods = tất cả (GET...DELETE)
                           Cache = CachingDisabled | Origin request = AllViewerExceptHostHeader
                 Price class: chọn gói có Châu Á (hoặc "all edge locations") để ping thấp
CFGUIDE
  fi
  local proxied=() direct=()
  if enabled ws; then uniq_add proxied "$WS_HOST"; fi
  if enabled xq; then uniq_add proxied "$XQ_HOST"; fi
  if enabled xa; then uniq_add proxied "$XA_HOST"; fi
  [ "${#proxied[@]}" = 0 ] || echo "Cloudflare DNS : ${proxied[*]} = mây CAM (Proxied); SSL/TLS = Full (strict), bật WebSockets, tắt \"Always Use HTTPS\""
  if enabled xq; then echo "HTTP/3 (QUIC)  : Cloudflare > Speed > Settings > Protocol Optimization > HTTP/3 = On; cổng 443. VPS KHÔNG cần mở UDP"; fi
  if enabled re; then uniq_add direct "$RE_ADDR"; fi
  if enabled tcp; then uniq_add direct "$TCP_ADDR"; fi
  [ "${#direct[@]}" = 0 ] || echo "DNS-only       : ${direct[*]} = mây XÁM (không qua proxy), REALITY/TCP không đi qua được Cloudflare/CloudFront"
  if [ "$VLESS_ENC" = 1 ]; then echo "App            : mọi link dùng VLESS Encryption, app cần chạy Xray-core 25.9.5 trở lên"; fi
  echo "Firewall của nhà cung cấp VPS: mở TCP 22 và $(listen_ports)"
  echo
  echo "Xong. Xem tải: neko-diag   |   Kiểm tra: neko-check   |   Đổi UUID: neko-uuid   |   Gỡ cài đặt: neko-uninstall"
  echo "Cấu hình đã nhập được lưu ở $SAVED (chạy lại: bash $0 -c $SAVED)"
}

# =============================================================================
# Đổi UUID cho tất cả link
# =============================================================================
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
  # Tạo lại link từ cấu hình đã lưu nếu node được cài bằng đúng phiên bản này; nếu không thì thay UUID trong file link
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

# =============================================================================
# Gỡ toàn bộ những gì neko-setup đã cài
# =============================================================================
do_uninstall() {
  set +e
  [ "$(id -u)" = 0 ] || die "Hãy chạy bằng root (sudo bash $0 --uninstall)"
  local xray_rm=0 nginx_rm=0 have_state=0 ans
  [ -f "$STATE" ] && have_state=1
  [ "$(state_get XRAY_BY_NEKO)" = 1 ] && xray_rm=1
  [ "$(state_get NGINX_BY_NEKO)" = 1 ] && nginx_rm=1

  section "Gỡ cài đặt neko-setup"
  cat << LIST
  Sẽ xoá:
    - Cấu hình Xray ($CONF) và các bản sao lưu; dừng dịch vụ xray
    - Cấu hình nginx do script tạo (site vpn, neko.conf, danh sách IP Cloudflare), trang mạo danh $DECOY
    - Tối ưu hệ thống (sysctl, giới hạn file, drop-in systemd)
    - Quy tắc ufw do script mở: $(state_get UFW_PORTS)
    - UUID/khoá ($ENVF), cấu hình đã lưu ($SAVED), link ($LINKS), nhật ký, lệnh neko-check/neko-diag/neko-uuid/neko-uninstall
LIST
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
  # nginx
  rm -f /etc/nginx/sites-enabled/vpn /etc/nginx/sites-available/vpn /etc/nginx/conf.d/neko.conf /etc/nginx/cloudflare.conf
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
  # Xray
  systemctl stop xray 2>/dev/null
  if [ "$xray_rm" = 1 ]; then
    if curl -fsSL -o /tmp/xray-install.sh https://github.com/XTLS/Xray-install/raw/main/install-release.sh; then
      bash /tmp/xray-install.sh remove --purge >/dev/null 2>&1; rm -f /tmp/xray-install.sh
    else warn "Không tải được trình gỡ Xray chính thức, Xray vẫn còn trên máy"; fi
  else
    systemctl disable xray 2>/dev/null
  fi
  rm -f "$CONF" "$XDIR/config.new.json" "$CONF".bak-* "$ENVF".bak-*
  # Tối ưu hệ thống
  rm -f /etc/sysctl.d/99-neko.conf /etc/modules-load.d/neko.conf /etc/modprobe.d/neko-conntrack.conf /etc/security/limits.d/99-neko.conf \
        /etc/systemd/system/xray.service.d/neko-limits.conf /etc/systemd/system/nginx.service.d/neko-limits.conf
  rmdir /etc/systemd/system/xray.service.d /etc/systemd/system/nginx.service.d 2>/dev/null
  systemctl daemon-reload 2>/dev/null; sysctl --system >/dev/null 2>&1
  # ufw
  local p
  if command -v ufw >/dev/null; then for p in $(state_get UFW_PORTS); do ufw delete allow "$p/tcp" >/dev/null 2>&1; done; fi
  # Tập tin của script
  rm -f "$ENVF" "$SAVED" "$LINKS" "$STATE" /root/nginx-vpn.bak-* /root/nginx.conf.orig "$LOG" /tmp/neko-setup.log /etc/neko-check.conf \
        /usr/local/bin/neko-check /usr/local/bin/neko-diag /usr/local/bin/neko-uuid /usr/local/bin/neko-uninstall
  rm -rf "$SHARE"
  echo; echo "${C_G}${C_B}✔ Đã gỡ toàn bộ những gì neko-setup đã cài.${C_0}"
  cat << NOTE
  Lưu ý:
    - Bản ghi DNS, Cloudflare, CloudFront và chứng chỉ Origin của bạn không bị đụng tới.
    - Một số giá trị kernel (BBR, fq...) giữ đến lần khởi động lại VPS tiếp theo.
NOTE
}

# =============================================================================
# Chương trình chính
# =============================================================================
parse_args() {
  while [ $# -gt 0 ]; do
    case $1 in
      -c|--config) [ $# -ge 2 ] || die "$1 cần tên file"; CONFIG_FILE=$2; shift ;;
      -y|--yes)    ASSUME_YES=1 ;;
      --uninstall|-u) MODE=uninstall ;;
      --new-uuid)  MODE=newuuid; if [ $# -ge 2 ] && [[ $2 != -* ]]; then ARG_UUID=$2; shift; fi ;;
      -h|--help)   usage ;;
      *) die "Tham số không hợp lệ: $1 (xem -h)" ;;
    esac
    shift
  done
}

main() {
  parse_args "$@"
  [ "$(id -u)" = 0 ] || die "Hãy chạy bằng root (sudo bash $0)"
  (: </dev/tty) 2>/dev/null && TTY_OK=1
  case $MODE in
    uninstall) do_uninstall; exit 0 ;;
    newuuid)   do_new_uuid;  exit 0 ;;
  esac
  WARN_FILE=$(mktemp)
  [[ $VLESS_ENC =~ ^[01]$ ]] || die "NEKO_VLESS_ENC chỉ nhận 0 hoặc 1"
  [[ $CONN_IDLE =~ ^[0-9]+$ ]] && [ "$CONN_IDLE" -ge 60 ] || die "NEKO_CONN_IDLE phải là số giây, ít nhất 60"

  # Gợi ý từ file chỉ định, hoặc từ lần chạy trước
  if [ -n "$CONFIG_FILE" ]; then load_config "$CONFIG_FILE"
  elif [ -f "$SAVED" ]; then load_config "$SAVED"; fi

  if [ "$ASSUME_YES" = 1 ]; then
    [ -n "$CONFIG_FILE" ] || die "-y cần đi kèm -c file.conf"
    local id any=0
    for id in "${CFG_IDS[@]}"; do enabled "$id" && any=1; done
    [ "$any" = 1 ] || for id in "${CFG_IDS[@]}"; do printf -v "EN_${id^^}" 1; done
    validate_all || die "Cấu hình không hợp lệ, xem lỗi ở trên"
  else
    [ "$TTY_OK" = 1 ] || die "Không có terminal để nhập. Dùng: bash $0 -c file.conf -y"
    PUBLIC_IP=$(detect_ip)
    echo "${C_B}neko-setup v$VERSION${C_0} — cài node VLESS đa giao thức"
    echo "${C_D}Enter để chấp nhận giá trị mặc định/giá trị đang có trong [ ].${C_0}"
    while :; do
      collect_inputs
      if ! validate_all; then
        echo; echo "Vui lòng nhập lại. Lỗi trùng cổng/trùng tên miền hoặc cổng sai cần chọn chế độ 2 (Tuỳ chỉnh) để sửa."; continue
      fi
      show_summary
      local yn; read -r -p $'\nÁp dụng cấu hình này? [y = bắt đầu cài / n = nhập lại / q = thoát]: ' yn </dev/tty
      case ${yn,,} in y|yes) break ;; q|quit) echo "Đã huỷ, chưa thay đổi gì."; exit 0 ;; *) continue ;; esac
    done
  fi
  save_config
  compute_routes
  run_installation
  print_result
}

main "$@"
