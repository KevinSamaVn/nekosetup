#!/usr/bin/env bash
# =============================================================================
# neko-setup v4 — dựng node Xray đa giao thức trên VPS Ubuntu/Debian
#
# Kết quả: 6 link VLESS
#   1) WS 443 qua CloudFront (TLS)       2) WS 80 qua CloudFront (VLESS Encryption)
#   3) WS 443 (Cloudflare/TLS)           4) XHTTP 8443 (Cloudflare/TLS)
#   5) REALITY (XHTTP)                   6) TCP (header http, VLESS Encryption)
# Kèm: nginx + trang mạo danh, tối ưu cho nhiều người dùng, lệnh neko-check / neko-diag.
#
# Cách dùng:
#   sudo bash neko-setup.sh                 # hỏi từng giá trị, cho xem lại rồi mới áp dụng
#   sudo bash neko-setup.sh -c file.conf    # nạp giá trị từ file (dùng làm gợi ý)
#   sudo bash neko-setup.sh -c file.conf -y # không hỏi, áp dụng luôn (tự động hoá)
#   bash neko-setup.sh -h                   # xem trợ giúp
#
# Yêu cầu: root, đã cài Xray (>= 25.9.5), có Cloudflare Origin cert
#          (/etc/ssl/cloudflare/origin.pem và origin.key; đổi bằng NEKO_CERT_FILE / NEKO_KEY_FILE).
# =============================================================================
set -Eeuo pipefail
trap 'echo "Lỗi ở dòng $LINENO (lệnh: $BASH_COMMAND)" >&2' ERR

VERSION="4.0"

# ----------------------------- Hằng số hệ thống ------------------------------
XDIR=/usr/local/etc/xray
CONF=$XDIR/config.json
ENVF=/root/neko-secrets.env          # UUID + khoá (giữ nguyên khi chạy lại)
SAVED=/root/neko-setup.conf          # các giá trị đã nhập (làm gợi ý cho lần chạy sau)
LINKS=/root/neko-links.txt
DECOY=/var/www/decoy
CERT_FILE=${NEKO_CERT_FILE:-/etc/ssl/cloudflare/origin.pem}
KEY_FILE=${NEKO_KEY_FILE:-/etc/ssl/cloudflare/origin.key}
VLESS_ENC=${NEKO_VLESS_ENC:-1}       # 1 = bật VLESS Encryption cho link CloudFront và TCP
STAMP=$(date +%Y%m%d-%H%M%S)

# Cổng nội bộ (127.0.0.1) giữa nginx và Xray
PORT_WS=10000; PORT_XH=10001; PORT_WS_CF=10002
RESERVED_PORTS=" 22 80 443 8443 $PORT_WS $PORT_XH $PORT_WS_CF "

# ------------------------- Biến cấu hình (do người dùng nhập) ---------------
# Nhóm 1: CloudFront
CF_ADDR=""    # address trong link CloudFront
CF_HOST=""    # host của link CloudFront (tên miền *.cloudfront.net)
CF_SNI=""     # SNI của link CloudFront 443 (thường = CF_HOST)
CF_ORIGIN=""  # tên miền đặt làm Origin của CloudFront (phải trỏ về VPS này)
# Nhóm 2: address chung cho WS 443 và XHTTP 8443
FRONT=""
# Nhóm 3: VLESS WS 443
WS_HOST=""; WS_SNI=""; WS_PATH=""
# Nhóm 4: VLESS XHTTP 8443
XH_HOST=""; XH_SNI=""; XH_PATH=""
# Nhóm 5: REALITY + TCP
DIRECT=""     # address của REALITY và TCP (đám mây XÁM / IP thẳng)
RE_HOST=""; RE_PATH=""; RE_SNI=""
RE_TARGET=""  # trang thật REALITY mượn bắt tay TLS, dạng host:port
RE_PORT=""; TCP_PORT=""

CONFIG_KEYS=(CF_ADDR CF_HOST CF_SNI CF_ORIGIN FRONT WS_HOST WS_SNI WS_PATH XH_HOST XH_SNI XH_PATH
             DIRECT RE_HOST RE_PATH RE_SNI RE_TARGET RE_PORT TCP_PORT)
# Kiểu kiểm tra của từng biến: host | addr | path | port | target
CONFIG_SPEC=(CF_ADDR:addr CF_HOST:host CF_SNI:host CF_ORIGIN:host FRONT:addr
             WS_HOST:host WS_SNI:host WS_PATH:path XH_HOST:host XH_SNI:host XH_PATH:path
             DIRECT:addr RE_HOST:host RE_PATH:path RE_SNI:host RE_TARGET:target
             RE_PORT:port TCP_PORT:port)

ASSUME_YES=0; CONFIG_FILE=""; TTY_OK=0

# =============================================================================
# Tiện ích hiển thị
# =============================================================================
if [ -t 1 ]; then C_B=$'\e[1m'; C_G=$'\e[32m'; C_R=$'\e[31m'; C_Y=$'\e[33m'; C_D=$'\e[2m'; C_0=$'\e[0m'
else C_B=""; C_G=""; C_R=""; C_Y=""; C_D=""; C_0=""; fi
die()     { echo "${C_R}LỖI:${C_0} $*" >&2; exit 1; }
warn()    { echo "${C_Y}CẢNH BÁO:${C_0} $*" >&2; }
section() { printf '\n%s== %s ==%s\n' "$C_B" "$1" "$C_0"; }
hint()    { printf '    %s%s%s\n' "$C_D" "$1" "$C_0"; }

usage() { sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

# =============================================================================
# Kiểm tra và chuẩn hoá dữ liệu nhập
# =============================================================================
RE_DOMAIN='^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$'
RE_IPV4='^([0-9]{1,3}\.){3}[0-9]{1,3}$'

trim() { local v=$1; v=${v#"${v%%[![:space:]]*}"}; v=${v%"${v##*[![:space:]]}"}; printf '%s' "$v"; }

is_ipv4() {
  [[ $1 =~ $RE_IPV4 ]] || return 1
  local o; IFS=. read -ra o <<< "$1"
  for x in "${o[@]}"; do [ "$((10#$x))" -le 255 ] || return 1; done
}

normalize() { # normalize KIỂU GIÁ_TRỊ
  case $1 in
    host|addr|target) printf '%s' "${2,,}" ;;
    path) local p=$2; while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do p=${p%/}; done; printf '%s' "$p" ;;
    *) printf '%s' "$2" ;;
  esac
}

validate() { # validate KIỂU GIÁ_TRỊ  -> in lý do ra stdout nếu sai
  local k=$1 v=$2
  case $k in
    host)   [[ $v =~ $RE_DOMAIN ]] || { echo "phải là tên miền hợp lệ (ví dụ: example.com)"; return 1; } ;;
    addr)   [[ $v =~ $RE_DOMAIN ]] || is_ipv4 "$v" || { echo "phải là tên miền hoặc IPv4 hợp lệ"; return 1; } ;;
    path)   [[ $v =~ ^/[A-Za-z0-9._~/-]+$ && $v != *//* ]] \
              || { echo "phải bắt đầu bằng /, chỉ gồm chữ, số và . _ ~ - / (ví dụ: /ws)"; return 1; } ;;
    port)   [[ $v =~ ^[0-9]{1,5}$ ]] && [ "$v" -ge 1 ] && [ "$v" -le 65535 ] \
              || { echo "cổng phải từ 1 đến 65535"; return 1; }
            [[ $RESERVED_PORTS != *" $v "* ]] || { echo "cổng $v đã được script dùng, chọn cổng khác"; return 1; } ;;
    target) local th=${v%:*} tp=${v##*:}
            [[ $v == *:* && $th =~ $RE_DOMAIN && $tp =~ ^[0-9]{1,5}$ ]] && [ "$tp" -ge 1 ] && [ "$tp" -le 65535 ] \
              || { echo "phải có dạng tên-miền:cổng (ví dụ: example.com:443)"; return 1; } ;;
  esac
}

# Kiểm tra toàn bộ giá trị + các ràng buộc chéo. Trả về 1 nếu có lỗi.
validate_all() {
  local s var kind val msg bad=0
  for s in "${CONFIG_SPEC[@]}"; do
    var=${s%%:*}; kind=${s##*:}; val=${!var:-}
    if [ -z "$val" ]; then echo "  ${C_R}✗${C_0} $var: chưa có giá trị"; bad=1; continue; fi
    if ! msg=$(validate "$kind" "$val"); then echo "  ${C_R}✗${C_0} $var=\"$val\": $msg"; bad=1; fi
  done
  [ "$bad" = 1 ] && return 1
  # Ràng buộc chéo
  [ "$RE_PORT" != "$TCP_PORT" ] || { echo "  ${C_R}✗${C_0} Cổng REALITY và cổng TCP không được trùng nhau"; bad=1; }
  [ "$CF_ORIGIN" != "$WS_HOST" ] || { echo "  ${C_R}✗${C_0} Origin của CloudFront phải khác Host của WS 443 (nginx dùng tên này để tách đường đi mã hoá)"; bad=1; }
  [ "$CF_HOST" != "$WS_HOST" ] || { echo "  ${C_R}✗${C_0} Host CloudFront không được trùng Host WS 443"; bad=1; }
  [ "$CF_HOST" != "$CF_ORIGIN" ] || { echo "  ${C_R}✗${C_0} Host CloudFront không được trùng Origin"; bad=1; }
  [[ $CF_HOST == *.cloudfront.net ]] || warn "Host CloudFront \"$CF_HOST\" không kết thúc bằng .cloudfront.net (bỏ qua nếu bạn dùng tên miền riêng cho distribution)"
  return $bad
}

# =============================================================================
# Nhập liệu tương tác
# =============================================================================
ask() { # ask BIẾN KIỂU "Nhãn" ["ghi chú"]  — giá trị hiện có là gợi ý, Enter để giữ
  local var=$1 kind=$2 label=$3 note=${4:-} ans msg cur
  cur=${!var:-}
  [ -z "$note" ] || hint "$note"
  while :; do
    if [ -n "$cur" ]; then read -r -p "  ▸ $label [$cur]: " ans </dev/tty || die "Không đọc được dữ liệu nhập"
    else                   read -r -p "  ▸ $label: "        ans </dev/tty || die "Không đọc được dữ liệu nhập"; fi
    ans=$(normalize "$kind" "$(trim "$ans")"); ans=${ans:-$cur}
    [ -n "$ans" ] || { echo "    ${C_R}✗ Không được để trống${C_0}"; continue; }
    if msg=$(validate "$kind" "$ans"); then printf -v "$var" '%s' "$ans"; return; fi
    echo "    ${C_R}✗ $msg${C_0}"
  done
}

collect_inputs() {
  section "1/5  VLESS + CloudFront (WS 443 và WS 80)"
  ask CF_ADDR   addr "Address của link CloudFront" "Tên miền/IP mà app kết nối tới, phải phân giải ra IP của CloudFront"
  ask CF_HOST   host "Host (tên miền distribution)" "Ví dụ: d1234abcd.cloudfront.net"
  [ -n "$CF_SNI" ] || CF_SNI=$CF_HOST
  ask CF_SNI    host "SNI của link CloudFront 443" "Thường giống Host"
  ask CF_ORIGIN host "Origin của CloudFront" "Tên miền đã đặt làm Origin trong CloudFront, phải trỏ về IP VPS này"

  section "2/5  Address chung cho WS 443 và XHTTP 8443"
  ask FRONT addr "Address" "Tên miền hoặc IP mà app kết nối tới cho 2 link này"

  section "3/5  VLESS WebSocket 443"
  ask WS_HOST host "Host" "Tên miền nginx nhận cho WS (đã trỏ về VPS, thường là mây cam Cloudflare)"
  [ -n "$WS_SNI" ] || WS_SNI=$WS_HOST
  ask WS_SNI  host "SNI"
  ask WS_PATH path "Path" "Ví dụ: /ws"

  section "4/5  VLESS XHTTP 8443"
  ask XH_HOST host "Host" "Có thể trùng Host của WS"
  [ -n "$XH_SNI" ] || XH_SNI=$XH_HOST
  ask XH_SNI  host "SNI"
  ask XH_PATH path "Path" "Ví dụ: /xhttp"

  section "5/5  VLESS REALITY + TCP"
  ask DIRECT  addr "Address" "Tên miền để mây XÁM (không qua proxy) hoặc IP VPS"
  ask RE_SNI  host "SNI" "Tên miền của một trang HTTPS thật hỗ trợ TLS 1.3 + h2, ví dụ: www.example.com"
  [ -n "$RE_HOST" ] || RE_HOST=$RE_SNI
  ask RE_HOST host "Host" "Thường giống SNI"
  ask RE_PATH path "Path" "Dùng chung cho REALITY và TCP, ví dụ: /rt"
  [ -n "$RE_TARGET" ] || RE_TARGET="$RE_SNI:443"
  ask RE_TARGET target "Trang đích REALITY (host:cổng)" "Mặc định SNI:443"
  [ -n "$RE_PORT" ]  || RE_PORT=2443
  [ -n "$TCP_PORT" ] || TCP_PORT=2053
  ask RE_PORT  port "Cổng REALITY"
  ask TCP_PORT port "Cổng TCP"
}

show_summary() {
  section "Xem lại cấu hình"
  cat << SUMMARY
  ${C_B}1) CloudFront${C_0}   address=$CF_ADDR  host=$CF_HOST  sni=$CF_SNI
                 origin=$CF_ORIGIN  path=$WS_PATH (dùng chung path WS)
  ${C_B}2) Address chung WS 443 / XHTTP 8443${C_0}  $FRONT
  ${C_B}3) WS 443${C_0}       host=$WS_HOST  sni=$WS_SNI  path=$WS_PATH
  ${C_B}4) XHTTP 8443${C_0}   host=$XH_HOST  sni=$XH_SNI  path=$XH_PATH
  ${C_B}5) REALITY + TCP${C_0} address=$DIRECT  host=$RE_HOST  sni=$RE_SNI  path=$RE_PATH
                 target=$RE_TARGET  cổng REALITY=$RE_PORT  cổng TCP=$TCP_PORT
SUMMARY
}

# =============================================================================
# Đọc / lưu cấu hình
# =============================================================================
load_config() { # chỉ nhận KHOÁ=GIÁ_TRỊ nằm trong danh sách cho phép, không thực thi file
  local f=$1 line key val k kind s
  [ -r "$f" ] || die "Không đọc được file cấu hình: $f"
  while IFS= read -r line || [ -n "$line" ]; do
    line=$(trim "$line"); [[ -z $line || $line == \#* ]] && continue
    key=${line%%=*}; val=${line#*=}; val=$(trim "$val")
    val=${val#\"}; val=${val%\"}; val=${val#\'}; val=${val%\'}
    for k in "${CONFIG_KEYS[@]}"; do
      [ "$k" = "$key" ] || continue
      kind=""; for s in "${CONFIG_SPEC[@]}"; do [ "${s%%:*}" = "$k" ] && kind=${s##*:}; done
      printf -v "$k" '%s' "$(normalize "$kind" "$val")"
    done
  done < "$f"
}

save_config() {
  { echo "# Cấu hình neko-setup v$VERSION, tạo lúc $STAMP. Dùng lại: bash neko-setup.sh -c $SAVED"
    local k; for k in "${CONFIG_KEYS[@]}"; do printf '%s="%s"\n' "$k" "${!k}"; done; } > "$SAVED"
  chmod 600 "$SAVED"
}

# =============================================================================
# Các bước cài đặt
# =============================================================================
preflight() {
  [ "$(id -u)" = 0 ] || die "Hãy chạy bằng root (sudo bash $0)"
  command -v xray >/dev/null || die "Chưa cài Xray (cài trước bằng script chính thức của XTLS/Xray-install)"
  [ -f "$CERT_FILE" ] && [ -f "$KEY_FILE" ] \
    || die "Thiếu Cloudflare Origin cert: $CERT_FILE / $KEY_FILE (đổi đường dẫn bằng NEKO_CERT_FILE, NEKO_KEY_FILE)"
}

install_deps() {
  apt-get update -qq && apt-get install -y -qq nginx openssl curl python3 >/dev/null
  mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled /etc/ssl/private "$DECOY"
}

# UUID, khoá REALITY và khoá VLESS Encryption: tạo một lần, các lần chạy sau giữ nguyên
setup_secrets() {
  if [ ! -f "$ENVF" ]; then
    UUID=$(python3 -c 'import json,sys
for i in json.load(open(sys.argv[1]))["inbounds"]:
    if i.get("protocol")=="vless": print(i["settings"]["clients"][0]["id"]); break' "$CONF" 2>/dev/null || true)
    [ -n "$UUID" ] || UUID=$(xray uuid)
    (umask 077; printf 'UUID=%s\n' "$UUID" > "$ENVF")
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
  # shellcheck disable=SC1090
  . "$ENVF"
  if [ "$VLESS_ENC" = 1 ]; then DEC=$ENC_DEC; ENCP=$ENC_ENC; else DEC=none; ENCP=none; fi
}

backup_existing() {
  [ -f "$CONF" ] && cp -a "$CONF" "$CONF.bak-$STAMP"
  [ -f /etc/nginx/sites-available/vpn ] && cp -a /etc/nginx/sites-available/vpn "/root/nginx-vpn.bak-$STAMP"
  [ -f /root/nginx.conf.orig ] || cp -a /etc/nginx/nginx.conf /root/nginx.conf.orig
  return 0
}

prepare_support_files() {
  [ -f /etc/ssl/certs/default.crt ] || openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj /CN=default \
    -keyout /etc/ssl/private/default.key -out /etc/ssl/certs/default.crt 2>/dev/null
  if [ ! -f /etc/nginx/cloudflare.conf ]; then
    { for u in ips-v4 ips-v6; do curl -fsS "https://www.cloudflare.com/$u"; echo; done; } \
      | awk 'NF{print "set_real_ip_from "$1";"}' > /tmp/cf.conf
    echo "real_ip_header CF-Connecting-IP;" >> /tmp/cf.conf
    mv /tmp/cf.conf /etc/nginx/cloudflare.conf
  fi
  # Kiểm tra trang đích của REALITY (chỉ cảnh báo)
  local rt
  rt=$(timeout 10 openssl s_client -connect "$RE_TARGET" -servername "$RE_SNI" -tls1_3 -alpn h2 </dev/null 2>/dev/null || true)
  echo "$rt" | grep -q "TLSv1.3" || warn "$RE_TARGET không bắt tay được TLS 1.3 từ VPS này, REALITY sẽ lỗi. Hãy chọn trang đích khác."
  echo "$rt" | grep -qi "ALPN protocol: h2" || warn "$RE_TARGET không báo h2, nên chọn trang có hỗ trợ h2."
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
}

configure_nginx() {
  local nc=/etc/nginx/nginx.conf
  sed -i -E 's/^([[:space:]]*)worker_connections[[:space:]]+[0-9]+;/\1worker_connections 32768;/' $nc
  sed -i -E 's/^([[:space:]]*)#[[:space:]]*multi_accept on;/\1multi_accept on;/' $nc
  grep -q '^worker_rlimit_nofile' $nc || sed -i '1i worker_rlimit_nofile 262144;' $nc
  cat > /etc/nginx/conf.d/neko.conf << 'NGXEOF'
server_tokens off;
reset_timedout_connection on;
NGXEOF

  cat > /etc/nginx/sites-available/vpn << 'NGXEOF'
map $http_upgrade $connection_upgrade {
    default upgrade;
    ""      close;
}

# Yêu cầu đến từ CloudFront đi vào cổng mã hoá riêng, còn lại vào cổng WS thường
map $host $ws_upstream {
    default                 127.0.0.1:__PORT_WS__;
    __CF_ORIGIN__           127.0.0.1:__PORT_WS_CF__;
    ~*\.cloudfront\.net$    127.0.0.1:__PORT_WS_CF__;
}

include /etc/nginx/cloudflare.conf;

# Truy cập bằng IP hoặc tên lạ: hiện trang mạo danh
server {
    listen 80 default_server backlog=4096;
    listen 443 ssl http2 default_server backlog=4096;
    listen 8443 ssl http2 default_server backlog=4096;
    server_name _;
    ssl_certificate     /etc/ssl/certs/default.crt;
    ssl_certificate_key /etc/ssl/private/default.key;
    root __DECOY__;
    location / { try_files $uri /index.html; }
}

# VLESS WS: 80 và 443 (gồm cả đường CloudFront)
server {
    listen 80;
    listen 443 ssl http2;
    server_name __WS_HOST__ __CF_ORIGIN__ __CF_HOST__;

    ssl_certificate     __CERT_FILE__;
    ssl_certificate_key __KEY_FILE__;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 1d;
    root __DECOY__;

    location = __WS_PATH__ {
        error_page 418 = @decoy;
        if ($http_upgrade !~* "^websocket$") { return 418; }
        access_log off;
        proxy_pass http://$ws_upstream;
        proxy_http_version 1.1;
        proxy_redirect off;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $connection_upgrade;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_buffering off;
        proxy_request_buffering off;
        proxy_socket_keepalive on;
        proxy_connect_timeout 5s;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
    }

    location @decoy { try_files /index.html =404; }
    location / { try_files $uri /index.html; }
}

# VLESS XHTTP: 8443
server {
    listen 8443 ssl http2;
    server_name __XH_HOST__;

    ssl_certificate     __CERT_FILE__;
    ssl_certificate_key __KEY_FILE__;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 1d;
    root __DECOY__;

    location __XH_PATH__/ {
        access_log off;
        client_max_body_size 0;
        client_body_timeout 1h;
        grpc_pass grpc://127.0.0.1:__PORT_XH__;
        grpc_set_header Host $host;
        grpc_set_header X-Real-IP $remote_addr;
        grpc_set_header X-Forwarded-For $remote_addr;
        grpc_read_timeout 1h;
        grpc_send_timeout 1h;
    }

    location / { try_files $uri /index.html; }
}
NGXEOF
  # Giá trị đã được kiểm tra ký tự nên dùng | làm dấu phân cách là an toàn
  sed -i -e "s|__WS_HOST__|$WS_HOST|g"   -e "s|__XH_HOST__|$XH_HOST|g" \
         -e "s|__CF_ORIGIN__|$CF_ORIGIN|g" -e "s|__CF_HOST__|$CF_HOST|g" \
         -e "s|__WS_PATH__|$WS_PATH|g"   -e "s|__XH_PATH__|$XH_PATH|g" \
         -e "s|__DECOY__|$DECOY|g"       -e "s|__CERT_FILE__|$CERT_FILE|g" -e "s|__KEY_FILE__|$KEY_FILE|g" \
         -e "s|__PORT_WS__|$PORT_WS|g"   -e "s|__PORT_XH__|$PORT_XH|g" -e "s|__PORT_WS_CF__|$PORT_WS_CF|g" \
         /etc/nginx/sites-available/vpn
  ln -sf /etc/nginx/sites-available/vpn /etc/nginx/sites-enabled/vpn
  rm -f /etc/nginx/sites-enabled/default
  nginx -t
}

configure_xray() {
  local sniff='"sniffing": { "enabled": true, "destOverride": ["http","tls","quic"], "routeOnly": true }'
  cat > "$XDIR/config.new.json" << XRAYEOF
{
  "log": { "loglevel": "warning", "access": "none" },
  "dns": { "servers": ["1.1.1.1", "8.8.8.8", "localhost"], "queryStrategy": "UseIPv4" },
  "inbounds": [
    {
      "tag": "vless-ws", "listen": "127.0.0.1", "port": $PORT_WS, "protocol": "vless",
      "settings": { "clients": [{ "id": "$UUID", "level": 0 }], "decryption": "none" },
      "streamSettings": {
        "network": "ws", "security": "none",
        "wsSettings": { "path": "$WS_PATH", "heartbeatPeriod": 30 },
        "sockopt": { "trustedXForwardedFor": ["X-Real-IP"] }
      },
      $sniff
    },
    {
      "tag": "vless-ws-cf", "listen": "127.0.0.1", "port": $PORT_WS_CF, "protocol": "vless",
      "settings": { "clients": [{ "id": "$UUID", "level": 0 }], "decryption": "$DEC" },
      "streamSettings": {
        "network": "ws", "security": "none",
        "wsSettings": { "path": "$WS_PATH", "heartbeatPeriod": 30 },
        "sockopt": { "trustedXForwardedFor": ["X-Real-IP"] }
      },
      $sniff
    },
    {
      "tag": "vless-xhttp", "listen": "127.0.0.1", "port": $PORT_XH, "protocol": "vless",
      "settings": { "clients": [{ "id": "$UUID", "level": 0 }], "decryption": "none" },
      "streamSettings": {
        "network": "xhttp", "security": "none",
        "xhttpSettings": { "path": "$XH_PATH", "mode": "auto" },
        "sockopt": { "trustedXForwardedFor": ["X-Real-IP"] }
      },
      $sniff
    },
    {
      "tag": "vless-reality", "listen": "0.0.0.0", "port": $RE_PORT, "protocol": "vless",
      "settings": { "clients": [{ "id": "$UUID", "level": 0 }], "decryption": "none" },
      "streamSettings": {
        "network": "xhttp", "security": "reality",
        "xhttpSettings": { "path": "$RE_PATH", "mode": "auto" },
        "realitySettings": {
          "target": "$RE_TARGET",
          "serverNames": ["$RE_SNI"],
          "privateKey": "$RE_PRIVATE",
          "shortIds": ["$RE_SID"]
        }
      },
      $sniff
    },
    {
      "tag": "vless-tcp-http", "listen": "0.0.0.0", "port": $TCP_PORT, "protocol": "vless",
      "settings": { "clients": [{ "id": "$UUID", "level": 0 }], "decryption": "$DEC" },
      "streamSettings": {
        "network": "tcp", "security": "none",
        "tcpSettings": {
          "header": {
            "type": "http",
            "request": {
              "version": "1.1", "method": "GET", "path": ["$RE_PATH"],
              "headers": {
                "Host": ["$RE_HOST"],
                "User-Agent": ["Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"],
                "Accept-Encoding": ["gzip, deflate"], "Connection": ["keep-alive"], "Pragma": "no-cache"
              }
            },
            "response": {
              "version": "1.1", "status": "200", "reason": "OK",
              "headers": {
                "Content-Type": ["text/html; charset=utf-8"], "Transfer-Encoding": ["chunked"],
                "Connection": ["keep-alive"], "Server": ["nginx"], "Pragma": "no-cache"
              }
            }
          }
        }
      },
      $sniff
    }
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
  xray run -test -c "$XDIR/config.new.json"
  mv "$XDIR/config.new.json" "$CONF"; chmod 644 "$CONF"
}

tune_system() {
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
}

install_tools() {
  # --- neko-diag: xem tải khi có nhiều người dùng ---
  cat > /usr/local/bin/neko-diag << 'DIAGEOF'
#!/usr/bin/env bash
. /etc/neko-check.conf
echo "== Kết nối đang mở theo cổng"
for p in 80 443 8443 "$RE_PORT" "$TCP_PORT"; do printf '  :%-5s %s\n' "$p" "$(ss -Htn state established "( sport = :$p )" 2>/dev/null | wc -l)"; done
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

  # --- neko-check: kiểm tra từng đoạn đường của các link ---
  cat > /etc/neko-check.conf << CHECKCONF
WS_HOST="$WS_HOST"
WS_PATH="$WS_PATH"
XH_HOST="$XH_HOST"
CF_ORIGIN="$CF_ORIGIN"
CF_HOST="$CF_HOST"
CF_ADDR="$CF_ADDR"
DIRECT="$DIRECT"
RE_PORT="$RE_PORT"
TCP_PORT="$TCP_PORT"
CHECKCONF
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
for s in xray nginx; do [ "$(systemctl is-active $s 2>/dev/null)" = active ] && ok "$s đang chạy" || bad "$s không chạy"; done
for p in 80 443 8443 "$RE_PORT" "$TCP_PORT"; do ss -Hltn "sport = :$p" 2>/dev/null | grep -q . && ok "TCP $p đang nghe" || bad "TCP $p không nghe"; done
echo "== nginx -> Xray (trực tiếp trên VPS)"
chk "trang mạo danh" 200 "$(code 5 -H "Host: $CF_ORIGIN" http://127.0.0.1/)"
for h in "$WS_HOST" "$CF_ORIGIN" "$CF_HOST"; do
  chk "WebSocket, Host=$h" 101 "$(code 3 --http1.1 -H "Host: $h" "${UP[@]}" "http://127.0.0.1$WS_PATH")"
done
echo "== Origin của CloudFront ($CF_ORIGIN, chỉ để tham khảo)"
c=$(code 6 --http1.1 "${UP[@]}" "https://$CF_ORIGIN$WS_PATH")
[ "$c" = 101 ] && ok "WebSocket qua $CF_ORIGIN (101)" || echo "  [--]   $CF_ORIGIN trả về ${c:-không có} (bình thường nếu để mây xám + HTTP only)"
echo "== CloudFront ($CF_HOST)"
chk "CloudFront -> origin" 200 "$(code 10 "http://$CF_HOST/")"
chk "CloudFront WebSocket" 101 "$(code 4 --http1.1 "${UP[@]}" "http://$CF_HOST$WS_PATH")"
pop=$(curl -sI -m8 "http://$CF_HOST/" 2>/dev/null | awk -F': ' 'tolower($1)=="x-amz-cf-pop"{print $2}' | tr -d '\r')
echo "  máy chủ CloudFront phục vụ: ${pop:-không rõ}"
echo "== Address của link CloudFront ($CF_ADDR)"
ip=$(getent ahostsv4 "$CF_ADDR" | awk 'NR==1{print $1}')
if [ -z "$ip" ]; then bad "$CF_ADDR không phân giải được"
else chk "$CF_ADDR ($ip) dẫn tới distribution" 200 "$(code 10 --resolve "$CF_HOST:80:$ip" "http://$CF_HOST/")"; fi
echo "== Tên miền có DNS"
for h in "$WS_HOST" "$XH_HOST" "$CF_ORIGIN" "$DIRECT"; do
  getent ahostsv4 "$h" >/dev/null && ok "$h có DNS" || bad "$h chưa có DNS"
done
echo "== Tối ưu hệ thống"
for k in net.ipv4.tcp_congestion_control:bbr net.core.default_qdisc:fq net.ipv4.tcp_slow_start_after_idle:0 net.ipv4.tcp_mtu_probing:1 net.core.somaxconn:65535; do
  chk "${k%%:*}" "${k##*:}" "$(sysctl -n "${k%%:*}" 2>/dev/null)"
done
CHECKEOF
  chmod +x /usr/local/bin/neko-check
}

restart_services() {
  systemctl enable --now nginx >/dev/null 2>&1 || true
  systemctl restart nginx
  systemctl restart xray; sleep 2
  systemctl is-active xray nginx
}

configure_firewall() {
  command -v ufw >/dev/null && ufw status | grep -q "Status: active" || return 0
  local p
  for p in 80/tcp 443/tcp 8443/tcp "$RE_PORT/tcp" "$TCP_PORT/tcp"; do ufw allow "$p" >/dev/null; done
  for p in 8388/tcp 8388/udp 443/udp; do ufw delete allow "$p" >/dev/null 2>&1 || true; done
}

cleanup_legacy() { # dọn dấu vết của bản v1/v2 (Shadowsocks, Hysteria2); không đụng tới chứng chỉ của bạn
  rm -f /etc/letsencrypt/renewal-hooks/deploy/neko-xray.sh /etc/letsencrypt/renewal-hooks/deploy/neko-nginx.sh \
        "$XDIR/certs/hy.crt" "$XDIR/certs/hy.key"
  sed -i '/^SS_KEY=/d; /^HY_AUTH=/d' "$ENVF"
}

generate_links() {
  local pws=${WS_PATH//\//%2F} pxh=${XH_PATH//\//%2F} pre=${RE_PATH//\//%2F}
  cat > "$LINKS" << LINKEOF
vless://$UUID@$CF_ADDR:443?path=$pws&security=tls&encryption=$ENCP&host=$CF_HOST&type=ws&sni=$CF_SNI#Neko-WS-443-CloudFront
vless://$UUID@$CF_ADDR:80?path=$pws&security=none&encryption=$ENCP&host=$CF_HOST&type=ws#Neko-WS-80-CloudFront
vless://$UUID@$FRONT:443?path=$pws&security=tls&encryption=none&host=$WS_HOST&type=ws&sni=$WS_SNI#Neko-WS-443
vless://$UUID@$FRONT:8443?mode=auto&path=$pxh&security=tls&alpn=h2&encryption=none&host=$XH_HOST&type=xhttp&sni=$XH_SNI#Neko-XHTTP-8443
vless://$UUID@$DIRECT:$RE_PORT?mode=auto&path=$pre&security=reality&encryption=none&pbk=$RE_PUBLIC&host=$RE_HOST&fp=chrome&type=xhttp&sni=$RE_SNI&sid=$RE_SID#Neko-REALITY-$RE_PORT
vless://$UUID@$DIRECT:$TCP_PORT?security=&encryption=$ENCP&host=$RE_HOST&headerType=http&type=tcp&path=$pre#Neko-TCP-$TCP_PORT
LINKEOF
  echo; echo "${C_B}6 link VLESS (đã lưu ở $LINKS):${C_0}"; cat "$LINKS"
}

print_checklist() {
  cat << CHECKLIST

===== CẦN LÀM NGOÀI VPS (script không làm thay được) =====
Cloudflare DNS : $WS_HOST và $XH_HOST = mây CAM | $DIRECT = mây XÁM | $CF_ORIGIN = mây XÁM (hoặc cam)
Cloudflare     : SSL Full (strict), bật WebSockets, tắt "Always Use HTTPS"
CloudFront     : Origin = $CF_ORIGIN, Origin path để TRỐNG, IP type = IPv4-only
                 $CF_ORIGIN mây xám -> Protocol "HTTP only", cổng 80 (ping thấp nhất)
                 $CF_ORIGIN mây cam -> Protocol "HTTPS only", cổng 443
                 Behavior: Viewer = HTTP and HTTPS | Methods = tất cả (GET...DELETE)
                           Cache = CachingDisabled | Origin request = AllViewerExceptHostHeader
Firewall của nhà cung cấp VPS: mở TCP 22, 80, 443, 8443, $RE_PORT, $TCP_PORT

Xong. Xem tải: neko-diag   |   Kiểm tra lại các đường: neko-check
Cấu hình đã nhập được lưu ở $SAVED (chạy lại: bash $0 -c $SAVED)
CHECKLIST
}

# =============================================================================
# Chương trình chính
# =============================================================================
parse_args() {
  while [ $# -gt 0 ]; do
    case $1 in
      -c|--config) [ $# -ge 2 ] || die "$1 cần tên file"; CONFIG_FILE=$2; shift ;;
      -y|--yes)    ASSUME_YES=1 ;;
      -h|--help)   usage ;;
      *) die "Tham số không hợp lệ: $1 (xem -h)" ;;
    esac
    shift
  done
}

main() {
  parse_args "$@"
  preflight
  (: </dev/tty) 2>/dev/null && TTY_OK=1

  # Gợi ý từ file chỉ định, hoặc từ lần chạy trước
  if [ -n "$CONFIG_FILE" ]; then load_config "$CONFIG_FILE"
  elif [ -f "$SAVED" ]; then load_config "$SAVED"; fi

  if [ "$ASSUME_YES" = 1 ]; then
    [ -n "$CONFIG_FILE" ] || die "-y cần đi kèm -c file.conf"
    validate_all || die "Cấu hình không hợp lệ, xem lỗi ở trên"
  else
    [ "$TTY_OK" = 1 ] || die "Không có terminal để nhập. Dùng: bash $0 -c file.conf -y"
    echo "${C_B}neko-setup v$VERSION${C_0} — nhập thông tin cho node mới (Enter để giữ giá trị trong [ ])"
    while :; do
      collect_inputs
      if ! validate_all; then echo; echo "Vui lòng nhập lại các mục bị lỗi."; continue; fi
      show_summary
      local yn; read -r -p $'\nÁp dụng cấu hình này? [y = áp dụng / n = nhập lại / q = thoát]: ' yn </dev/tty
      case ${yn,,} in y|yes) break ;; q|quit) echo "Đã huỷ, chưa thay đổi gì."; exit 0 ;; *) continue ;; esac
    done
  fi
  save_config

  section "Đang cài đặt"
  install_deps
  setup_secrets
  backup_existing
  prepare_support_files
  configure_nginx
  configure_xray
  tune_system
  install_tools
  restart_services
  configure_firewall
  cleanup_legacy
  generate_links

  echo; echo "${C_B}===== KIỂM TRA TỰ ĐỘNG =====${C_0}"
  neko-check || true
  print_checklist
}

main "$@"
