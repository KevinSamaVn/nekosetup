#!/usr/bin/env bash
#
# neko-ech.sh — VLESS xHTTP (auto) + TLS sau Cloudflare, hỗ trợ ECH + finalmask (client-side)
# Chạy SONG SONG với Xray sẵn có: tạo instance + service + nginx site RIÊNG, không sửa config cũ.
#
# Dùng:   sudo DOMAIN=nya.nekovpn.top bash neko-ech.sh
# Gỡ:     sudo bash neko-ech.sh --uninstall
#
set -euo pipefail

# ---------- Tham số (đổi bằng biến môi trường nếu muốn) ----------
DOMAIN="${DOMAIN:-nya.nekovpn.top}"
XPATH="${XPATH:-/nya}"                 # path xHTTP
XPORT="${XPORT:-10001}"                # Xray nghe ở 127.0.0.1:XPORT
UUID="${UUID:-}"                       # để trống = tự tạo
CERT_DIR="/etc/ssl/nya"
WEBROOT="/var/www/nya"
XDIR="/usr/local/etc/xray-ech"
SVC="xray-ech"
DNS_ECH="https://1.1.1.1/dns-query"    # nguồn tra ECH cho client

RED=$'\e[31m'; GRN=$'\e[32m'; YLW=$'\e[33m'; CYN=$'\e[36m'; RST=$'\e[0m'
say(){ echo "${CYN}==>${RST} $*"; }
ok(){ echo "${GRN}OK${RST} $*"; }
warn(){ echo "${YLW}CẢNH BÁO${RST} $*"; }
die(){ echo "${RED}LỖI${RST} $*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "Cần chạy bằng root (sudo)."

# ---------- Gỡ cài ----------
if [ "${1:-}" = "--uninstall" ]; then
  say "Gỡ $SVC + nginx site..."
  systemctl disable --now "$SVC" 2>/dev/null || true
  rm -f "/etc/systemd/system/$SVC.service"
  rm -rf "$XDIR"
  rm -f "/etc/nginx/sites-enabled/$DOMAIN.conf" "/etc/nginx/sites-available/$DOMAIN.conf"
  systemctl daemon-reload
  nginx -t 2>/dev/null && systemctl reload nginx || true
  ok "Đã gỡ. (Cert $CERT_DIR và web $WEBROOT giữ nguyên, xóa tay nếu muốn.)"
  exit 0
fi

# ---------- Xray ----------
if ! command -v xray >/dev/null 2>&1; then
  say "Chưa có Xray, cài bản chính thức (hỗ trợ xHTTP)..."
  bash -c "$(curl -L https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
fi
XRAY_BIN="$(command -v xray)"
ok "Xray: $($XRAY_BIN version | head -1)"

# ---------- UUID ----------
if [ -z "$UUID" ]; then
  UUID="$("$XRAY_BIN" uuid 2>/dev/null || cat /proc/sys/kernel/random/uuid)"
fi
say "UUID: $UUID"

# ---------- Config Xray (instance riêng, plain, nghe localhost) ----------
mkdir -p "$XDIR"
cat > "$XDIR/config.json" <<EOF
{
  "log": { "loglevel": "warning" },
  "inbounds": [
    {
      "listen": "127.0.0.1",
      "port": $XPORT,
      "protocol": "vless",
      "settings": { "clients": [ { "id": "$UUID" } ], "decryption": "none" },
      "streamSettings": {
        "network": "xhttp",
        "xhttpSettings": {
          "host": "$DOMAIN",
          "path": "$XPATH",
          "mode": "auto",
          "xPaddingBytes": "100-1000"
        }
      }
    }
  ],
  "outbounds": [ { "protocol": "freedom" } ]
}
EOF
"$XRAY_BIN" run -test -c "$XDIR/config.json" >/dev/null 2>&1 && ok "Config Xray hợp lệ" || die "Config Xray sai."

# ---------- systemd service riêng ----------
cat > "/etc/systemd/system/$SVC.service" <<EOF
[Unit]
Description=Xray ECH node ($DOMAIN)
After=network.target nss-lookup.target
[Service]
User=root
ExecStart=$XRAY_BIN run -c $XDIR/config.json
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now "$SVC"
systemctl is-active --quiet "$SVC" && ok "Service $SVC đang chạy" || die "$SVC không khởi động được (journalctl -u $SVC)."

# ---------- Chứng chỉ TLS cho origin ----------
mkdir -p "$CERT_DIR"
if [ -s "$CERT_DIR/origin.pem" ] && [ -s "$CERT_DIR/origin.key" ]; then
  ok "Dùng cert sẵn có ở $CERT_DIR"
  CERT_MODE="existing"
else
  warn "Chưa có Cloudflare Origin Cert -> tạo self-signed (dùng với CF SSL = Full)."
  openssl ecparam -genkey -name prime256v1 -out "$CERT_DIR/origin.key" 2>/dev/null
  openssl req -new -x509 -days 3650 -key "$CERT_DIR/origin.key" \
    -out "$CERT_DIR/origin.pem" -subj "/CN=$DOMAIN" 2>/dev/null
  CERT_MODE="selfsigned"
fi
chmod 600 "$CERT_DIR/origin.key"

# ---------- Web giả ----------
mkdir -p "$WEBROOT"
[ -s "$WEBROOT/index.html" ] || cat > "$WEBROOT/index.html" <<'HTML'
<!doctype html><meta charset=utf-8><title>Welcome</title>
<h1>It works</h1><p>Default page.</p>
HTML

# ---------- Nginx ----------
command -v nginx >/dev/null 2>&1 || { say "Cài nginx..."; apt-get update -y && apt-get install -y nginx; }
mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
cat > "/etc/nginx/sites-available/$DOMAIN.conf" <<'NGINX'
server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name __DOMAIN__;

    ssl_certificate     /etc/ssl/nya/origin.pem;
    ssl_certificate_key /etc/ssl/nya/origin.key;
    ssl_protocols TLSv1.2 TLSv1.3;

    location = / { root __WEBROOT__; index index.html; }
    location / { root __WEBROOT__; try_files $uri $uri/ =404; }

    location __XPATH__ {
        proxy_pass http://127.0.0.1:__XPORT__;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_buffering off;
        proxy_request_buffering off;
        proxy_read_timeout 300s;
        chunked_transfer_encoding on;
    }
}
NGINX
sed -i "s|__DOMAIN__|$DOMAIN|g; s|__WEBROOT__|$WEBROOT|g; s|__XPATH__|$XPATH|g; s|__XPORT__|$XPORT|g" \
    "/etc/nginx/sites-available/$DOMAIN.conf"
ln -sf "/etc/nginx/sites-available/$DOMAIN.conf" "/etc/nginx/sites-enabled/$DOMAIN.conf"
nginx -t || die "nginx -t thất bại."
systemctl reload nginx
ok "Nginx đã nạp site $DOMAIN"

# ---------- Firewall ----------
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 443/tcp >/dev/null 2>&1 || true
fi

# ---------- In link client ----------
# finalmask fragment (JSON -> url-encode)
FM_JSON='{"tcp":[{"type":"fragment","settings":{"packets":"tlshello","length":"100-200","delay":"10-20"}}]}'
urlenc(){ local s="$1" o= c; for ((i=0;i<${#s};i++)); do c=${s:i:1}
  case "$c" in [a-zA-Z0-9.~_-]) o+="$c";; *) printf -v h '%%%02X' "'$c"; o+="$h";; esac; done; printf '%s' "$o"; }
ECH_ENC="$(urlenc "$DOMAIN+$DNS_ECH")"
FM_ENC="$(urlenc "$FM_JSON")"
XPATH_ENC="$(urlenc "$XPATH")"

BASE="vless://$UUID@$DOMAIN:443?encryption=none&security=tls&sni=$DOMAIN&fp=chrome&alpn=h2,http/1.1&type=xhttp&host=$DOMAIN&path=$XPATH_ENC&mode=auto"
LINK_FULL="$BASE&ech=$ECH_ENC&fm=$FM_ENC#NYA-ECH-FULL"
LINK_SR="$BASE&ech=$ECH_ENC#NYA-ECH-SR"

echo
echo "${GRN}================ HOÀN TẤT ================${RST}"
echo "Domain     : $DOMAIN  (Cloudflare orange, SSL = $( [ "$CERT_MODE" = selfsigned ] && echo 'Full' || echo 'Full strict' ))"
echo "UUID       : $UUID"
echo "Xray       : 127.0.0.1:$XPORT  (service: $SVC)"
echo "Path xHTTP : $XPATH"
[ "$CERT_MODE" = selfsigned ] && warn "Đang dùng self-signed -> Cloudflare SSL/TLS phải để 'Full' (không 'Full strict'). Muốn strict: thay cert bằng Origin Cert vào $CERT_DIR rồi chạy lại."
echo
echo "${CYN}--- Kiểm tra ECH (phải thấy ech=) ---${RST}"
echo "dig +short HTTPS $DOMAIN"
echo
echo "${CYN}--- LINK cho v2rayNG (ECH + finalmask) ---${RST}"
echo "$LINK_FULL"
echo
echo "${CYN}--- LINK cho Shadowrocket (ECH, bật thêm trong app; finalmask app tự có) ---${RST}"
echo "$LINK_SR"
echo "${GRN}=========================================${RST}"
