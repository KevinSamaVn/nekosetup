# neko-setup v8.2

Một file duy nhất để dựng node VLESS (Xray) cho Neko VPN và đưa node lên **Neko Panel**.
Bản này gộp `neko-setup.sh` (v7.4) và `neko-node-install.sh` (v1.1.0). Repo: https://github.com/KevinSamaVn/nekosetup (repo cũ `neko-node` không còn cần dùng).

## Cài nhanh

Chạy bằng root trên VPS (Ubuntu/Debian):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/KevinSamaVn/nekosetup/main/neko-setup.sh) --join
```

- **VPS trắng:** cài Xray và các cấu hình VLESS, hỏi tên VPS và **mật khẩu thêm VPS**, rồi tự đưa VPS lên panel.
- **VPS đã có Xray:** bổ sung API, thống kê và access log cho Xray (có sao lưu, chạy `xray -test` trước khi áp dụng), rồi đưa lên panel.
- **VPS đã ở trên panel:** nhấn Enter ở bước mật khẩu để giữ khoá đang lưu.

**Mật khẩu thêm VPS** tạo trong Panel → **Thêm VPS mới**. Panel cấp cho mỗi VPS một **khoá riêng**, nên không cần chép `AGENT_TOKEN` nữa.

Lần sau chỉ cần gõ **`nekomenu`**.

**Cập nhật** lên bản mới trên GitHub: `nekomenu` → 17, hoặc chạy lệnh dưới (VPS đang dùng v8.0 phải dùng lệnh này):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/KevinSamaVn/nekosetup/main/neko-setup.sh) --update
```

Cập nhật giữ nguyên cấu hình Xray, khoá panel và các mục tối ưu đã bật/tắt; agent cũng được nâng cấp nếu có bản mới.

Chạy tự động hoàn toàn (không hỏi gì):

```bash
NEKO_NODE=vn3 NEKO_PASSWORD='mật-khẩu' bash <(curl -fsSL .../neko-setup.sh) --join -y
```

Gõ một dấu cách trước `NEKO_PASSWORD` để mật khẩu không bị lưu vào lịch sử lệnh.

## Tính năng

| Nhóm | Nội dung |
|---|---|
| 7 cấu hình VLESS | WS 80/443 CloudFront · WS 443 Cloudflare · XHTTP 443 QUIC · XHTTP 8443 · XHTTP REALITY 2443 · TCP 2053, đều có VLESS Encryption |
| Đưa lên Neko Panel | Dùng mật khẩu thay `NEKO_TOKEN`. Tên và link mẫu của từng cấu hình được gửi lên panel (UUID thay bằng `{uuid}`). VPS mới chờ phân loại VN/JP |
| Agent tự chữa | Kiểm tra mỗi phút và ngay khi `config.json` thay đổi. Cấu hình bị ghi đè mất API/thống kê/access log thì vá lại (sao lưu `.bak-neko-heal-*`, chạy `xray -test`), rồi khởi động lại Xray, tối đa 3 lần/giờ. Admin tự dừng Xray thì không đụng. Panel hiện "Tự chữa hh:mm" trên thẻ VPS |
| Chống ghi đè | Cấu hình do neko-setup sinh ra **luôn** có API, thống kê và access log. Cài lại (mục 9) không còn làm panel báo "Xray không phản hồi" |
| Tối ưu mạng theo vị trí | Tự nhận nước của VPS và đo độ trễ tới VNPT/Viettel/FPT, rồi chọn hồ sơ. Mọi hồ sơ đều ưu tiên khách ở Việt Nam (xem bảng dưới) |
| 4 nút bật/tắt | Giảm ping · Giảm lag · Phản hồi nhanh · Chống ngắt. Có hiệu lực ngay, không khởi động lại Xray |
| Swap | Tạo swap 1–2 GB cho VPS ít RAM, tránh hệ thống tắt Xray khi hết RAM |
| Đo tuyến về VN | Ping, giật, mất gói tới Viettel, VNPT/Vinaphone, FPT (và một IP bạn nhập) |
| Cập nhật, dọn ổ đĩa | Cập nhật từ GitHub trong menu; dọn nhật ký hệ thống và gói apt đã tải |
| Thiết bị đang kết nối (như v2board) | Panel → bấm vào VPS: từng UUID có danh sách thiết bị (IP, cấu hình đang dùng, lần cuối). IP của Cloudflare/CloudFront, IP nội bộ và lượt Real Delay không được tính. Thiết bị dùng UUID quản trị (link trong nekomenu) hiện ở mục riêng, không tính vào khách |
| IP thật qua CDN | nginx chỉ tin dải IP của Cloudflare và CloudFront, lấy IP thiết bị ở cuối `X-Forwarded-For` (khách không tự ghi IP giả được). Tự áp dụng khi cập nhật/đưa VPS lên panel, tự làm mới danh sách IP CDN mỗi 14 ngày |
| Kiểm tra IP thiết bị | `nekomenu` → 19 (hoặc `neko-ipcheck`): theo dõi 60 giây trong lúc bạn dùng VPN, cho biết từng cấu hình có nhận IP thật không và thiết bị nào được panel tính (IP được che bớt) |
| Công cụ | `neko-check` (kiểm tra mọi đường, tối ưu mạng, panel) · `neko-diag` · `neko-cert` · `neko-uuid` · `neko-join` · `neko-heal` · `neko-net` · `neko-ipcheck` · `neko-uninstall` |

## Hồ sơ tối ưu mạng

| Hồ sơ | VPS ở | Bộ đệm TCP tối đa* | initcwnd | DNS của Xray |
|---|---|---|---|---|
| `vn` | Việt Nam | 16 MB | 16 | DNS qua HTTPS (1.1.1.1, 8.8.8.8) |
| `asia` | SG, HK, TH, MY, TW, PH, ID… | 32 MB | 20 | 1.1.1.1, 8.8.8.8 |
| `east` | JP, KR, CN | 64 MB | 32 | 1.1.1.1, 8.8.8.8 |
| `far` | Mỹ, Châu Âu, Úc | 64 MB | 32 | 1.1.1.1, 8.8.8.8 |

\* Bộ đệm giảm một nửa khi RAM dưới 1,5 GB và gấp đôi khi RAM từ 8 GB. initcwnd chỉ áp dụng khi bật **Phản hồi nhanh**.

**Nền (luôn có khi đã tối ưu):** BBR + fq áp dụng ngay cho card mạng, bộ đệm theo hồ sơ, chịu tải nhiều kết nối giờ cao điểm, bảng conntrack lớn.

**4 nút bật/tắt** (`nekomenu` → 13, mặc định bật cả 4). Tắt một nút thì các giá trị của nó trở về mặc định của Linux ngay, không cần khởi động lại.

| Nút | Làm gì |
|---|---|
| 1. Giảm ping | Bớt phần trễ sinh ra trên VPS: `tcp_notsent_lowat` 16 KB, xử lý 600 gói mỗi lượt, RPS chia việc nhận gói cho nhiều nhân CPU (khi card mạng chỉ có 1 hàng đợi) |
| 2. Giảm lag, giật | Gói nhỏ đi ngay (tắt autocorking, `notsent_lowat` 8 KB), luồng ít gói như game mất gói thì gửi lại đều (`tcp_thin_linear_timeouts`), bộ đệm UDP tối thiểu 16 KB, Xray và nginx được ưu tiên CPU (nice -5) |
| 3. Phản hồi nhanh | Kết nối rảnh không bị hạ tốc (`tcp_slow_start_after_idle` 0), lượt gửi đầu lớn hơn (initcwnd theo hồ sơ), không nhớ tốc độ xấu của lần trước |
| 4. Chống ngắt | Keepalive 2 phút cho kết nối rảnh (SSH…), tự dò MTU khi gói lớn bị nuốt trên 4G, dọn kết nối chết sau khoảng 100 giây, Xray không bị hệ thống tắt khi hết RAM (`OOMScoreAdjust` -900) và tự chạy lại nếu bị dừng. Cấu hình Xray giữ kết nối rảnh 30 phút, WebSocket gửi nhịp 30 giây qua CDN (thiếu thì thêm bằng `neko-net fix-xray`) |

Ping chủ yếu do khoảng cách và tuyến cáp giữa khách và VPS; các nút trên chỉ bớt phần trễ phát sinh trên VPS.

Dòng lệnh: `neko-net status` · `neko-net all` · `neko-net off-all` · `neko-net lag off` · `neko-net swap on` · `neko-net test` · `neko-net help`.

**Mẹo giảm ping khi chơi game:**
- Chọn VPS gần máy chủ game: game máy chủ Việt Nam thì dùng VPS Việt Nam; game máy chủ Singapore/Hồng Kông thì dùng VPS ở đó. VPS Việt Nam đi quốc tế bị ảnh hưởng mỗi khi cáp quang biển gặp sự cố.
- Dùng cấu hình **REALITY 2443** hoặc **TCP 2053** (đi thẳng tới VPS). Các cấu hình qua CDN thêm một chặng; XHTTP packet-up chậm nhất với game.
- Tắt mux trong app khi chơi game.

## nekomenu

1–10: như bản cũ (kiểm tra, link, đổi UUID, chứng chỉ, tải, khởi động lại, nhật ký, chẩn đoán, cài lại, cập nhật Xray).

11. Đưa VPS lên Neko Panel
12. Agent tự chữa (bật / tắt / chữa ngay / nhật ký)
13. Tối ưu mạng: 4 nút bật/tắt, swap, bật tất cả, đổi hồ sơ, đo tuyến, xem chi tiết, bỏ tối ưu
14. Tình trạng agent
15. Gỡ agent
16. Đo ping, giật, mất gói về Viettel/VNPT/FPT
17. Cập nhật nekomenu từ GitHub
18. Dọn dung lượng ổ đĩa
19. Kiểm tra IP thiết bị kết nối (sửa nginx nếu cần)
20. Gỡ toàn bộ

## Biến môi trường

`PANEL_URL` (mặc định `https://panel.nekovpn.org`) · `NEKO_NODE` (tên VPS, hoặc `auto` = lấy IP) · `NEKO_PASSWORD` · `NEKO_TOKEN` (cách cũ, dùng AGENT_TOKEN chung) · `XRAY_SERVICE` · `NEKO_SELF_URL` (link raw của chính file này).

## Đã sửa so với v7.4

- Cài lại xoá mất API, thống kê và access log, làm panel báo "Xray không phản hồi" và khách mới không dùng được (sự cố 16/12).
- Chạy bằng `bash <(curl …)` thì không cài được `nekomenu` (thiếu tệp ở `/usr/local/share/neko`).
- `default_qdisc = fq` chỉ có hiệu lực sau khi khởi động lại VPS; nay áp dụng ngay.
- CloudFront làm Xray thấy IP của CDN thay vì IP khách.
- Chẩn đoán (mục 8) tắt access log trong lúc chạy, làm agent không kích hoạt được UUID.
- Lấy nhầm UUID của khách (`…@neko`) làm UUID quản trị khi thiếu `/root/neko-secrets.env`.
- `trustedXForwardedFor` đặt `X-Real-IP` lên đầu (nginx luôn tự ghi header này), để khách không giả IP bằng `CF-Connecting-IP`.
- v8.1: dòng "Lỗi ở dòng …" hiện ra vô cớ khi cài lại trên VPS đã có agent.
- v8.2: VPS cài bằng v7.4 chỉ tin IP Cloudflare, nên khách dùng cấu hình CloudFront không hiện thiết bị trên panel.
- v8.2: kết nối bằng UUID quản trị bị agent bỏ qua hoàn toàn, nên thử VPN bằng link trong nekomenu không thấy gì trên panel.

## Gỡ

- `neko-uninstall`: gỡ toàn bộ, gồm cả agent, tự chữa, tối ưu mạng và swap do neko tạo.
- `nekomenu` → 15: chỉ gỡ agent.
- Xoá VPS khỏi panel: Panel → **Xoá VPS cũ**.

Script không chứa token hay mật khẩu nào. Khoá của VPS lưu ở `/etc/neko-agent.env` (quyền 600).
