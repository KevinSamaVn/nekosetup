#!/usr/bin/env bash
# =============================================================================
#  NEKO ADMIN MENU - menu quản trị cho VPS shop (nekovpn.org, shop, you, panel)
#  Cài:   sudo bash adminmenu.sh            (cài lệnh "adminmenu" rồi mở menu)
#         sudo bash adminmenu.sh --install  (chỉ cài lệnh)
#         sudo bash adminmenu.sh --uninstall
#  Sau khi cài chỉ cần gõ:  adminmenu
#  Script KHÔNG in ra token ngân hàng, mật khẩu, key cron hay khoá nào.
# =============================================================================
VERSION="1.0"
DOMAIN=${NEKO_DOMAIN:-nekovpn.org}
SHOP=${NEKO_SHOP:-/var/www/shop}
PANEL_DIR=${NEKO_PANEL_DIR:-/opt/neko-panel}
PANEL_PORT=${NEKO_PANEL_PORT:-8420}
PORTAL_APP=${NEKO_PORTAL_APP:-/var/www/portal-app}
BK_ROOT=${NEKO_BACKUP_DIR:-/root/neko-backups}
SHARE=${NEKO_SHARE:-/usr/local/share/neko}
BIN_DIR=${NEKO_BIN_DIR:-/usr/local/bin}
NGINX=${NEKO_NGINX:-nginx}
SHOP_DB=${NEKO_SHOP_DB:-}
TEST_BASE=${NEKO_BANK_TEST_BASE:-}   # chỉ dùng khi thử nghiệm: gọi API ngân hàng qua máy giả
ts() { local t; t=$(date +%Y%m%d-%H%M%S); while [ -e "$BK_ROOT/$1-$t$2" ] || [ -e "$BK_ROOT/$t" ]; do sleep 1; t=$(date +%Y%m%d-%H%M%S); done; printf '%s' "$t"; }
SITES=("$DOMAIN" "shop.$DOMAIN" "you.$DOMAIN" "panel.$DOMAIN")

if [ -t 1 ]; then B=$'\e[1m'; G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; D=$'\e[2m'; C=$'\e[36m'; N=$'\e[0m'
else B=""; G=""; R=""; Y=""; D=""; C=""; N=""; fi
ok()   { echo "  ${G}✔${N} $*"; }
bad()  { echo "  ${R}✗${N} $*"; }
note() { echo "  ${Y}⚠${N} $*"; }
info() { echo "    ${D}$*${N}"; }
title() { printf '\n%s== %s ==%s\n' "$B" "$1" "$N"; }
have() { command -v "$1" >/dev/null 2>&1; }
ask() { ANS=""; read -r -u 3 -p "$1" ANS || ANS=""; ANS=${ANS#"${ANS%%[![:space:]]*}"}; ANS=${ANS%"${ANS##*[![:space:]]}"}; }
ask_secret() { SECRET=""; read -r -s -u 3 -p "$1" SECRET || SECRET=""; echo; }
pause() { local _x; echo; read -r -u 3 -p "  ▸ Nhấn Enter để quay lại menu: " _x || exit 0; }
mask() { sed -E 's/[A-Za-z0-9_-]{24,}/<an>/g; s/[0-9]{8,}/<so>/g; s/(key=)[A-Za-z0-9]+/\1<an>/g'; }
svc_state() { systemctl is-active "$1" 2>/dev/null || true; }
svc_mark() { local s; s=$(svc_state "$1"); if [ "$s" = active ]; then printf '%s✔%s' "$G" "$N"; else printf '%s✗(%s)%s' "$R" "${s:-?}" "$N"; fi; }
php_fpms() { systemctl list-units --type=service --all --no-legend 'php*-fpm*' 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i ~ /^php.*-fpm\.service$/){sub(/\.service$/,"",$i); print $i}}' | sort -u; }
db_name() {
  if [ -n "$SHOP_DB" ]; then printf '%s' "$SHOP_DB"; return; fi
  local d
  d=$(mysql -N -e "SELECT TABLE_SCHEMA FROM information_schema.TABLES WHERE TABLE_NAME='banks' AND TABLE_SCHEMA NOT IN ('mysql','information_schema','performance_schema','sys') LIMIT 1" 2>/dev/null)
  SHOP_DB=${d:-shopkey}; printf '%s' "$SHOP_DB"
}
sqlq() { mysql -N --batch "$(db_name)" -e "$1" 2>/dev/null; }
http_code() {   # http_code <tên miền> [đường dẫn] : gọi qua 127.0.0.1 để kiểm tra chính VPS này
  curl -s --noproxy '*' -o /dev/null -m 12 -w '%{http_code} %{time_total}' --resolve "$1:443:127.0.0.1" "https://$1${2:-/}" 2>/dev/null || echo "000 0"
}

# ----------------------------------------------------------------------------- website
site_info() {   # thông tin khối server của 1 tên miền từ "nginx -T": root, fastcgi_pass, proxy_pass
  $NGINX -T 2>/dev/null | python3 -c '
import json, re, sys
dom = sys.argv[1]
txt = "\n".join(l.split("#", 1)[0] for l in sys.stdin.read().splitlines())
# tách thành câu lệnh nginx theo ; { } (chịu được khối viết trên 1 dòng)
stack, servers, tok = [], [], ""
for ch in txt:
    if ch in ";{}":
        words = tok.split(); tok = ""
        if ch == "{":
            node = {"name": words[0] if words else "", "dirs": []}
            if node["name"] == "server" and not any(x["name"] == "server" for x in stack):
                servers.append(node)
            stack.append(node)
        elif ch == ";":
            if words:
                for x in stack:
                    if x["name"] == "server":
                        x["dirs"].append(words)
        else:
            if stack:
                stack.pop()
    else:
        tok += ch
out = {"found": False, "root": [], "fastcgi": [], "proxy": []}
for sv in servers:
    names = [w for d in sv["dirs"] if d[0] == "server_name" for w in d[1:]]
    if dom not in names:
        continue
    out["found"] = True
    for d in sv["dirs"]:
        k = {"root": "root", "fastcgi_pass": "fastcgi", "proxy_pass": "proxy"}.get(d[0])
        if k and len(d) > 1 and d[1] not in out[k]:
            out[k].append(d[1])
print(json.dumps(out))' "$1"
}
fpm_for() {   # dịch vụ php-fpm phục vụ socket fastcgi_pass
  local sock=$1 v f
  v=$(grep -oE 'php[0-9]+\.[0-9]+' <<< "$sock" | head -1)
  if [ -n "$v" ] && php_fpms | grep -qx "${v}-fpm"; then echo "${v}-fpm"; return; fi
  for f in /etc/php/*/fpm/pool.d/*.conf; do
    [ -f "$f" ] || continue
    if grep -qE "^[[:space:]]*listen[[:space:]]*=[[:space:]]*${sock#unix:}[[:space:]]*$" "$f"; then
      v=$(cut -d/ -f4 <<< "$f"); echo "php${v}-fpm"; return
    fi
  done
  php_fpms
}
restart_site() {
  local d=$1 j fpms=() f r code t
  title "Khởi động lại $d"
  have "$NGINX" || { bad "Không có nginx"; return; }
  j=$(site_info "$d")
  if [ "$(python3 -c 'import json,sys;print(json.loads(sys.argv[1])["found"])' "$j" 2>/dev/null)" != True ]; then
    note "Không tìm thấy khối server cho $d trong nginx (vẫn nạp lại nginx)."
  else
    python3 -c 'import json,sys
d=json.loads(sys.argv[1])
if d["root"]: print("    thư mục: " + ", ".join(d["root"]))
if d["fastcgi"]: print("    PHP qua: " + ", ".join(d["fastcgi"]))
if d["proxy"]: print("    chuyển tới: " + ", ".join(d["proxy"]))' "$j"
  fi
  if ! $NGINX -t >/dev/null 2>&1; then
    bad "Cấu hình nginx đang lỗi, KHÔNG nạp lại (website vẫn chạy bằng cấu hình cũ):"
    $NGINX -t 2>&1 | tail -5 | sed 's/^/      /'; return
  fi
  ok "Cấu hình nginx hợp lệ"
  while IFS= read -r f; do [ -n "$f" ] && fpms+=("$(fpm_for "$f")"); done < <(python3 -c 'import json,sys;[print(x) for x in json.loads(sys.argv[1])["fastcgi"]]' "$j" 2>/dev/null)
  for f in $(printf '%s\n' "${fpms[@]}" | tr ' ' '\n' | sort -u); do
    [ -n "$f" ] || continue
    if [ "$(svc_state "$f")" = active ] && systemctl reload "$f" 2>/dev/null; then ok "Đã nạp lại $f (không ngắt khách đang mua)"
    elif systemctl restart "$f" 2>/dev/null; then ok "Đã khởi động lại $f"
    else bad "Không khởi động được $f. Xem: journalctl -u $f -n 30"; fi
  done
  if [ "$d" = "shop.$DOMAIN" ]; then
    local db; for db in mariadb mysql; do
      systemctl cat "$db" >/dev/null 2>&1 || continue
      if [ "$(svc_state "$db")" = active ]; then ok "Cơ sở dữ liệu ($db) đang chạy"
      elif systemctl restart "$db"; then ok "Đã khởi động lại $db"; else bad "Không khởi động được $db"; fi
      break
    done
  fi
  if [ "$d" = "panel.$DOMAIN" ]; then
    if systemctl restart neko-panel; then
      for r in 1 2 3 4 5 6 7 8 9 10; do [ "$(svc_state neko-panel)" = active ] && break; sleep 1; done
      [ "$(svc_state neko-panel)" = active ] && ok "Đã khởi động lại neko-panel" || bad "neko-panel không chạy lại được. Xem: journalctl -u neko-panel -n 30"
    fi
  fi
  if systemctl reload nginx 2>/dev/null || systemctl restart nginx; then ok "Đã nạp lại nginx"; else bad "Không nạp lại được nginx"; fi
  sleep 1
  read -r code t <<< "$(http_code "$d" "$( [ "$d" = "panel.$DOMAIN" ] && echo /api/me || echo /)")"
  case "$code" in
    200|301|302|401) ok "$d trả lời HTTP $code trong ${t}s" ;;
    000) bad "$d không trả lời (nginx hoặc chứng chỉ?)" ;;
    *)   bad "$d trả lời HTTP $code" ;;
  esac
  if [ "$d" = "panel.$DOMAIN" ]; then
    r=$(curl -s --noproxy '*' -o /dev/null -w '%{http_code}' -m 5 "http://127.0.0.1:$PANEL_PORT/api/me" 2>/dev/null)
    [ "$r" = 401 ] && ok "Panel nội bộ 127.0.0.1:$PANEL_PORT đang chạy" || bad "Panel nội bộ trả về ${r:-000}"
  fi
}

sys_status() {
  title "CPU, RAM, ổ đĩa và tải"
  local cpus l1 l5 l15 mt ma
  cpus=$(nproc 2>/dev/null || echo 1)
  read -r l1 l5 l15 _ < /proc/loadavg
  echo "  CPU     : $cpus nhân · tải 1/5/15 phút: ${B}$l1${N} / $l5 / $l15 $(python3 -c "import sys;l=float(sys.argv[1]);c=int(sys.argv[2]);print('(cao)' if l>c else '(ổn)')" "$l1" "$cpus")"
  mt=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo); ma=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
  echo "  RAM     : dùng ${B}$((mt - ma))${N} / $mt MB ($(( (mt - ma) * 100 / (mt > 0 ? mt : 1) ))%) · swap $(free -m | awk '/Swap/{print $3"/"$2" MB"}')"
  echo "  Ổ đĩa   : $(df -h / | awk 'NR==2{print $3" / "$2" ("$5")"}') · inode $(df -i / | awk 'NR==2{print $5}')"
  echo "  Chạy được: $(uptime -p 2>/dev/null)"
  echo "  Kết nối : $(ss -Htn state established 2>/dev/null | wc -l) TCP đang mở"
  echo "  Dịch vụ : nginx $(svc_mark nginx) · $(for f in $(php_fpms); do printf '%s %s · ' "$f" "$(svc_mark "$f")"; done)mariadb $(svc_mark mariadb) · neko-panel $(svc_mark neko-panel) · cron $(svc_mark cron)"
  echo; echo "  ${B}Top 6 chương trình dùng CPU:${N}"
  ps -eo pid,pcpu,pmem,comm --sort=-pcpu | head -7 | sed 's/^/    /'
  echo "  ${B}Top 6 chương trình dùng RAM:${N}"
  ps -eo pid,pmem,rss,comm --sort=-rss | head -7 | awk 'NR==1{print "    "$0; next}{printf "    %s %s %dMB %s\n",$1,$2,$3/1024,$4}'
  if [ "$(df / | awk 'NR==2{print int($5)}')" -ge 85 ]; then note "Ổ đĩa sắp đầy: xem thư mục lớn bằng  du -xh / --max-depth=2 | sort -h | tail"; fi
}

# ----------------------------------------------------------------------------- ngân hàng
BANK_PY='
import json, os, re, sys, urllib.request
SHOP = os.environ["SHOP"]; TEST = os.environ.get("TEST_BASE", "")
BP = os.path.join(SHOP, "cron", "bank.php")
PROV = {
  "thueapibank.vn": {"mb": "historyapimbv2", "mbbank": "historyapimbv2", "bidv": "historyapibidvv2", "vcb": "historyapivcbv2",
                     "vietcombank": "historyapivcbv2", "acb": "historyapiacbv2", "vietinbank": "historyapiviettinv2", "viettinvank": "historyapiviettinv2"},
  "api.vanducdev.com": {"mb": "historyapimbbank", "mbbank": "historyapimbbank", "bidv": "historyapibidvv2", "vcb": "historyapivcbv2",
                        "vietcombank": "historyapivcbv2", "acb": "historyapiacbv2", "vietinbank": "historyapiviettinv2", "viettinvank": "historyapiviettinv2"},
}
MAP_RE = re.compile(r"(\x27([A-Za-z0-9]+)\x27\s*=>\s*\[\s*\x27api\x27\s*=>\s*\x27)(https?://[^\x27]+)(\x27\s*\])")
def mapping():
    s = open(BP, encoding="utf-8").read()
    return {m.group(2).lower(): m.group(3) for m in MAP_RE.finditer(s)}
def key_of(short):
    return re.sub(r"[^a-z0-9]", "", short.lower())
def test(url_tpl, token):
    url = url_tpl.replace("Token", token) if "Token" in url_tpl else url_tpl.rstrip("/") + "/" + token
    if TEST:
        url = re.sub(r"^https?://[^/]+", TEST, url)
    try:
        req = urllib.request.Request(url, headers={"Accept": "application/json", "User-Agent": "neko-adminmenu"})
        with urllib.request.urlopen(req, timeout=20) as r:
            d = json.loads(r.read().decode("utf-8", "ignore"))
    except Exception as e:
        return False, ("không gọi được API: %s" % str(e).replace(token, "<an>"))[:150]
    st = str(d.get("status", "")).lower()
    tx = d.get("transactions")
    if st not in ("success", "true", "1", "ok") or not isinstance(tx, list):
        msg = d.get("message") or d.get("msg") or ""
        return False, ("API trả về status=%s %s" % (d.get("status"), msg)).replace(token, "<an>")[:150]
    if tx:
        miss = [k for k in ("transactionID", "amount", "description", "type") if k not in tx[0]]
        if miss:
            return False, "dữ liệu thiếu trường %s (sai phiên bản API? cần V2)" % ", ".join(miss)
    return True, "status=success, %d giao dịch, đúng định dạng shop đọc được" % len(tx)
cmd = sys.argv[1]
if cmd == "map":
    print(json.dumps(mapping()))
elif cmd == "provider":
    hs = sorted({re.sub(r"^https?://([^/]+)/.*", r"\1", u) for u in mapping().values()})
    print(", ".join(hs))
elif cmd == "test":                      # test <short_name>  (token ở biến BANK_TOKEN)
    m = mapping(); k = key_of(sys.argv[2])
    if k not in m:
        print("không có đường dẫn API cho ngân hàng %s trong bank.php" % sys.argv[2]); sys.exit(3)
    ok, msg = test(m[k], os.environ.get("BANK_TOKEN", ""))
    print(msg); sys.exit(0 if ok else 2)
elif cmd == "switch":                    # switch <nhà cung cấp> : đổi đường dẫn API trong bank.php (ghi ra stdout)
    host = sys.argv[2]; tbl = PROV.get(host)
    s = open(BP, encoding="utf-8").read(); n = [0]
    def f(m):
        k = m.group(2).lower()
        cur = m.group(3)
        ep = (tbl or {}).get(k) or re.sub(r"^https?://[^/]+/([^/]+)/.*$", r"\1", cur)
        n[0] += 1
        return m.group(1) + "https://%s/%s/Token" % (host, ep) + m.group(4)
    out = MAP_RE.sub(f, s)
    sys.stderr.write("%d\n" % n[0])
    sys.stdout.write(out)
'
bank_py() { SHOP="$SHOP" TEST_BASE="$TEST_BASE" python3 -I -c "$BANK_PY" "$@"; }
bank_list() {
  local db; db=$(db_name)
  sqlq "SELECT id, short_name, IFNULL(accountName,''), RIGHT(IFNULL(accountNumber,''),4), status, IF(IFNULL(token,'')='', 'chưa có', CONCAT('có (', CHAR_LENGTH(token), ' ký tự)')) FROM banks ORDER BY id"
}
bank_show() {
  title "Ngân hàng đang nhận tiền (ShopKey, DB $(db_name))"
  [ -f "$SHOP/cron/bank.php" ] || { bad "Không thấy $SHOP/cron/bank.php"; return 1; }
  echo "  Nhà cung cấp API trong bank.php: ${B}$(bank_py provider)${N}"
  printf '  %-4s %-14s %-24s %-8s %-10s %s\n' ID "Ngân hàng" "Chủ tài khoản" "STK" "Trạng thái" "Token"
  local id sn an num st tk
  while IFS=$'\t' read -r id sn an num st tk; do
    [ -n "$id" ] || continue
    printf '  %-4s %-14s %-24s %-8s %-10s %s\n' "$id" "$sn" "${an:0:24}" "…$num" "$( [ "$st" = 1 ] && echo "${G}bật${N}" || echo "${D}tắt${N}")" "$tk"
  done < <(bank_list)
}
bank_test_all() {
  local id sn st tk r
  echo; echo "  ${B}Thử API của các ngân hàng đang bật:${N}"
  while IFS=$'\t' read -r id sn st; do
    [ -n "$id" ] || continue
    tk=$(sqlq "SELECT token FROM banks WHERE id=$id")
    [ -n "$tk" ] || { note "$sn (id $id): chưa có token"; continue; }
    if r=$(BANK_TOKEN=$tk bank_py test "$sn"); then ok "$sn (id $id): $r"; else bad "$sn (id $id): $r"; fi
  done < <(sqlq "SELECT id, short_name, status FROM banks WHERE status=1 ORDER BY id")
  tk=""
}
backup_banks() {
  mkdir -p "$BK_ROOT"; chmod 700 "$BK_ROOT"
  local f; f="$BK_ROOT/banks-$(ts banks .sql).sql"
  (umask 077; mysqldump "$(db_name)" banks > "$f" 2>/dev/null) && [ -s "$f" ] && { info "Đã sao lưu bảng banks: $f"; return 0; }
  bad "Không sao lưu được bảng banks, dừng lại."; return 1
}
valid_token() { [[ $1 =~ ^[A-Za-z0-9_.=-]{16,200}$ ]]; }
bank_change_token() {
  local id sn r
  ask "  ▸ Nhập ID ngân hàng cần đổi token: "; id=$ANS
  [[ $id =~ ^[0-9]+$ ]] || { bad "ID không hợp lệ"; return; }
  sn=$(sqlq "SELECT short_name FROM banks WHERE id=$id")
  [ -n "$sn" ] || { bad "Không có ngân hàng id $id"; return; }
  ask_secret "  ▸ Dán token mới của $sn (không hiện ra): "
  valid_token "$SECRET" || { bad "Token có ký tự lạ hoặc quá ngắn"; SECRET=""; return; }
  if r=$(BANK_TOKEN=$SECRET bank_py test "$sn"); then ok "Thử token mới: $r"
  else bad "Token mới chưa dùng được: $r"; SECRET=""; return; fi
  backup_banks || { SECRET=""; return; }
  printf "UPDATE banks SET token='%s' WHERE id=%s;\n" "$SECRET" "$id" | mysql "$(db_name)" && ok "Đã đổi token cho $sn (id $id). Cron nạp tiền dùng token mới ngay lần chạy tới." || bad "Không ghi được vào cơ sở dữ liệu"
  SECRET=""
}
bank_switch_provider() {
  local cur host out n bp="$SHOP/cron/bank.php" bkf
  cur=$(bank_py provider)
  echo "  Đang dùng: ${B}$cur${N}"
  echo "   1) thueapibank.vn          2) api.vanducdev.com          3) nhà cung cấp khác (giữ tên đường dẫn)"
  ask "  ▸ Chọn: "
  case $ANS in 1) host=thueapibank.vn ;; 2) host=api.vanducdev.com ;;
    3) ask "  ▸ Tên miền nhà cung cấp (ví dụ api.example.com): "; host=$ANS
       [[ $host =~ ^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || { bad "Tên miền không hợp lệ"; return; } ;;
    *) return ;; esac
  out=$(mktemp)
  n=$(bank_py switch "$host" 2>&1 >"$out")
  [ "${n:-0}" -gt 0 ] 2>/dev/null || { bad "Không tìm thấy đường dẫn API nào trong bank.php"; rm -f "$out"; return; }
  if have php && ! php -l "$out" >/dev/null 2>&1; then bad "Tệp sau khi sửa lỗi cú pháp PHP, huỷ."; rm -f "$out"; return; fi
  diff <(grep -oE 'https?://[^'"'"']+/Token' "$bp") <(grep -oE 'https?://[^'"'"']+/Token' "$out") | grep '^[<>]' | sed 's/^/    /' | head -20
  ask "  ▸ Đổi $n đường dẫn sang $host? Token trong admin cũng phải là token của $host. Gõ y để áp dụng: "
  [ "${ANS,,}" = y ] || { echo "  Đã huỷ"; rm -f "$out"; return; }
  mkdir -p "$BK_ROOT"; bkf="$BK_ROOT/bank.php-$(ts bank.php)"; cp -p "$bp" "$bkf"
  cat "$out" > "$bp"; rm -f "$out"
  ok "Đã đổi nhà cung cấp sang $host (bản cũ: $bkf)"
  info "Quay lại: cp $bkf $bp"
  bank_test_all
}
bank_toggle() {
  local id st sn act
  ask "  ▸ Nhập ID ngân hàng cần bật/tắt: "; id=$ANS
  [[ $id =~ ^[0-9]+$ ]] || { bad "ID không hợp lệ"; return; }
  st=$(sqlq "SELECT status FROM banks WHERE id=$id"); sn=$(sqlq "SELECT short_name FROM banks WHERE id=$id")
  [ -n "$st" ] || { bad "Không có ngân hàng id $id"; return; }
  if [ "$st" = 1 ]; then
    act=$(sqlq "SELECT COUNT(*) FROM banks WHERE status=1")
    [ "$act" -gt 1 ] || note "Đây là ngân hàng duy nhất đang bật: tắt đi thì khách không nạp tiền tự động được."
    ask "  ▸ Tắt $sn (id $id)? Gõ y: "; [ "${ANS,,}" = y ] || return
    sqlq "UPDATE banks SET status=0 WHERE id=$id"; ok "Đã tắt $sn"
  else
    sqlq "UPDATE banks SET status=1 WHERE id=$id"; ok "Đã bật $sn"
  fi
}
menu_bank_change() {
  bank_show || return
  echo
  echo "   1) Đổi token của một ngân hàng (thử trước khi lưu)"
  echo "   2) Đổi nhà cung cấp API (sửa bank.php, có sao lưu)"
  echo "   3) Bật / tắt một ngân hàng"
  echo "   4) Thử API của các ngân hàng đang bật"
  echo "   0) Quay lại"
  ask "  ▸ Chọn: "
  case $ANS in 1) bank_change_token ;; 2) bank_switch_provider ;; 3) bank_toggle ;; 4) bank_test_all ;; esac
}
bank_add() {
  title "Thêm ngân hàng nhận tiền thứ 2"
  bank_show || return
  local map sn key num name r n
  map=$(bank_py map)
  echo; echo "  Ngân hàng cron đọc được (theo bank.php):"
  echo "   1) MBBank     2) BIDV     3) Vietcombank     4) VietinBank     5) ACB"
  ask "  ▸ Chọn ngân hàng: "
  case $ANS in 1) sn=MBBank ;; 2) sn=BIDV ;; 3) sn=Vietcombank ;; 4) sn=VietinBank ;; 5) sn=ACB ;; *) return ;; esac
  key=$(tr 'A-Z' 'a-z' <<< "$sn")
  python3 -c 'import json,sys;sys.exit(0 if sys.argv[2] in json.loads(sys.argv[1]) else 1)' "$map" "$key" \
    || { bad "bank.php chưa có đường dẫn API cho $sn, cron sẽ bỏ qua ngân hàng này."; return; }
  ask "  ▸ Số tài khoản $sn (chỉ số): "; num=$ANS
  [[ $num =~ ^[0-9]{6,20}$ ]] || { bad "Số tài khoản chỉ gồm 6-20 chữ số"; return; }
  n=$(sqlq "SELECT COUNT(*) FROM banks WHERE accountNumber='$num'")
  [ "${n:-0}" = 0 ] || { bad "Số tài khoản này đã có trong danh sách"; return; }
  ask "  ▸ Tên chủ tài khoản (IN HOA, không dấu, ví dụ NGUYEN VAN A): "; name=$(tr 'a-z' 'A-Z' <<< "$ANS")
  [[ $name =~ ^[A-Z0-9][A-Z0-9\ ]{1,59}$ ]] || { bad "Tên chỉ gồm chữ không dấu, số và dấu cách (2-60 ký tự)"; return; }
  ask_secret "  ▸ Dán token API của tài khoản $sn này (lấy ở thueapibank.vn, không hiện ra): "
  valid_token "$SECRET" || { bad "Token có ký tự lạ hoặc quá ngắn"; SECRET=""; return; }
  if r=$(BANK_TOKEN=$SECRET bank_py test "$sn"); then ok "Thử token: $r"
  else bad "Token chưa dùng được: $r"; SECRET=""; return; fi
  echo "  Sẽ thêm: ${B}$sn${N} · STK …${num: -4} · $name · bật nhận tiền"
  ask "  ▸ Gõ y để thêm: "; [ "${ANS,,}" = y ] || { SECRET=""; echo "  Đã huỷ"; return; }
  backup_banks || { SECRET=""; return; }
  printf "INSERT INTO banks(short_name,image,accountName,accountNumber,password,token,status,is_openapi) VALUES('%s','','%s','%s','','%s',1,0);\n" \
    "$sn" "$name" "$num" "$SECRET" | mysql "$(db_name)" && ok "Đã thêm $sn. Cron nạp tiền đọc cả ngân hàng này từ lần chạy tới." || bad "Không ghi được vào cơ sở dữ liệu"
  SECRET=""
  info "Khách sẽ thấy thêm $sn ở trang nạp tiền. Vào trang quản trị ShopKey > Ngân hàng để thêm logo (ảnh) cho $sn."
  info "Nạp thử 1 khoản nhỏ vào $sn để chắc chắn tiền được cộng tự động."
}
cron_check() {
  title "Cron nạp tiền tự động"
  local last now ago w c
  crontab -l 2>/dev/null | grep -E 'bank\.php|cron\.php|queue' | mask | sed 's/^/    /'
  now=$(date +%s); last=$(sqlq "SELECT value FROM settings WHERE name='check_time_cron_bank'")
  if [[ $last =~ ^[0-9]+$ ]]; then
    ago=$((now - last))
    if [ "$ago" -le 180 ]; then ok "bank.php chạy lần cuối $ago giây trước"; else bad "bank.php đã $ago giây không chạy (cron hỏng hoặc key sai?)"; fi
  else note "Chưa đọc được thời điểm chạy gần nhất"; fi
  w=$(sqlq "SELECT COUNT(*) FROM payment_bank_invoice WHERE status='waiting'")
  c=$(sqlq "SELECT COUNT(*) FROM payment_bank_invoice WHERE status='completed' AND create_time >= UNIX_TIMESTAMP(CURDATE())")
  echo "  Hoá đơn nạp đang chờ: ${B}${w:-?}${N} · đã cộng tiền hôm nay: ${B}${c:-?}${N}"
  echo "  Nhà cung cấp API: $(bank_py provider 2>/dev/null)"
}

# ----------------------------------------------------------------------------- quản trị
nodes_status() {
  title "Các VPS node (theo Neko Panel)"
  local db="$PANEL_DIR/neko.db"
  [ -f "$db" ] || { bad "Không thấy $db"; return; }
  python3 -I - "$db" <<'PY'
import json, sqlite3, sys, time
c = sqlite3.connect(sys.argv[1], timeout=10); c.row_factory = sqlite3.Row
now = int(time.time())
cols = {r[1] for r in c.execute("PRAGMA table_info(nodes)")}
rows = c.execute("SELECT * FROM nodes ORDER BY name").fetchall()
if not rows:
    print("  Chưa có VPS nào."); sys.exit()
def g(r, k, d=None):
    return r[k] if k in cols else d
print("  %-16s %-26s %-9s %-6s %-5s %s" % ("VPS", "Trạng thái", "RAM", "Tải", "Agent", "Tự chữa"))
for r in rows:
    ls = r["last_seen"] or 0
    if not ls: st = "chờ kết nối lần đầu"
    elif now - ls > 60: st = "MẤT KẾT NỐI (%d phút)" % ((now - ls) // 60)
    elif g(r, "xray_ok") == 0: st = "XRAY KHÔNG PHẢN HỒI"
    else: st = "đang chạy"
    if g(r, "enabled", 1) == 0: st += " (đã tắt)"
    h = {}
    try: h = json.loads(g(r, "heal", "") or "{}")
    except Exception: pass
    ht = ("lần cuối " + time.strftime("%H:%M %d/%m", time.localtime(h["last"]))) if h.get("last") else ("bật" if h.get("on") else "-")
    lb = (g(r, "label", "") or "").strip() or r["name"]
    mem = "%d%%" % g(r, "mem_pct") if g(r, "mem_pct") is not None else "-"
    ld = "%.1f" % g(r, "load1") if g(r, "load1") is not None else "-"
    print("  %-16s %-26s %-9s %-6s %-5s %s" % (lb[:16], st, mem, ld, g(r, "agent_ver", "") or "?", ht))
u = {r[0]: r[1] for r in c.execute("SELECT status, COUNT(*) FROM users GROUP BY status")}
print("\n  UUID: %d đang dùng, %d chờ kích hoạt, %d hết hạn" % (u.get("active", 0), u.get("pending", 0), u.get("expired", 0)))
PY
}
backup_now() {
  title "Sao lưu ngay"
  local d db old
  mkdir -p "$BK_ROOT"; d="$BK_ROOT/$(ts x)"
  mkdir -p "$d"; chmod 700 "$BK_ROOT" "$d"
  db=$(db_name)
  if (umask 077; mysqldump --single-transaction --routines "$db" 2>/dev/null | gzip > "$d/$db.sql.gz") && [ "$(gzip -dc "$d/$db.sql.gz" 2>/dev/null | head -c 100 | wc -c)" -gt 0 ]; then
    ok "Cơ sở dữ liệu shop: $d/$db.sql.gz ($(du -h "$d/$db.sql.gz" | cut -f1))"
  else bad "Không sao lưu được cơ sở dữ liệu shop"; fi
  if [ -f "$PANEL_DIR/neko.db" ]; then
    python3 -c "import sqlite3,sys; s=sqlite3.connect(sys.argv[1]); d=sqlite3.connect(sys.argv[2]); s.backup(d); d.close(); s.close()" "$PANEL_DIR/neko.db" "$d/neko.db" \
      && chmod 600 "$d/neko.db" && ok "Cơ sở dữ liệu panel: $d/neko.db ($(du -h "$d/neko.db" | cut -f1))" || bad "Không sao lưu được neko.db"
  fi
  local tl=() p
  for p in etc/nginx "${PANEL_DIR#/}/.env" "${PANEL_DIR#/}/stats.key" "${PORTAL_APP#/}/config.php" "${SHOP#/}/config.php" "${SHOP#/}/cron/bank.php"; do [ -e "/$p" ] && tl+=("$p"); done
  (umask 077; tar -czf "$d/cauhinh.tar.gz" -C / "${tl[@]}" 2>/dev/null) \
    && ok "Cấu hình (nginx, panel .env, config.php, bank.php): $d/cauhinh.tar.gz" || note "Không gói được một số tệp cấu hình"
  crontab -l > "$d/crontab.txt" 2>/dev/null && chmod 600 "$d/crontab.txt"
  old=$(find "$BK_ROOT" -mindepth 1 -maxdepth 1 -type d -name '20*' | sort | head -n -7)
  if [ -n "$old" ]; then while IFS= read -r x; do rm -rf -- "$x"; done <<< "$old"; info "Đã xoá các bản sao lưu cũ, giữ 7 bản mới nhất"; fi
  info "Thư mục sao lưu chỉ root đọc được (chứa khoá bí mật). Tải về máy: scp -r root@<IP VPS>:$d ."
}
cron_key_rotate() {
  title "Đổi key cron của ShopKey"
  info "Key cron nằm trong đường dẫn cron (bank.php?key=...). Ai có key gọi được cron của shop."
  local old new n m code
  old=$(sqlq "SELECT value FROM settings WHERE name='key_cron_job'")
  [ -n "$old" ] || { bad "Không đọc được key_cron_job"; return; }
  [[ $old =~ ^[A-Za-z0-9]+$ ]] || { bad "Key hiện tại có ký tự lạ, không tự đổi được"; return; }
  n=$(crontab -l 2>/dev/null | OLD=$old python3 -c 'import os,sys;print(sum(1 for l in sys.stdin if "key="+os.environ["OLD"] in l))')
  echo "  Đang có $n dòng crontab dùng key hiện tại."
  ask "  ▸ Đổi sang key ngẫu nhiên mới và cập nhật crontab? Gõ y: "; [ "${ANS,,}" = y ] || return
  new=$(openssl rand -hex 16)
  local cbk; mkdir -p "$BK_ROOT"; cbk="$BK_ROOT/crontab-$(ts crontab .txt).txt"; (umask 077; crontab -l > "$cbk" 2>/dev/null)
  printf "UPDATE settings SET value='%s' WHERE name='key_cron_job';\n" "$new" | mysql "$(db_name)" 2>/dev/null
  [ "$(sqlq "SELECT value FROM settings WHERE name='key_cron_job'")" = "$new" ] || { bad "Không ghi được key mới vào cơ sở dữ liệu"; return; }
  crontab -l 2>/dev/null | OLD=$old NEW=$new python3 -c 'import os,sys;sys.stdout.write(sys.stdin.read().replace("key="+os.environ["OLD"],"key="+os.environ["NEW"]))' | crontab -
  m=$(crontab -l 2>/dev/null | NEW=$new python3 -c 'import os,sys;print(sum(1 for l in sys.stdin if "key="+os.environ["NEW"] in l))')
  if [ "$m" = "$n" ]; then ok "Đã đổi key trong cơ sở dữ liệu và $m dòng crontab"; else bad "Crontab chỉ cập nhật $m/$n dòng, xem lại bằng  crontab -e  (bản cũ: $cbk)"; fi
  sleep 6
  code=$(curl -s --noproxy '*' -m 15 --resolve "shop.$DOMAIN:443:127.0.0.1" "https://shop.$DOMAIN/cron/bank.php?key=$old" 2>/dev/null | head -c 300)
  case "$code" in *"không hợp lệ"*|*"Key"*) ok "Key cũ đã bị từ chối" ;; *) note "Chưa kiểm tra được key cũ (shop trả lời lạ)";; esac
  old=""; new=""
  info "Bản crontab cũ: $cbk"
}
ssl_check() {
  title "Chứng chỉ SSL"
  local d end days
  for d in "${SITES[@]}"; do
    end=$(echo | timeout 8 openssl s_client -servername "$d" -connect 127.0.0.1:443 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
    if [ -z "$end" ]; then bad "$d: không đọc được chứng chỉ"; continue; fi
    days=$(( ($(date -d "$end" +%s) - $(date +%s)) / 86400 ))
    if [ "$days" -ge 20 ]; then ok "$d: còn $days ngày"; elif [ "$days" -ge 0 ]; then note "$d: chỉ còn $days ngày, gia hạn sớm"; else bad "$d: ĐÃ HẾT HẠN"; fi
  done
  if have certbot; then info "certbot: $(systemctl is-active certbot.timer 2>/dev/null) (tự gia hạn). Gia hạn thử: certbot renew --dry-run"; fi
}
errors_recent() {
  title "Lỗi gần đây"
  local f
  echo "  ${B}nginx:${N}"; tail -n 8 /var/log/nginx/error.log 2>/dev/null | cut -c1-180 | mask | sed 's/^/    /'
  for f in /var/log/php*-fpm.log; do [ -f "$f" ] && { echo "  ${B}$(basename "$f"):${N}"; grep -iE 'error|warning' "$f" | tail -n 5 | cut -c1-180 | mask | sed 's/^/    /'; }; done
  echo "  ${B}neko-panel:${N}"; journalctl -u neko-panel -n 200 --no-pager -o cat 2>/dev/null | grep -iE 'error|traceback|exception' | tail -n 5 | cut -c1-180 | mask | sed 's/^/    /'
  echo "  ${B}PHP của shop (nếu có):${N}"; tail -n 5 "$SHOP/error_log" 2>/dev/null | cut -c1-180 | mask | sed 's/^/    /'
}
security_check() {
  title "Kiểm tra bảo mật nhanh"
  local s
  if have ufw; then s=$(ufw status 2>/dev/null | head -1); [[ $s == *active* && $s != *inactive* ]] && ok "Tường lửa ufw đang bật" || note "ufw đang tắt: nhớ mở/đóng cổng ở tường lửa nhà cung cấp VPS"; fi
  s=$(sshd -T 2>/dev/null | grep -E '^(permitrootlogin|passwordauthentication) ' | tr '\n' ' ')
  [ -n "$s" ] && echo "  SSH: $s"
  [[ $s == *"passwordauthentication yes"* ]] && note "SSH cho đăng nhập bằng mật khẩu: nên dùng khoá SSH và bật fail2ban"
  if have fail2ban-client; then [ "$(svc_state fail2ban)" = active ] && ok "fail2ban đang chạy" || note "fail2ban đã cài nhưng không chạy"; else note "Chưa có fail2ban (chặn dò mật khẩu SSH): apt install fail2ban"; fi
  echo "  Cổng đang mở ra Internet:"
  ss -Hltnp 2>/dev/null | awk '$4 !~ /^(127\.|\[::1\]|::1)/ {print $4, $6}' | sed -E 's/users:\(\("([^"]+)".*/\1/' | sort -u | sed 's/^/    /'
  ss -Hltn 2>/dev/null | awk '{print $4}' | grep -qE "^(0\.0\.0\.0|\*|\[::\]):$PANEL_PORT$" && bad "Panel nội bộ $PANEL_PORT đang mở ra ngoài!" || ok "Panel nội bộ chỉ nghe ở 127.0.0.1:$PANEL_PORT"
  ss -Hltn 2>/dev/null | awk '{print $4}' | grep -qE '^(0\.0\.0\.0|\*|\[::\]):3306$' && note "MariaDB nghe ở mọi địa chỉ (3306): nên để 127.0.0.1" || ok "MariaDB không mở ra ngoài"
  s=$(apt list --upgradable 2>/dev/null | grep -c -i security)
  [ "${s:-0}" -gt 0 ] && note "$s bản vá bảo mật chưa cài: apt update && apt upgrade" || ok "Không có bản vá bảo mật đang chờ"
}
stats_today() {
  title "Thống kê nhanh hôm nay (giờ VPS)"
  local n s col
  read -r n s <<< "$(sqlq "SELECT COUNT(*), IFNULL(SUM(received),0) FROM deposit_log WHERE create_time >= UNIX_TIMESTAMP(CURDATE()) AND IFNULL(is_virtual,0)=0")"
  echo "  Nạp tiền: ${B}${n:-0}${N} lần, tổng ${B}$(python3 -c "import sys;print('{:,.0f}'.format(float(sys.argv[1] or 0)).replace(',','.'))" "${s:-0}") đ${N}"
  for col in create_gettime created_at create_date create_time; do
    if [ "$(sqlq "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='$(db_name)' AND TABLE_NAME='product_orders' AND COLUMN_NAME='$col'")" = 1 ]; then
      if [ "$col" = create_time ]; then n=$(sqlq "SELECT COUNT(*) FROM product_orders WHERE create_time >= UNIX_TIMESTAMP(CURDATE())")
      else n=$(sqlq "SELECT COUNT(*) FROM product_orders WHERE $col >= CURDATE()"); fi
      echo "  Đơn hàng mới: ${B}${n:-0}${N}"; break
    fi
  done
  for col in create_date created_at create_gettime; do
    if [ "$(sqlq "SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='$(db_name)' AND TABLE_NAME='users' AND COLUMN_NAME='$col'")" = 1 ]; then
      echo "  Tài khoản mới: ${B}$(sqlq "SELECT COUNT(*) FROM users WHERE $col >= CURDATE()")${N}"; break
    fi
  done
  if [ -f "$PANEL_DIR/neko.db" ]; then
    python3 -I - "$PANEL_DIR/neko.db" <<'PY'
import sqlite3, sys, time
c = sqlite3.connect(sys.argv[1], timeout=10)
day = time.strftime("%Y-%m-%d", time.gmtime(time.time() + 7 * 3600))
b = c.execute("SELECT IFNULL(SUM(bytes),0), COUNT(*) FROM usage_daily WHERE day=?", (day,)).fetchone()
print("  Băng thông khách hôm nay: %.1f GB (%d UUID có dùng)" % (b[0] / 1024 ** 3, b[1]))
PY
  fi
}

# ----------------------------------------------------------------------------- cài đặt + menu
self_install() {
  local s; s=$(readlink -f "$0" 2>/dev/null)
  [ -f "$s" ] || { echo "Hãy chạy bằng: sudo bash adminmenu.sh"; return 1; }
  mkdir -p "$SHARE" "$BIN_DIR"
  [ "$s" = "$SHARE/adminmenu.sh" ] || install -m 700 "$s" "$SHARE/adminmenu.sh"
  printf '#!/usr/bin/env bash\nif [ "$(id -u)" != 0 ] && command -v sudo >/dev/null; then exec sudo bash %s "$@"; fi\nexec bash %s "$@"\n' "$SHARE/adminmenu.sh" "$SHARE/adminmenu.sh" > "$BIN_DIR/adminmenu"
  chmod 755 "$BIN_DIR/adminmenu"
}
header() {
  printf '\033[H\033[2J'
  local l m code t d line=""
  read -r l _ < /proc/loadavg
  m=$(awk '/MemTotal/{t=$2}/MemAvailable/{a=$2}END{printf "%d", (t-a)*100/(t?t:1)}' /proc/meminfo)
  echo "${B}${C}=================== NEKO ADMIN MENU ===================${N}"
  echo "  ${D}adminmenu v$VERSION · $(hostname) · $(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-Linux}")${N}"
  echo "  Máy chủ : tải ${B}$l${N} · RAM ${B}$m%${N} · đĩa ${B}$(df / | awk 'NR==2{print $5}')${N}"
  echo "  Dịch vụ : nginx $(svc_mark nginx) $(for f in $(php_fpms); do printf '%s %s ' "$f" "$(svc_mark "$f")"; done)mariadb $(svc_mark mariadb) panel $(svc_mark neko-panel)"
  for d in "${SITES[@]}"; do
    read -r code t <<< "$(curl -s --noproxy '*' -o /dev/null -m 4 -w '%{http_code} %{time_total}' --resolve "$d:443:127.0.0.1" "https://$d/" 2>/dev/null || echo 000)"
    case "$code" in 2*|3*|401) line+="${d%%.$DOMAIN} ${G}${code}${N}  " ;; *) line+="${d%%.$DOMAIN} ${R}${code:-000}${N}  " ;; esac
  done
  echo "  Website : $line"
  echo "${C}-------------------------------------------------------${N}"
  cat <<MENU
  ${B}WEBSITE${N}
   1) Khởi động lại $DOMAIN
   2) Khởi động lại shop.$DOMAIN
   3) Khởi động lại you.$DOMAIN
   4) Khởi động lại Neko Panel (panel.$DOMAIN)
   5) Kiểm tra CPU, RAM, ổ đĩa và tải
  ${B}NGÂN HÀNG (ShopKey)${N}
   6) Xem ngân hàng đang nhận tiền và thử API
   7) Thay đổi API Bank (đổi token / nhà cung cấp / bật-tắt)
   8) Thêm ngân hàng nhận tiền thứ 2
   9) Kiểm tra cron nạp tiền tự động
  ${B}QUẢN TRỊ${N}
  10) Tình trạng các VPS node (theo Neko Panel)
  11) Sao lưu ngay (shop + panel + cấu hình)
  12) Đổi key cron của ShopKey
  13) Kiểm tra chứng chỉ SSL
  14) Xem lỗi gần đây (nginx, PHP, panel)
  15) Kiểm tra bảo mật nhanh
  16) Thống kê nhanh hôm nay
   0) Thoát
MENU
  echo "${C}=======================================================${N}"
}
main() {
  [ "$(id -u)" = 0 ] || [ -n "${NEKO_TEST:-}" ] || { echo "Cần chạy bằng root: sudo bash $0"; exit 1; }
  { exec 3<"${NEKO_TTY:-/dev/tty}"; } 2>/dev/null || exec 3</dev/null   # đọc phím từ bàn phím kể cả khi chạy qua sudo/pipe
  case "${1:-}" in
    --install) self_install && echo "Đã cài. Gõ: adminmenu"; exit $? ;;
    --uninstall) rm -f "$BIN_DIR/adminmenu" "$SHARE/adminmenu.sh"; echo "Đã gỡ lệnh adminmenu."; exit 0 ;;
    --run) shift; "$@"; exit $? ;;          # chạy thẳng 1 mục (dùng để thử nghiệm): --run sys_status
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
  esac
  local had=0; [ -x "$BIN_DIR/adminmenu" ] && had=1
  self_install >/dev/null 2>&1 || true
  [ "$had" = 1 ] || { echo "  ${G}✔${N} Đã cài lệnh adminmenu: lần sau chỉ cần gõ adminmenu"; sleep 2; }
  while :; do
    header
    ask "  ▸ Nhập số rồi Enter: "
    case $ANS in
      1) restart_site "$DOMAIN" ;;
      2) restart_site "shop.$DOMAIN" ;;
      3) restart_site "you.$DOMAIN" ;;
      4) restart_site "panel.$DOMAIN" ;;
      5) sys_status ;;
      6) bank_show && bank_test_all ;;
      7) menu_bank_change ;;
      8) bank_add ;;
      9) cron_check ;;
      10) nodes_status ;;
      11) backup_now ;;
      12) cron_key_rotate ;;
      13) ssl_check ;;
      14) errors_recent ;;
      15) security_check ;;
      16) stats_today ;;
      0|q|Q) exit 0 ;;
      "") continue ;;
      *) echo "  ${R}✗ Chỉ nhập số từ 0 đến 16${N}"; sleep 1; continue ;;
    esac
    pause
  done
}
main "$@"
