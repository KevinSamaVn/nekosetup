# neko-setup

Script cài node **Xray** đa giao thức lên VPS Ubuntu/Debian. Hỏi thông tin bằng tiếng Việt, hiển thị tiến độ cài đặt, trả về các link VLESS.

## 8 cấu hình VLESS (chọn cái nào cần cài)

Tên trong bảng là tên mặc định hiện trong app (đổi được ở chế độ Tuỳ chỉnh).

| # | Tên mặc định | Nhóm |
|---|--------------|------|
| 1 | VLESS WEBSOCKET 80 ENCRYPTION CLOUDFRONT | CloudFront |
| 2 | VLESS WEBSOCKET 443 ENCRYPTION TLS CLOUDFRONT | CloudFront |
| 3 | VLESS XHTTP 443 ENCRYPTION QUIC TLS PACKET-UP CLOUDFRONT | CloudFront |
| 4 | VLESS WEBSOCKET 443 ENCRYPTION TLS CLOUDFLARE PROXY | Cloudflare Proxy (mây cam) |
| 5 | VLESS XHTTP 443 ENCRYPTION QUIC TLS PACKET-UP CLOUDFLARE PROXY | Cloudflare Proxy (mây cam) |
| 6 | VLESS XHTTP 8443 ENCRYPTION TLS CLOUDFLARE PROXY | Cloudflare Proxy (mây cam) |
| 7 | VLESS XHTTP 2443 ENCRYPTION REALITY | DNS-only (mây xám) |
| 8 | VLESS TCP 2053 ENCRYPTION | DNS-only (mây xám) |

- Cả 8 cấu hình dùng **VLESS Encryption**. App phải chạy Xray-core **25.9.5 trở lên** (v2rayN, v2rayNG bản mới).
- Cấu hình 3 và 5: app nói **HTTP/3 (QUIC)** với CDN, chế độ **packet-up**, bắt buộc cổng **443**. CDN nói HTTP/1.1 hoặc HTTP/2 với VPS, nên VPS **không cần mở UDP**.
- Cấu hình 6: app nói HTTP/2, chế độ packet-up.
- Các cấu hình XHTTP có `xPaddingBytes` = `100-1000` ở cả server và link.
- Cấu hình 8: path mặc định là `/`, server nhận cả path đã nhập lẫn `/`.

## Chuẩn bị

- **VPS** Ubuntu 20.04/22.04/24.04 hoặc Debian, quyền root. Mở firewall nhà cung cấp cho TCP 22, 80, 443 và các cổng bạn chọn (script in danh sách ở cuối).
- **Xray**: script tự cài nếu chưa có (cần bản >= 25.9.5).
- **Tên miền** trỏ về IP VPS (Cloudflare DNS khuyến nghị):
  - Host của cấu hình 4, 5, 6: bật **mây cam**. Cấu hình 4 và 5 dùng chung được một host (nginx tách theo path).
  - Address REALITY/TCP và Origin của CloudFront: **mây xám**.
- **Cloudflare Origin Certificate** (cho cấu hình 1 đến 6): tạo ở **đúng zone của tên miền** mây cam, mục SSL/TLS > Origin Server > Create Certificate. Script sẽ hỏi bạn dán vào ở bước đầu tiên.
- **Cloudflare** (cho cấu hình 4, 5, 6): SSL/TLS = **Full (strict)**, bật WebSockets, tắt Always Use HTTPS. Cấu hình 5 cần thêm **Speed > Settings > Protocol Optimization > HTTP/3 = On**.
- **CloudFront** (cho cấu hình 1, 2, 3):
  - Origin = tên miền mây xám ở trên, Origin path để **trống**, IPv4-only, Protocol **HTTP only** cổng 80.
  - Origin settings: **Keep-alive timeout = 60**, **Response timeout = 60**.
  - Behavior: Viewer **HTTP and HTTPS**, Allowed HTTP methods **GET, HEAD, OPTIONS, PUT, POST, PATCH, DELETE**, Cache **CachingDisabled**, Origin request policy **AllViewerExceptHostHeader**.
  - Settings: Supported HTTP versions chọn **HTTP/2 và HTTP/3** (cấu hình 3 cần HTTP/3), Price class có Châu Á.
- **REALITY**: một website HTTPS thật hỗ trợ TLS 1.3 và h2 làm SNI.

Chỉ dùng cấu hình 7, 8 thì không cần nginx, chứng chỉ, Cloudflare hay CloudFront.

## Cài đặt

```bash
curl -fsSL -o neko-setup.sh https://raw.githubusercontent.com/KevinSamaVn/nekosetup/main/neko-setup.sh
sudo bash neko-setup.sh
```

Script sẽ:
1. **Origin Certificate**: nếu VPS đã có chứng chỉ hợp lệ thì báo và bỏ qua; nếu chưa, bạn dán Certificate rồi Private Key (dán cả hai cùng lúc cũng được, key không hiện trên màn hình). Script kiểm tra chứng chỉ đọc được, khớp với key, còn hạn, rồi tự lưu vào `/etc/ssl/cloudflare/`. Chỉ dùng cấu hình 7, 8 thì gõ `0` để bỏ qua.
2. Cho bạn **chọn cấu hình** cần cài (ví dụ `1,3,7` hoặc `all`).
3. Cho chọn **Nhanh** (dùng mặc định, chỉ hỏi tên miền) hoặc **Tuỳ chỉnh** (hỏi từng mục).
4. In bảng tóm tắt để **xem lại** (`y` cài, `n` nhập lại, `q` thoát). Nếu chứng chỉ không có tên miền của host mây cam, script cảnh báo trước (sẽ gây lỗi 526).
5. Cài qua 11 giai đoạn có thanh tiến độ; lỗi sẽ hiện rõ và dừng. Nhật ký: `/var/log/neko-setup.log`.

Cuối cùng script in các link, kết quả `neko-check` và danh sách việc cần làm ngoài VPS.

### Chạy tự động

```bash
sudo bash neko-setup.sh -c /root/neko-setup.conf -y
```

File `.conf` dạng `KHOÁ="giá trị"` (mẫu được lưu sẵn ở `/root/neko-setup.conf` sau lần chạy đầu). Đặt `EN_CF80`, `EN_CF443`, `EN_CFQ`, `EN_WS`, `EN_XQ`, `EN_XA`, `EN_RE`, `EN_TCP` = `1` hoặc `0` để bật/tắt từng cấu hình. Các khoá `..._NAME` để trống thì dùng tên mặc định. Chế độ này không hỏi chứng chỉ: hãy cài trước bằng `sudo bash neko-setup.sh --cert`.

File `.conf` của bản v5, v6 vẫn dùng được.

## Định tuyến, tăng tốc và chống ngắt

| Ở đâu | Script làm gì |
|-------|---------------|
| Link WebSocket (1, 2, 4) | Gửi kèm dữ liệu đầu tiên lúc bắt tay (`?ed=2048`), bớt một vòng chờ mỗi khi mở kết nối mới |
| Link XHTTP packet-up (3, 5, 6) | Gửi dữ liệu lên mỗi 10-20 ms thay vì 30 ms mặc định, giảm trễ chiều lên khi chơi game |
| App (3, 5) | QUIC không làm nghẽn cả kết nối khi mất một gói, hợp với mạng di động |
| Xray, DNS | Hỏi 1.1.1.1, 8.8.8.8 và DNS hệ thống cùng lúc, lấy kết quả nhanh nhất; trả kết quả đã lưu ngay rồi cập nhật ngầm; chỉ dùng IPv4 |
| Xray, định tuyến | Chặn QUIC (UDP 443) bên trong đường hầm để trình duyệt, YouTube dùng TCP ổn định hơn; chặn BitTorrent và IP nội bộ |
| Xray | Giữ kết nối đứng yên 1800 giây (mặc định Xray 300), thời gian bắt tay 8 giây cho mạng chậm |
| Xray, cấu hình 7, 8 | TCP keepalive 60 giây giữ đường qua NAT nhà mạng; bật TCP Fast Open cho app hỗ trợ |
| WebSocket | Server gửi ping mỗi 30 giây, CDN không cắt kết nối đứng yên |
| nginx | Giữ kết nối từ CDN 1000 giây, 100000 yêu cầu mỗi kết nối; 512 luồng HTTP/2 song song; gói TLS nhỏ (4 KB) để gửi đi sớm; giữ sẵn kết nối tới Xray cho XHTTP |
| Kernel | BBR + fq (luồng nhỏ như game không bị luồng tải lớn chèn), bộ đệm TCP 32 MB, `tcp_notsent_lowat` giảm hàng đợi |
| systemd | Xray và nginx tự khởi động lại sau 3 giây nếu bị dừng bất thường |

Biến môi trường để tắt hoặc chỉnh: `NEKO_WS_ED=0` (tắt early data), `NEKO_BLOCK_QUIC=0` (không chặn QUIC), `NEKO_CONN_IDLE=giây`, `NEKO_VLESS_ENC=0` (tắt VLESS Encryption). Ví dụ `sudo env NEKO_WS_ED=0 bash neko-setup.sh`. Giá trị đã đặt được giữ cho các lần chạy lại và cho `neko-uuid`; muốn đổi lại thì chạy với giá trị mới.

Lưu ý:
- Qua CDN, một kết nối XHTTP (cấu hình 3, 5, 6) bị đóng nếu không có dữ liệu chiều về trong một khoảng thời gian (CloudFront theo Response timeout, 60 giây nếu đặt như trên; Cloudflare khoảng 100 giây); app tự mở lại. Game và video gửi dữ liệu liên tục nên không bị ảnh hưởng. Kết nối cần đứng yên rất lâu (thông báo đẩy) nên dùng WebSocket.
- CloudFront tính phí theo số yêu cầu. Cấu hình 3 (packet-up) gửi một yêu cầu cho mỗi lượt dữ liệu chiều lên, nên khi chơi game hoặc gọi video số yêu cầu tăng nhanh. WebSocket (1, 2) chỉ tính một yêu cầu cho mỗi kết nối.
- Ping vẫn phụ thuộc chủ yếu vào đường đi: POP CloudFront/Cloudflare gần bạn, VPS gần POP và gần máy chủ game.

## Sau khi cài

| Việc | Lệnh |
|------|------|
| Xem link | `cat /root/neko-links.txt` |
| Kiểm tra các đường (kể cả chứng chỉ, lỗi 526, CloudFront POST/HTTP/3) | `neko-check` |
| Xem tải | `neko-diag` |
| **Đổi Origin Certificate** (khi đổi tên miền) | `sudo neko-cert` |
| **Đổi UUID** (in link mới ngay) | `sudo neko-uuid` hoặc `sudo neko-uuid UUID_MỚI` |
| **Gỡ toàn bộ** | `sudo neko-uninstall` (gõ `XOA` xác nhận) hoặc `sudo neko-uninstall -y` |
| Chạy lại | `sudo bash neko-setup.sh` (giữ UUID, khoá và chứng chỉ) |
| Log Xray | `journalctl -u xray -e --no-pager` |

`neko-uninstall` chỉ gỡ Xray/nginx nếu chính script đã cài chúng, và chỉ xoá chứng chỉ nếu chính script đã lưu nó; DNS, Cloudflare, CloudFront không bị đụng tới. Nếu chưa có các lệnh trên (cài bằng bản cũ), dùng `sudo bash neko-setup.sh --cert`, `--new-uuid` hoặc `--uninstall`.

Sao lưu `/root/neko-secrets.env` (UUID và khoá). Không đăng link hay file này công khai.

## Sự cố thường gặp

| Triệu chứng | Nguyên nhân |
|-------------|-------------|
| Cloudflare báo **526** | Origin Certificate không có tên miền của host mây cam (thường do đổi tên miền sang zone khác). Tạo chứng chỉ trong đúng zone rồi chạy `sudo neko-cert` |
| Mọi link đều lỗi ngay khi kết nối | App dùng Xray-core cũ, chưa hỗ trợ VLESS Encryption |
| Link CloudFront chậm | Origin đang để mây cam; đổi sang tên miền mây xám + HTTP only; kiểm tra Price class |
| CloudFront 502 | Origin request policy là AllViewer, Origin path không trống, hoặc chưa bật IPv4-only |
| Cấu hình 3 không chạy | CloudFront chưa bật HTTP/3, Allowed HTTP methods chưa có POST (`neko-check` báo 403), hoặc mạng chặn UDP (dùng cấu hình 1, 2) |
| Cấu hình 5 không chạy | Chưa bật HTTP/3 trên Cloudflare, host chưa mây cam, hoặc mạng chặn UDP (dùng cấu hình 4, 6) |
| WebSocket qua CDN lỗi sau khi nâng cấp | Thử xoá `?ed=2048` khỏi path trong app, hoặc cài lại với `NEKO_WS_ED=0` |
| REALITY lỗi | Trang đích không hỗ trợ TLS 1.3/h2, address để mây cam, hoặc chưa mở cổng |
| Test WebSocket bằng curl không ra 101 | Thêm `--http1.1` |

## Cảnh báo

Chỉ dùng cho máy chủ của chính bạn và tuân thủ điều khoản của nhà cung cấp VPS, Cloudflare, AWS.
