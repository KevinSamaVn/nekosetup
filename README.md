# neko-setup v8.5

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

Chạy tự động hoàn toàn (không hỏi gì):

```bash
NEKO_NODE=vn3 NEKO_PASSWORD='mật-khẩu' bash <(curl -fsSL .../neko-setup.sh) --join -y
```

Gõ một dấu cách trước `NEKO_PASSWORD` để mật khẩu không bị lưu vào lịch sử lệnh.

## Cập nhật

Cách 1: `nekomenu` → 17.

Cách 2: chạy lệnh dưới (VPS đang dùng v8.0 phải dùng lệnh này):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/KevinSamaVn/nekosetup/main/neko-setup.sh) --update
```

Cập nhật giữ nguyên cấu hình Xray, khoá panel và các mục tối ưu đã bật/tắt; agent cũng được nâng cấp nếu có bản mới.

**Từ v8.3, bản tải về được kiểm tra SHA256 trước khi dùng.** Script lấy mã đúng từ tệp `neko-setup.sh.sha256` nằm cạnh `neko-setup.sh` trên GitHub. Mã không khớp hoặc không có tệp thì script từ chối cập nhật và giữ bản đang dùng. Khi cập nhật thành công, script in ra SHA256 đã xác minh.

Khi cập nhật lên v8.3, VPS tự đổi routing Xray (xem mục *Bảo mật*). Xray khởi động lại một lần nên khách rớt kết nối vài giây. Nên cập nhật từng VPS một, lúc ít khách.

Cập nhật lên v8.5: agent lên v2.7 và cấu hình Xray được thêm `RoutingService` cùng outbound `neko-limit` (có sao lưu `config.json.bak-neko-heal-*`, chạy `xray -test` trước, lỗi thì trả lại bản cũ). Xray khởi động lại một lần nên khách rớt kết nối vài giây; cập nhật từng VPS một, lúc ít khách.

Cập nhật từ v8.3 lên v8.4 chỉ thêm mục menu 21 và 22, không đụng tới cấu hình Xray và không khởi động lại Xray.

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
| Cập nhật, dọn ổ đĩa | Cập nhật từ GitHub (có kiểm tra SHA256) trong menu; dọn nhật ký hệ thống và gói apt đã tải |
| Thiết bị đang kết nối (như v2board) | Panel → bấm vào VPS: từng UUID có danh sách thiết bị (IP, cấu hình đang dùng, lần cuối). IP của Cloudflare/CloudFront, IP nội bộ và lượt Real Delay không được tính. Thiết bị dùng UUID quản trị (link trong nekomenu) hiện ở mục riêng, không tính vào khách |
| IP thật qua CDN | nginx chỉ tin dải IP của Cloudflare và CloudFront, lấy IP thiết bị ở cuối `X-Forwarded-For` (khách không tự ghi IP giả được). Tự áp dụng khi cập nhật/đưa VPS lên panel, tự làm mới danh sách IP CDN mỗi 14 ngày |
| Kiểm tra IP thiết bị | `nekomenu` → 19 (hoặc `neko-ipcheck`): theo dõi 60 giây trong lúc bạn dùng VPN, cho biết từng cấu hình có nhận IP thật không và thiết bị nào được panel tính (IP được che bớt) |
| Công cụ | `neko-check` (kiểm tra mọi đường, tối ưu mạng, panel) · `neko-diag` · `neko-cert` · `neko-uuid` · `neko-join` · `neko-heal` · `neko-net` · `neko-ipcheck` · `neko-uninstall` |

## Bảo mật

- **Routing chặn IP nội bộ cả với tên miền (v8.3).** Xray dùng `domainStrategy: IPIfNonMatch`, nên tên miền trỏ về `127.0.0.1` hoặc dải IP nội bộ bị chặn như IP thật. Trước đây `AsIs` chỉ chặn khi khách nhập thẳng IP. VPS đã cài được tự đổi khi chạy `--update` (có sao lưu `config.json.bak-neko-rt-*`, chạy `xray -test` trước, lỗi thì trả lại bản cũ). Lần đầu gặp mỗi tên miền, Xray phải phân giải DNS trước khi chọn đường đi nên có thể chậm hơn một chút.
- **Cập nhật có kiểm tra SHA256 (v8.3).** Xem mục *Cập nhật*. Script cập nhật chạy bằng root, nên bản tải về không khớp mã thì không được dùng.
- **Tệp tạm an toàn (v8.3).** Trình cài/gỡ Xray tải về tệp tạm tạo bằng `mktemp`, không dùng tên cố định trong `/tmp`.
- **ufw (v8.3).** Script chỉ xoá quy tắc ufw do chính nó đã mở, không đụng quy tắc bạn tự thêm.
- Script không chứa token hay mật khẩu nào. Khoá của VPS lưu ở `/etc/neko-agent.env` (quyền 600).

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
17. Cập nhật nekomenu từ GitHub (có kiểm tra SHA256)
18. Dọn dung lượng ổ đĩa
19. Kiểm tra IP thiết bị kết nối (sửa nginx nếu cần)
20. Gỡ toàn bộ
21. Xem cấu hình Xray: tệp đang dùng, kết quả `xray -test`, bảng tóm tắt các inbound (tag, cổng, transport, path, host, số client). Xem toàn bộ nội dung thì mặc định ẩn UUID (giữ 8 ký tự đầu), `privateKey`, `password` và `decryption`; muốn hiện đầy đủ phải gõ `y` xác nhận. Cấu hình WebSocket còn để `host` trong `headers` (kiểu cũ, Xray báo deprecated) sẽ có cảnh báo ngay trong bảng.
22. Sửa cấu hình Xray (an toàn): mở nano (hoặc `$EDITOR`, vim, vi) trên **bản nháp**, chạy `xray -test` trước khi áp dụng, hiện thay đổi (đã ẩn khoá) và chỉ áp dụng khi bạn gõ `y`. Bản cũ được sao lưu thành `config.json.bak-neko-edit-<ngày-giờ>` (giữ 10 bản mới nhất). Nếu Xray không chạy sau khi khởi động lại thì tự trả về bản cũ. Có thêm mục khôi phục từ các bản `.bak-neko-*`. Chưa hỗ trợ Xray dùng nhiều tệp (`-confdir`).

Lưu ý khi sửa tay: Xray khởi động lại nên khách rớt vài giây, user do panel tạo được agent nạp lại sau khoảng 1 phút; đổi cổng hoặc path của inbound thì nginx phải khớp; chạy lại mục 9 sẽ tạo lại cấu hình từ thông tin đã lưu và ghi đè phần sửa tay. Đừng xoá inbound `api` hoặc inbound VLESS đang gắn với panel.

## Biến môi trường

| Biến | Tác dụng |
|---|---|
| `PANEL_URL` | Địa chỉ panel (mặc định `https://panel.nekovpn.org`) |
| `NEKO_NODE` | Tên VPS, hoặc `auto` = lấy IP |
| `NEKO_PASSWORD` | Mật khẩu thêm VPS tạo trên panel |
| `NEKO_TOKEN` | Cách cũ, dùng `AGENT_TOKEN` chung |
| `XRAY_SERVICE` | Tên dịch vụ systemd của Xray nếu không phải `xray` |
| `NEKO_SELF_URL` | Link raw của chính file này (tệp `.sha256` phải nằm ngay cạnh, cùng tên + `.sha256`) |
| `NEKO_SELF_SHA256` | Ghim mã SHA256 mong đợi của bản cập nhật, ưu tiên hơn tệp `.sha256` trên GitHub |
| `NEKO_SKIP_SHA` | `1` = bỏ qua kiểm tra SHA256 khi cập nhật (không khuyên dùng) |
| `NEKO_VLESS_ENC` | `0` = tắt VLESS Encryption (mặc định `1`, cần Xray từ 25.9.5) |
| `NEKO_WS_ED` | Early data của WebSocket trong link (mặc định `2048`, `0` = tắt) |
| `NEKO_CONN_IDLE` | Số giây Xray giữ kết nối rảnh (mặc định `1800`) |
| `NEKO_BLOCK_QUIC` | `0` = không chặn UDP 443 ở Xray (mặc định `1`) |

## Cho người quản lý repo: đăng bản mới

Mỗi lần sửa `neko-setup.sh`, tạo lại tệp mã rồi đăng **cả hai** lên GitHub cùng lúc:

```bash
sha256sum neko-setup.sh > neko-setup.sh.sha256
```

- Chỉ đăng script mà không đăng tệp `.sha256` thì mọi VPS sẽ từ chối cập nhật.
- GitHub có thể giữ bản cũ vài phút. Nếu báo mã không khớp ngay sau khi đăng, chờ vài phút rồi chạy lại.
- Tệp `.sha256` nằm cùng repo nên chống được tải hỏng hoặc đăng thiếu đồng bộ, nhưng không chống được người chiếm tài khoản GitHub. Muốn chắc hơn, ghim mã bằng `NEKO_SELF_SHA256`.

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
- v8.3: routing Xray đổi từ `AsIs` sang `IPIfNonMatch`, chặn tên miền trỏ về IP nội bộ. VPS đã cài tự được sửa khi `--update`.
- v8.3: cập nhật neko-setup kiểm tra SHA256 (tệp `neko-setup.sh.sha256`) trước khi dùng.
- v8.3: trình cài/gỡ Xray dùng tệp tạm `mktemp`.
- v8.3: không còn xoá quy tắc ufw `443/udp`, `8388/udp` và các quy tắc không do script mở.
- v8.3: địa chỉ mặc định của cấu hình 3, 4, 5 đổi thành `vnpt.nekovpn.top`.
- v8.5: giới hạn số thiết bị (IP) của từng UUID giống v2board. Panel (bản v11 trở lên) giữ chỗ cho IP vào trước; agent thêm luật vào Xray đang chạy để từ chối IP dư, không gỡ UUID, không khởi động lại Xray. Mất liên lạc với panel quá 3 phút thì tự bỏ chặn.
- v8.4: thêm `nekomenu` → 21 (xem cấu hình Xray, ẩn khoá) và 22 (sửa cấu hình Xray có kiểm tra, sao lưu, tự khôi phục).

## Gỡ

- `neko-uninstall`: gỡ toàn bộ, gồm cả agent, tự chữa, tối ưu mạng và swap do neko tạo.
- `nekomenu` → 15: chỉ gỡ agent.
- Xoá VPS khỏi panel: Panel → **Xoá VPS cũ**.
