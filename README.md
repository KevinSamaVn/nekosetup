# neko-setup

Script cài node **Xray** đa giao thức lên VPS Ubuntu/Debian. Chạy một lần, trả về **6 link VLESS**:

| # | Link | Đường đi |
|---|------|----------|
| 1 | WS 443 + CloudFront | Client → CloudFront (TLS) → nginx → Xray |
| 2 | WS 80 + CloudFront | Client → CloudFront (HTTP, VLESS Encryption) → nginx → Xray |
| 3 | WS 443 | Client → Cloudflare (mây cam) → nginx → Xray |
| 4 | XHTTP 8443 | Client → Cloudflare (mây cam) → nginx → Xray |
| 5 | REALITY (XHTTP) | Client → Xray trực tiếp (mây xám) |
| 6 | TCP (header http) | Client → Xray trực tiếp (mây xám, VLESS Encryption) |

Kèm theo: trang web mạo danh, tối ưu hệ thống cho nhiều người dùng (BBR, fq, giới hạn file/kết nối), lệnh `neko-check` (kiểm tra toàn bộ) và `neko-diag` (xem tải).

Script **hỏi từng giá trị** (domain, host, SNI, path, cổng), kiểm tra dữ liệu nhập, cho xem lại rồi mới áp dụng. Không cần sửa mã nguồn.

---

## 1. Cần chuẩn bị trước

### 1.1. VPS
- Ubuntu 20.04 / 22.04 / 24.04 (đã test trên 22.04) hoặc Debian tương đương, có quyền **root**.
- IP công khai IPv4. RAM từ 512 MB.
- Mở firewall của nhà cung cấp VPS (và `ufw` nếu dùng) cho các cổng TCP: **22, 80, 443, 8443**, cộng thêm **cổng REALITY** (mặc định 2443) và **cổng TCP** (mặc định 2053).

### 1.2. Cài sẵn Xray (bản >= 25.9.5)

```bash
bash -c "$(curl -L https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
xray version
```

Bản Xray từ 26.7 trở lên bắt buộc link không có TLS (như WS 80 qua CloudFront) phải dùng VLESS Encryption. Script đã tự xử lý việc này, nhưng cả server lẫn app trên điện thoại đều phải dùng Xray đủ mới.

### 1.3. Tên miền (khuyến nghị dùng Cloudflare để quản lý DNS)

Chuẩn bị các tên miền sau (có thể là các tên miền con của cùng một domain):

| Vai trò | Ví dụ | DNS trỏ về | Mây Cloudflare |
|---------|-------|-----------|----------------|
| Host WS 443 | `ws.example.com` | IP VPS | CAM (Proxied) |
| Host XHTTP 8443 | `xh.example.com` (có thể trùng host WS) | IP VPS | CAM (Proxied) |
| Origin của CloudFront | `origin.example.com` | IP VPS | XÁM (DNS only) cho ping thấp nhất, hoặc CAM |
| Address REALITY + TCP | `direct.example.com` | IP VPS | XÁM (DNS only), bắt buộc |
| Address WS/XHTTP (tuỳ chọn) | `front.example.com` | tuỳ bạn | tuỳ bạn |
| Address CloudFront (tuỳ chọn) | `cdn.example.com` | phải phân giải ra IP của CloudFront | |

Lưu ý quan trọng:
- REALITY và TCP **không** đi qua được Cloudflare/CloudFront, bắt buộc để mây xám hoặc dùng IP thẳng.
- Origin của CloudFront phải **khác** host WS 443 (nginx dùng tên này để tách đường CloudFront có mã hoá).

### 1.4. Chứng chỉ Cloudflare Origin (cho WS 443 và XHTTP 8443)

1. Cloudflare → chọn domain → **SSL/TLS → Origin Server → Create Certificate**.
2. Chọn tên miền cần phủ (nên có cả `*.example.com`), thời hạn 15 năm.
3. Trên VPS, lưu đúng hai file này:
   - `/etc/ssl/cloudflare/origin.pem` (Origin Certificate)
   - `/etc/ssl/cloudflare/origin.key` (Private Key)

```bash
sudo mkdir -p /etc/ssl/cloudflare
sudo nano /etc/ssl/cloudflare/origin.pem     # dán certificate, Ctrl+O, Enter, Ctrl+X
sudo nano /etc/ssl/cloudflare/origin.key     # dán private key
sudo chmod 600 /etc/ssl/cloudflare/origin.key
```

Muốn đặt file ở chỗ khác: chạy script với `NEKO_CERT_FILE=/duong/dan.pem NEKO_KEY_FILE=/duong/dan.key`.

Trong Cloudflare, đặt **SSL/TLS mode = Full (strict)**, bật **Network → WebSockets**, tắt **Always Use HTTPS**.

### 1.5. CloudFront (AWS), chỉ cần nếu dùng 2 link CloudFront

Tạo một distribution với:

| Mục | Giá trị |
|-----|---------|
| Origin domain | `origin.example.com` (tên Origin ở mục 1.3) |
| Origin path | **để trống** |
| IP address type | **IPv4 only** |
| Protocol | **HTTP only** cổng 80 (nếu Origin để mây xám) hoặc **HTTPS only** cổng 443 (nếu mây cam) |
| Viewer protocol policy | **HTTP and HTTPS** |
| Allowed HTTP methods | GET, HEAD, OPTIONS, PUT, POST, PATCH, DELETE |
| Cache policy | **CachingDisabled** |
| Origin request policy | **AllViewerExceptHostHeader** (không dùng AllViewer, sẽ lỗi 502) |

Ghi lại tên distribution dạng `dxxxxxxxx.cloudfront.net`, script sẽ hỏi. Gói Free vẫn dùng được, banner "Upgrade" chỉ liên quan đến cache policy tuỳ chỉnh.

### 1.5b. Một trang đích cho REALITY
Chọn một website HTTPS thật, hỗ trợ **TLS 1.3 và h2** (ví dụ một trang lớn ở gần khu vực của bạn). Giá trị này dùng làm SNI. Script tự kiểm tra và cảnh báo nếu trang không phù hợp.

---

## 2. Tải script về VPS

Kết nối SSH bằng root (trên Termux/Android nên thêm tham số giữ kết nối):

```bash
ssh -o ServerAliveInterval=30 root@IP_VPS
```

Tải bản **raw** của script (không dùng đường link `blob`, vì đó là trang web):

```bash
curl -fsSL -o neko-setup.sh https://raw.githubusercontent.com/KevinSamaVn/nekosetup/main/neko-setup.sh
```

Hoặc dùng `wget`:

```bash
wget -O neko-setup.sh https://raw.githubusercontent.com/KevinSamaVn/nekosetup/main/neko-setup.sh
```

Nên đọc qua nội dung trước khi chạy bằng quyền root:

```bash
less neko-setup.sh
```

## 3. Chạy script

```bash
sudo bash neko-setup.sh
```

Script sẽ hỏi 5 nhóm thông tin (nhấn Enter để chấp nhận giá trị trong dấu `[ ]`):

1. **CloudFront:** address của link, Host (tên `dxxxx.cloudfront.net`), SNI, và Origin.
2. **Address chung** cho WS 443 và XHTTP 8443.
3. **WS 443:** Host, SNI, Path (ví dụ `/ws`).
4. **XHTTP 8443:** Host, SNI, Path (ví dụ `/xhttp`).
5. **REALITY + TCP:** address, SNI, Host, Path, trang đích REALITY, cổng REALITY, cổng TCP.

Nhập sai định dạng, script báo lỗi và hỏi lại ngay. Cuối cùng script in bảng tóm tắt:

- `y`: áp dụng và bắt đầu cài
- `n`: nhập lại (giữ giá trị vừa nhập làm gợi ý)
- `q`: thoát, chưa thay đổi gì

Khi cài xong, 6 link được in ra màn hình và lưu ở `/root/neko-links.txt`. Script tự chạy `neko-check` ở cuối.

### Chạy không cần hỏi (tự động hoá)

Tạo file `node.conf`:

```ini
CF_ADDR="cdn.example.com"
CF_HOST="dxxxxxxxx.cloudfront.net"
CF_SNI="dxxxxxxxx.cloudfront.net"
CF_ORIGIN="origin.example.com"
FRONT="front.example.com"
WS_HOST="ws.example.com"
WS_SNI="ws.example.com"
WS_PATH="/ws"
XH_HOST="xh.example.com"
XH_SNI="xh.example.com"
XH_PATH="/xhttp"
DIRECT="direct.example.com"
RE_HOST="www.example.net"
RE_SNI="www.example.net"
RE_PATH="/rt"
RE_TARGET="www.example.net:443"
RE_PORT="2443"
TCP_PORT="2053"
```

```bash
sudo bash neko-setup.sh -c node.conf -y
```

## 4. Sau khi cài

| Việc | Lệnh |
|------|------|
| Xem lại 6 link | `cat /root/neko-links.txt` |
| Kiểm tra toàn bộ đường đi | `neko-check` |
| Xem tải, số kết nối, giới hạn file | `neko-diag` |
| Chạy lại với giá trị đã lưu | `sudo bash neko-setup.sh -c /root/neko-setup.conf` |
| Xem log Xray | `journalctl -u xray -e --no-pager` |

Chạy lại script là an toàn: **UUID và khoá được giữ nguyên**, file cấu hình cũ được sao lưu (`config.json.bak-<thời gian>`).

Hãy sao lưu `/root/neko-secrets.env` (UUID, khoá REALITY, khoá VLESS Encryption). Mất file này thì mọi link sẽ phải phát hành lại. Không đăng file này, và không đăng link công khai vì link chứa UUID.

## 5. Xử lý sự cố

| Triệu chứng | Nguyên nhân thường gặp |
|-------------|------------------------|
| `neko-check` báo `TCP ... không nghe` | Xray hoặc nginx không chạy: xem `systemctl status xray nginx` |
| Link CloudFront không chạy, các link khác chạy | Origin trong CloudFront khác tên đã nhập ở script; DNS Origin trỏ sai IP; Protocol không khớp mây (xám = HTTP only, cam = HTTPS only) |
| CloudFront trả 502 nhanh | Origin request policy đang là AllViewer (đổi sang AllViewerExceptHostHeader), Origin path không trống, hoặc IPv4-only chưa bật |
| REALITY không kết nối | Trang đích không hỗ trợ TLS 1.3/h2; address đang để mây cam; cổng chưa mở trên firewall |
| WS/XHTTP lỗi TLS | Cert Origin không phủ tên miền; Cloudflare chưa ở chế độ Full (strict) |
| App báo lỗi VLESS không mã hoá | App dùng core Xray cũ, cập nhật app lên bản có core Xray mới |
| Test WebSocket bằng curl không ra 101 qua HTTPS | Thêm `--http1.1` (curl mặc định dùng HTTP/2) |
| Nhiều người dùng bị timeout | Chạy `neko-diag` lúc đang tải cao rồi xem mục giới hạn file và conntrack |

## 6. Các file script tạo ra

| Đường dẫn | Nội dung |
|-----------|----------|
| `/usr/local/etc/xray/config.json` | Cấu hình Xray (5 inbound) |
| `/etc/nginx/sites-available/vpn` | Cấu hình nginx |
| `/var/www/decoy/index.html` | Trang mạo danh |
| `/root/neko-secrets.env` | UUID và các khoá (giữ bí mật) |
| `/root/neko-setup.conf` | Giá trị bạn đã nhập |
| `/root/neko-links.txt` | 6 link VLESS |
| `/etc/sysctl.d/99-neko.conf` | Tối ưu kernel |
| `/usr/local/bin/neko-check`, `neko-diag` | Công cụ kiểm tra |

## Cảnh báo

Script chỉ dành cho việc quản trị máy chủ của chính bạn. Hãy tuân thủ pháp luật và điều khoản của nhà cung cấp VPS, Cloudflare và AWS.
