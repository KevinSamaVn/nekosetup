# neko-setup

Script cài node **Xray** đa giao thức lên VPS Ubuntu/Debian. Hỏi thông tin bằng tiếng Việt, hiển thị tiến độ cài đặt, trả về các link VLESS.

## 7 cấu hình VLESS (chọn cái nào cần cài)

Tên trong bảng là tên mặc định hiện trong app (đổi được ở chế độ Tuỳ chỉnh).

| # | Tên mặc định | Nhóm |
|---|--------------|------|
| 1 | VLESS WEBSOCKET 80 ENCRYPTION CLOUDFRONT | CloudFront |
| 2 | VLESS WEBSOCKET 443 ENCRYPTION TLS CLOUDFRONT | CloudFront |
| 3 | VLESS WEBSOCKET 443 ENCRYPTION TLS CLOUDFLARE PROXY | Cloudflare Proxy (mây cam) |
| 4 | VLESS XHTTP 443 ENCRYPTION QUIC TLS PACKET-UP CLOUDFLARE PROXY | Cloudflare Proxy (mây cam) |
| 5 | VLESS XHTTP 8443 ENCRYPTION TLS CLOUDFLARE PROXY | Cloudflare Proxy (mây cam) |
| 6 | VLESS XHTTP 2443 ENCRYPTION REALITY | DNS-only (mây xám) |
| 7 | VLESS TCP 2053 ENCRYPTION | DNS-only (mây xám) |

- Cả 7 cấu hình dùng **VLESS Encryption**. App phải chạy Xray-core **25.9.5 trở lên** (v2rayN, v2rayNG bản mới).
- Các cấu hình XHTTP (4, 5, 6) có `xPaddingBytes` = `100-1000` ở cả server và link.
- Cấu hình 4: app nói **HTTP/3 (QUIC)** với Cloudflare, chế độ **packet-up**, bắt buộc cổng **443**. Cloudflare nói HTTP/2 hoặc HTTP/1.1 với VPS, nên VPS **không cần mở UDP**.
- Cấu hình 5: app nói HTTP/2, chế độ **packet-up** (chế độ duy nhất qua được Cloudflare ở cổng khác 443).
- Cấu hình 7: path mặc định là `/`, vì nhiều app làm mất path khi xuất link. Server nhận cả path đã nhập lẫn `/`.

Kèm theo: trang web mạo danh, tối ưu giữ kết nối lâu dài (xem bên dưới), và các lệnh `neko-check`, `neko-diag`, `neko-uuid`, `neko-uninstall`.

## Chuẩn bị

- **VPS** Ubuntu 20.04/22.04/24.04 hoặc Debian, quyền root. Mở firewall nhà cung cấp cho TCP 22, 80, 443 và các cổng bạn chọn (script in danh sách ở cuối).
- **Xray**: script tự cài nếu chưa có (cần bản >= 25.9.5).
- **Tên miền** trỏ về IP VPS (Cloudflare DNS khuyến nghị):
  - Host của cấu hình 3, 4, 5: bật **mây cam**. Cấu hình 3 và 4 dùng chung được một host (nginx tách theo path).
  - Address REALITY/TCP và Origin của CloudFront: **mây xám**.
- **Cloudflare** (cho cấu hình 3, 4, 5):
  - SSL/TLS = **Full (strict)**, bật WebSockets, tắt Always Use HTTPS.
  - Cấu hình 4: **Speed > Settings > Protocol Optimization > HTTP/3 = On**. Dùng cổng **443**, vì Cloudflare chỉ nhận QUIC ở cổng 443.
- **Cloudflare Origin cert** (cho cấu hình 1 đến 5), lưu thành `/etc/ssl/cloudflare/origin.pem` và `origin.key`. Tạo tại Cloudflare: SSL/TLS, Origin Server, Create Certificate.
- **CloudFront** (cho cấu hình 1, 2): Origin = tên miền mây xám ở trên, Origin path để **trống**, IPv4-only, Protocol **HTTP only** cổng 80, Viewer **HTTP and HTTPS**, Cache **CachingDisabled**, Origin request policy **AllViewerExceptHostHeader**, Price class có Châu Á.
- **REALITY**: một website HTTPS thật hỗ trợ TLS 1.3 và h2 làm SNI.

Chỉ dùng cấu hình 6, 7 thì không cần nginx, cert, Cloudflare hay CloudFront.

## Cài đặt

```bash
curl -fsSL -o neko-setup.sh https://raw.githubusercontent.com/KevinSamaVn/nekosetup/main/neko-setup.sh
sudo bash neko-setup.sh
```

Script sẽ:
1. Cho bạn **chọn cấu hình** cần cài (ví dụ `1,3,6` hoặc `all`).
2. Cho chọn **Nhanh** (dùng mặc định, chỉ hỏi tên miền) hoặc **Tuỳ chỉnh** (hỏi từng mục: address, port, host, path, SNI, tên cấu hình).
3. In bảng tóm tắt để **xem lại** (`y` cài, `n` nhập lại, `q` thoát).
4. Cài qua 11 giai đoạn có thanh tiến độ; lỗi sẽ hiện rõ và dừng. Nhật ký: `/var/log/neko-setup.log`.

Cuối cùng script in các link, kết quả `neko-check` và danh sách việc cần làm ngoài VPS.

### Chạy tự động

```bash
sudo bash neko-setup.sh -c /root/neko-setup.conf -y
```

File `.conf` dạng `KHOÁ="giá trị"` (mẫu được script lưu sẵn ở `/root/neko-setup.conf` sau lần chạy đầu). Đặt `EN_CF80`, `EN_CF443`, `EN_WS`, `EN_XQ`, `EN_XA`, `EN_RE`, `EN_TCP` = `1` hoặc `0` để bật/tắt từng cấu hình. Các khoá `..._NAME` để trống thì dùng tên mặc định.

File `.conf` của bản v5 vẫn dùng được: ô số 4 (stream-up, `XS_*`) tự chuyển sang XHTTP QUIC (`XQ_*`) với cổng 443.

## Giữ kết nối ổn định

| Ở đâu | Thay đổi |
|-------|----------|
| Xray | Kết nối không có dữ liệu được giữ 1800 giây (mặc định Xray chỉ 300), thời gian bắt tay 8 giây cho mạng chậm. Đổi bằng `NEKO_CONN_IDLE` |
| Xray, cấu hình 6 và 7 | Bật TCP keepalive (60 giây) để nhà mạng không xoá đường đi khi kết nối đứng yên |
| WebSocket | Server gửi ping mỗi 30 giây, Cloudflare/CloudFront không cắt kết nối đứng yên |
| nginx | Giữ kết nối từ Cloudflare/CloudFront 1000 giây, tối đa 100000 yêu cầu mỗi kết nối; giữ sẵn kết nối tới Xray cho XHTTP |
| Kernel | BBR + fq, bộ đệm TCP lớn hơn (32 MB) cho đường truyền mất gói |
| App (cấu hình 4) | QUIC không bị nghẽn cả kết nối khi mất một gói, hợp với mạng di động |

Lưu ý: Cloudflare tự đóng một yêu cầu XHTTP nếu VPS không gửi dữ liệu trong khoảng 100 đến 120 giây; app sẽ tự mở lại. Kết nối cần đứng yên rất lâu (ví dụ thông báo đẩy) nên dùng cấu hình WebSocket.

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
| Mọi link đều lỗi ngay khi kết nối | App dùng Xray-core cũ, chưa hỗ trợ VLESS Encryption |
| XHTTP QUIC (cấu hình 4) không chạy | Chưa bật HTTP/3 trên Cloudflare, host chưa mây cam, cổng khác 443, hoặc mạng chặn UDP (đổi sang cấu hình 5). Kiểm tra bằng `neko-check` |
| REALITY lỗi | Trang đích không hỗ trợ TLS 1.3/h2, address để mây cam, hoặc chưa mở cổng |
| WS/XHTTP lỗi TLS | Cert không phủ tên miền hoặc Cloudflare chưa Full (strict) |
| Test WebSocket bằng curl không ra 101 | Thêm `--http1.1` |

## Cảnh báo

Chỉ dùng cho máy chủ của chính bạn và tuân thủ điều khoản của nhà cung cấp VPS, Cloudflare, AWS.
