# neko-setup

Script cài node **Xray** đa giao thức lên VPS Ubuntu/Debian. Hỏi thông tin bằng tiếng Việt, hiển thị tiến độ cài đặt, trả về các link VLESS.

## 7 cấu hình VLESS (chọn cái nào cần cài)

| # | Cấu hình | Nhóm |
|---|----------|------|
| 1 | WS 80 + ENCRYPTION | Cloudflare Origin (CloudFront) |
| 2 | WS 443 + ENCRYPTION | Cloudflare Origin (CloudFront) |
| 3 | WS 443 TLS | Cloudflare Proxy (mây cam) |
| 4 | XHTTP 443 stream-up TLS (mặc định 443) | Cloudflare Proxy (mây cam) |
| 5 | XHTTP 8443 auto TLS | Cloudflare Proxy (mây cam) |
| 6 | REALITY XHTTP 2443 | DNS-only (mây xám) |
| 7 | TCP 2053 (header http) | DNS-only (mây xám) |

Kèm: trang web mạo danh, tối ưu cho nhiều người dùng (BBR, fq, giới hạn file), lệnh `neko-check` (kiểm tra) và `neko-diag` (xem tải).

## Chuẩn bị

- **VPS** Ubuntu 20.04/22.04/24.04 hoặc Debian, quyền root. Mở firewall nhà cung cấp cho TCP 22, 80, 443 và các cổng bạn chọn (script in danh sách ở cuối).
- **Xray**: script tự cài nếu chưa có (cần bản >= 25.9.5).
- **Tên miền** trỏ về IP VPS (Cloudflare DNS khuyến nghị):
  - Host của cấu hình 3, 4, 5: bật **mây cam**.
  - Address REALITY/TCP và Origin của CloudFront: **mây xám**.
- **Cloudflare Origin cert** (cho cấu hình 1 đến 5), lưu thành `/etc/ssl/cloudflare/origin.pem` và `origin.key`. Tạo tại Cloudflare: SSL/TLS, Origin Server, Create Certificate. Chế độ SSL = **Full (strict)**, bật WebSockets, tắt Always Use HTTPS.
- **CloudFront** (cho cấu hình 1, 2): Origin = tên miền mây xám ở trên, Origin path để **trống**, IPv4-only, Protocol **HTTP only** cổng 80, Viewer **HTTP and HTTPS**, Cache **CachingDisabled**, Origin request policy **AllViewerExceptHostHeader**, Price class có Châu Á.
- **REALITY**: một website HTTPS thật hỗ trợ TLS 1.3 và h2 làm SNI.

Chỉ dùng cấu hình 6, 7 thì không cần nginx, cert hay CloudFront.

## Cài đặt

```bash
ssh -o ServerAliveInterval=30 root@IP_VPS
curl -fsSL -o neko-setup.sh https://raw.githubusercontent.com/KevinSamaVn/nekosetup/main/neko-setup.sh
sudo bash neko-setup.sh
```

Script sẽ:
1. Cho bạn **chọn cấu hình** cần cài (ví dụ `1,3,6` hoặc `all`).
2. Cho chọn **Nhanh** (dùng mặc định, chỉ hỏi tên miền) hoặc **Tuỳ chỉnh** (hỏi từng mục: address, port, host, path, SNI).
3. In bảng tóm tắt để **xem lại** (`y` cài, `n` nhập lại, `q` thoát).
4. Cài qua 11 giai đoạn có thanh tiến độ; lỗi sẽ hiện rõ và dừng. Nhật ký: `/var/log/neko-setup.log`.

Cuối cùng script in các link, kết quả `neko-check` và danh sách việc cần làm ngoài VPS.

### Chạy tự động

```bash
sudo bash neko-setup.sh -c /root/neko-setup.conf -y
```

File `.conf` dạng `KHOÁ="giá trị"` (mẫu được script lưu sẵn ở `/root/neko-setup.conf` sau lần chạy đầu). Đặt `EN_CF80`, `EN_CF443`, `EN_WS`, `EN_XS`, `EN_XA`, `EN_RE`, `EN_TCP` = `1` hoặc `0` để bật/tắt từng cấu hình.

## Sau khi cài

| Việc | Lệnh |
|------|------|
| Xem link | `cat /root/neko-links.txt` |
| Kiểm tra các đường | `neko-check` |
| Xem tải | `neko-diag` |
| **Đổi UUID** (in link mới ngay) | `sudo neko-uuid` hoặc `sudo neko-uuid UUID_MỚI` |
| **Gỡ toàn bộ** | `sudo neko-uninstall` (gõ `XOA` xác nhận) hoặc `sudo neko-uninstall -y` |
| Chạy lại | `sudo bash neko-setup.sh` (giữ UUID và khoá) |
| Log Xray | `journalctl -u xray -e --no-pager` |

`neko-uninstall` chỉ gỡ Xray/nginx nếu chính script đã cài chúng; DNS, Cloudflare, CloudFront không bị đụng tới. Nếu chưa có lệnh (cài bằng bản cũ), dùng `sudo bash neko-setup.sh --uninstall` hoặc `--new-uuid`.

Sao lưu `/root/neko-secrets.env` (UUID và khoá). Không đăng link hay file này công khai.

## Sự cố thường gặp

| Triệu chứng | Nguyên nhân |
|-------------|-------------|
| Link CloudFront chậm | Origin đang để mây cam; đổi sang tên miền mây xám + HTTP only; kiểm tra Price class |
| CloudFront 502 | Origin request policy là AllViewer, Origin path không trống, hoặc chưa bật IPv4-only |
| CloudFront lỗi, link khác chạy | Origin trong CloudFront khác tên đã nhập ở script |
| REALITY lỗi | Trang đích không hỗ trợ TLS 1.3/h2, address để mây cam, hoặc chưa mở cổng |
| Stream-up (cấu hình 4) không chạy | Cloudflare: Network > **gRPC = On**, host mây cam, dùng cổng **443** (Cloudflare chỉ proxy gRPC ở 443). Kiểm tra: `neko-check`, hoặc `curl --http2 -si -X POST -H 'Content-Type: application/grpc' https://HOST/PATH/test` phải ra 400 (403 = Cloudflare chặn) |
| WS/XHTTP lỗi TLS | Cert không phủ tên miền hoặc Cloudflare chưa Full (strict) |
| Test WebSocket bằng curl không ra 101 | Thêm `--http1.1` |

## Cảnh báo

Chỉ dùng cho máy chủ của chính bạn và tuân thủ điều khoản của nhà cung cấp VPS, Cloudflare, AWS.
