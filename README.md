# neko-setup

Script cài node **Xray** đa giao thức lên VPS Ubuntu/Debian. Hỏi thông tin bằng tiếng Việt, hiển thị tiến độ cài đặt, trả về các link VLESS.

## 7 cấu hình VLESS (chọn cái nào cần cài)

Tên trong bảng là tên mặc định hiện trong app (đổi được ở chế độ Tuỳ chỉnh).

| # | Tên mặc định | Nhóm |
|---|--------------|------|
| 1 | VLESS WS 80 ENCRYPTION CLOUDFRONT | CloudFront |
| 2 | VLESS WS 443 ENCRYPTION TLS CLOUDFRONT | CloudFront |
| 3 | VLESS WS 443 ENCRYPTION TLS CLOUDFLARE PROXY | Cloudflare Proxy (mây cam) |
| 4 | VLESS XHTTP 443 ENCRYPTION QUIC TLS PACKET-UP CLOUDFLARE PROXY | Cloudflare Proxy (mây cam) |
| 5 | VLESS XHTTP 8443 ENCRYPTION TLS CLOUDFLARE PROXY | Cloudflare Proxy (mây cam) |
| 6 | VLESS XHTTP 2443 ENCRYPTION REALITY | DNS-only (mây xám) |
| 7 | VLESS TCP 2053 ENCRYPTION | DNS-only (mây xám) |

- Cả 7 cấu hình dùng **VLESS Encryption**. App phải chạy Xray-core **25.9.5 trở lên** (v2rayN, v2rayNG bản mới).
- CloudFront (1, 2) chỉ dùng WebSocket: mỗi kết nối chỉ tính một yêu cầu, chi phí CloudFront dễ kiểm soát.
- Cấu hình 4: app nói **HTTP/3 (QUIC)** với Cloudflare, chế độ **packet-up**, bắt buộc cổng **443**. Cloudflare nói HTTP/1.1 hoặc HTTP/2 với VPS, nên VPS **không cần mở UDP**. Address dùng cho cấu hình này phải thông **UDP 443**; với address chỉ thông TCP, đổi `alpn` trong app từ `h3` thành `h2` (VPS vẫn nhận).
- Cấu hình 5: app nói HTTP/2, chế độ **auto** (app tự chọn; qua TLS sẽ là packet-up). Stream-up không dùng được ở đây vì Cloudflare chỉ cho gRPC/stream-up đi qua cổng 443. VPS nhận cấu hình này ở **cả cổng 8443 và 443**: address không thông cổng 8443 thì đổi port trong app thành 443.
- Các cấu hình XHTTP có `xPaddingBytes` = `100-1000` ở cả server và link.
- Cấu hình 7: path mặc định là `/`, server nhận cả path đã nhập lẫn `/`.

**v7.4:** mục chẩn đoán (`nekomenu` 8) giải thích đúng lỗi `handshake failed > EOF`, tách lỗi WebSocket, và thêm bảng theo từng tên miền/cổng từ nginx để biết lỗi nằm ở cấu hình nào.

**v7.3:** đổi tên WEBSOCKET thành WS; cấu hình 5 chuyển sang `mode=auto` và nhận thêm cổng 443; bắt tay VLESS Encryption không còn khoảng chờ ngẫu nhiên (Real delay nhanh và đều hơn); bỏ early data ở cấu hình 1 (HTTP cổng 80 không mã hoá, dễ bị thiết bị nhà mạng chặn header lớn); thêm mục chẩn đoán lỗi kết nối trong `nekomenu`. Chạy lại script rồi **gửi lại toàn bộ link mới** cho khách (link cũ vẫn chạy nhưng chậm hơn).

**v7.2:** thêm menu lệnh `nekomenu`.

**v7.1:** bỏ cấu hình XHTTP QUIC qua CloudFront của bản 7.0 vì CloudFront tính phí theo từng yêu cầu, packet-up làm số yêu cầu tăng rất nhanh khi nhiều người dùng. Chạy lại script trên node đang dùng 7.0 sẽ tự gỡ cấu hình đó; file `.conf` cũ vẫn dùng được.

## Chuẩn bị

- **VPS** Ubuntu 20.04/22.04/24.04 hoặc Debian, quyền root. Mở firewall nhà cung cấp cho TCP 22, 80, 443 và các cổng bạn chọn (script in danh sách ở cuối).
- **Xray**: script tự cài nếu chưa có (cần bản >= 25.9.5).
- **Tên miền** trỏ về IP VPS (Cloudflare DNS khuyến nghị):
  - Host của cấu hình 3, 4, 5: bật **mây cam**. Cấu hình 3 và 4 dùng chung được một host (nginx tách theo path).
  - Address REALITY/TCP và Origin của CloudFront: **mây xám**.
- **Cloudflare Origin Certificate** (cho cấu hình 1 đến 5): tạo ở **đúng zone của tên miền** mây cam, mục SSL/TLS > Origin Server > Create Certificate. Script sẽ hỏi bạn dán vào ở bước đầu tiên.
- **Cloudflare** (cho cấu hình 3, 4, 5): SSL/TLS = **Full (strict)**, bật WebSockets, tắt Always Use HTTPS. Cấu hình 4 cần thêm **Speed > Settings > Protocol Optimization > HTTP/3 = On**.
- **CloudFront** (cho cấu hình 1, 2):
  - Origin = tên miền mây xám ở trên, Origin path để **trống**, IPv4-only, Protocol **HTTP only** cổng 80, Origin HTTP version **HTTP/1.1**, Response completion timeout **tắt**.
  - Behavior: Viewer **HTTP and HTTPS**, Allowed HTTP methods **GET, HEAD** là đủ, Compress objects automatically **No**, Cache **CachingDisabled**, Origin request policy **AllViewerExceptHostHeader**.
  - Settings: Price class có Châu Á (hoặc tất cả edge).
- **REALITY**: một website HTTPS thật hỗ trợ TLS 1.3 và h2 làm SNI.

Chỉ dùng cấu hình 6, 7 thì không cần nginx, chứng chỉ, Cloudflare hay CloudFront.

## Cài đặt

```bash
curl -fsSL -o neko-setup.sh https://raw.githubusercontent.com/KevinSamaVn/nekosetup/main/neko-setup.sh
sudo bash neko-setup.sh
```

Script sẽ:
1. **Origin Certificate**: nếu VPS đã có chứng chỉ hợp lệ thì báo và bỏ qua; nếu chưa, bạn dán Certificate rồi Private Key (dán cả hai cùng lúc cũng được, key không hiện trên màn hình). Script kiểm tra chứng chỉ đọc được, khớp với key, còn hạn, rồi tự lưu vào `/etc/ssl/cloudflare/`. Chỉ dùng cấu hình 6, 7 thì gõ `0` để bỏ qua.
2. Cho bạn **chọn cấu hình** cần cài (ví dụ `1,3,7` hoặc `all`).
3. Cho chọn **Nhanh** (dùng mặc định, chỉ hỏi tên miền) hoặc **Tuỳ chỉnh** (hỏi từng mục).
4. In bảng tóm tắt để **xem lại** (`y` cài, `n` nhập lại, `q` thoát). Nếu chứng chỉ không có tên miền của host mây cam, script cảnh báo trước (sẽ gây lỗi 526).
5. Cài qua 11 giai đoạn có thanh tiến độ; lỗi sẽ hiện rõ và dừng. Nhật ký: `/var/log/neko-setup.log`.

Cuối cùng script in các link, kết quả `neko-check` và danh sách việc cần làm ngoài VPS.

### Chạy tự động

```bash
sudo bash neko-setup.sh -c /root/neko-setup.conf -y
```

File `.conf` dạng `KHOÁ="giá trị"` (mẫu được lưu sẵn ở `/root/neko-setup.conf` sau lần chạy đầu). Đặt `EN_CF80`, `EN_CF443`, `EN_WS`, `EN_XQ`, `EN_XA`, `EN_RE`, `EN_TCP` = `1` hoặc `0` để bật/tắt từng cấu hình. Các khoá `..._NAME` để trống thì dùng tên mặc định. Chế độ này không hỏi chứng chỉ: hãy cài trước bằng `sudo bash neko-setup.sh --cert`.

File `.conf` của bản v5, v6, v7.0 vẫn dùng được (khoá `EN_CFQ`, `CFQ_...` của 7.0 được bỏ qua).

## Định tuyến, tăng tốc và chống ngắt

| Ở đâu | Script làm gì |
|-------|---------------|
| VLESS Encryption | Bắt tay không có khoảng chờ ngẫu nhiên (padding `100-111-555`, không delay), gói bắt tay đầu luôn vừa với early data |
| Link WebSocket (2, 3) | Gửi kèm dữ liệu đầu tiên lúc bắt tay (`?ed=2048`), bớt một vòng chờ mỗi khi mở kết nối mới. Cấu hình 1 (cổng 80) không dùng để tránh thiết bị nhà mạng chặn |
| Link XHTTP (4, 5) | Khi chạy packet-up, gửi dữ liệu lên mỗi 10-20 ms thay vì 30 ms mặc định, giảm trễ chiều lên khi chơi game |
| App (4) | QUIC không làm nghẽn cả kết nối khi mất một gói, hợp với mạng di động |
| Xray, DNS | Hỏi 1.1.1.1, 8.8.8.8 và DNS hệ thống cùng lúc, lấy kết quả nhanh nhất; trả kết quả đã lưu ngay rồi cập nhật ngầm; chỉ dùng IPv4 |
| Xray, định tuyến | Chặn QUIC (UDP 443) bên trong đường hầm để trình duyệt, YouTube dùng TCP ổn định hơn; chặn BitTorrent và IP nội bộ |
| Xray | Giữ kết nối đứng yên 1800 giây (mặc định Xray 300), thời gian bắt tay 8 giây cho mạng chậm |
| Xray, cấu hình 6, 7 | TCP keepalive 60 giây giữ đường qua NAT nhà mạng; bật TCP Fast Open cho app hỗ trợ |
| WebSocket | Server gửi ping mỗi 30 giây, CDN không cắt kết nối đứng yên |
| nginx | Giữ kết nối từ CDN 1000 giây, 100000 yêu cầu mỗi kết nối; 512 luồng HTTP/2 song song; gói TLS nhỏ (4 KB) để gửi đi sớm; giữ sẵn kết nối tới Xray cho XHTTP |
| Kernel | BBR + fq (luồng nhỏ như game không bị luồng tải lớn chèn), bộ đệm TCP 32 MB, `tcp_notsent_lowat` giảm hàng đợi |
| systemd | Xray và nginx tự khởi động lại sau 3 giây nếu bị dừng bất thường |

Biến môi trường để tắt hoặc chỉnh: `NEKO_WS_ED=0` (tắt early data), `NEKO_BLOCK_QUIC=0` (không chặn QUIC), `NEKO_CONN_IDLE=giây`, `NEKO_VLESS_ENC=0` (tắt VLESS Encryption), `NEKO_VLESS_PAD=default` (dùng padding mặc định của Xray, có khoảng chờ). Ví dụ `sudo env NEKO_WS_ED=0 bash neko-setup.sh`. Giá trị đã đặt được giữ cho các lần chạy lại và cho `neko-uuid`; muốn đổi lại thì chạy với giá trị mới.

Lưu ý:
- Qua Cloudflare, một kết nối XHTTP (cấu hình 4, 5) bị đóng nếu không có dữ liệu chiều về khoảng 100 giây; app tự mở lại. Game và video gửi dữ liệu liên tục nên không bị ảnh hưởng. Kết nối cần đứng yên rất lâu (thông báo đẩy) nên dùng WebSocket.
- Ping vẫn phụ thuộc chủ yếu vào đường đi: POP CloudFront/Cloudflare gần bạn, VPS gần POP và gần máy chủ game.

## Menu lệnh: `nekomenu`

Gõ `nekomenu` (không cần nhớ lệnh nào khác), nhập số thứ tự rồi Enter:

```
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
```

- Đầu menu hiện trạng thái Xray, nginx và số cấu hình đang có.
- Mục 3 hỏi lại trước khi đổi: gõ `y` để tạo UUID ngẫu nhiên, dán UUID nếu muốn dùng UUID của bạn, Enter để huỷ.
- Mục 8 bật nhật ký chi tiết của Xray và nginx, chờ bạn test Real delay / kết nối trên app, rồi tóm tắt:
  - bao nhiêu kết nối tới được VPS và lỗi nào gặp nhiều nhất;
  - bảng theo từng `cổng tên-miền`: số kết nối WS, số yêu cầu XHTTP GET/POST, số phiên XHTTP **có tải xuống nhưng không có tải lên** (dữ liệu chiều lên bị chặn/trễ trên đường đi), số lỗi 4xx/5xx;
  - `handshake failed > EOF` nghĩa là kết nối bị đóng trước khi có dữ liệu VLESS (app bỏ cuộc vì timeout, hoặc máy quét Internet dò cổng TCP 2053/2443), **không phải sai khoá**; sai khoá hiện là `message authentication failed`.
  
  Nếu app báo timeout mà VPS không ghi nhận gì, lỗi nằm trên đường đi (address, nhà mạng, CDN). Nhật ký đầy đủ lưu ở `/root/neko-diag-*.txt`. Xray khởi động lại 2 lần trong lúc chẩn đoán.
- Mục 10 sao lưu Xray cũ, cài bản mới, kiểm tra cấu hình và khởi động lại; nếu bản mới không chạy được thì tự trả về bản cũ.
- Mục 11 vẫn yêu cầu gõ `XOA` để xác nhận.
- Chạy bằng user thường thì `nekomenu` tự gọi `sudo`.
- Node đang chạy bản cũ (chưa có `nekomenu`): tải bản mới rồi chạy `sudo bash neko-setup.sh --menu`. Lệnh này cài `nekomenu` và mở menu luôn, không cài lại node.

## Sau khi cài

| Việc | Lệnh |
|------|------|
| **Mở menu lệnh** | `nekomenu` |
| Xem link | `cat /root/neko-links.txt` |
| Kiểm tra các đường (kể cả chứng chỉ, lỗi 526, HTTP/3 của Cloudflare) | `neko-check` |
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
| Cấu hình 4 không chạy | Chưa bật HTTP/3 trên Cloudflare, host chưa mây cam, hoặc address/mạng không thông UDP 443 (đổi `alpn` thành `h2`, hoặc dùng cấu hình 3, 5) |
| Cấu hình 5 không chạy với address khác | Address không thông cổng 8443: đổi port trong app thành 443 |
| Real delay lúc được lúc timeout | Chạy `nekomenu` mục 8 trong lúc test để biết lỗi nằm ở VPS hay trên đường đi |
| WebSocket qua CDN lỗi sau khi nâng cấp | Thử xoá `?ed=2048` khỏi path trong app, hoặc cài lại với `NEKO_WS_ED=0` |
| REALITY lỗi | Trang đích không hỗ trợ TLS 1.3/h2, address để mây cam, hoặc chưa mở cổng |
| Test WebSocket bằng curl không ra 101 | Thêm `--http1.1` |

## Cảnh báo

Chỉ dùng cho máy chủ của chính bạn và tuân thủ điều khoản của nhà cung cấp VPS, Cloudflare, AWS.
