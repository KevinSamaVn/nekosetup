# neko-setup v8.0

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

## Tính năng

| Nhóm | Nội dung |
|---|---|
| 7 cấu hình VLESS | WS 80/443 CloudFront · WS 443 Cloudflare · XHTTP 443 QUIC · XHTTP 8443 · XHTTP REALITY 2443 · TCP 2053, đều có VLESS Encryption |
| Đưa lên Neko Panel | Dùng mật khẩu thay `NEKO_TOKEN`. Tên và link mẫu của từng cấu hình được gửi lên panel (UUID thay bằng `{uuid}`). VPS mới chờ phân loại VN/JP |
| Agent tự chữa | Kiểm tra mỗi phút và ngay khi `config.json` thay đổi. Cấu hình bị ghi đè mất API/thống kê/access log thì vá lại (sao lưu `.bak-neko-heal-*`, chạy `xray -test`), rồi khởi động lại Xray, tối đa 3 lần/giờ. Admin tự dừng Xray thì không đụng. Panel hiện "Tự chữa hh:mm" trên thẻ VPS |
| Chống ghi đè | Cấu hình do neko-setup sinh ra **luôn** có API, thống kê và access log. Cài lại (mục 9) không còn làm panel báo "Xray không phản hồi" |
| Tối ưu mạng theo vị trí | Tự nhận nước của VPS và đo độ trễ tới VNPT/Viettel/FPT, rồi chọn hồ sơ. Mọi hồ sơ đều ưu tiên khách ở Việt Nam (xem bảng dưới) |
| IP thật qua CloudFront | nginx lấy IP khách từ `X-Forwarded-For` của CloudFront, nên panel đếm được IP của khách dùng cấu hình CloudFront |
| Công cụ | `neko-check` (kiểm tra mọi đường, tối ưu mạng, panel) · `neko-diag` · `neko-cert` · `neko-uuid` · `neko-join` · `neko-heal` · `neko-net` · `neko-uninstall` |

## Hồ sơ tối ưu mạng

| Hồ sơ | VPS ở | Bộ đệm TCP tối đa* | initcwnd | DNS của Xray |
|---|---|---|---|---|
| `vn` | Việt Nam | 16 MB | mặc định | DNS qua HTTPS (1.1.1.1, 8.8.8.8) |
| `asia` | SG, HK, TH, MY, TW, PH, ID… | 32 MB | 20 | 1.1.1.1, 8.8.8.8 |
| `east` | JP, KR, CN | 64 MB | 32 | 1.1.1.1, 8.8.8.8 |
| `far` | Mỹ, Châu Âu, Úc | 64 MB | 32 | 1.1.1.1, 8.8.8.8 |

\* Bộ đệm giảm một nửa khi RAM dưới 1,5 GB và gấp đôi khi RAM từ 8 GB.

**Hồ sơ nào cũng có:**
- BBR + fq, áp dụng ngay cho card mạng (không phải chờ khởi động lại VPS).
- Dò lại MTU khi gói lớn bị mất trên 4G/5G Viettel/Vinaphone/Mobifone.
- Giải phóng kết nối chết sau khoảng 100 giây (khách đổi Wi-Fi/4G).
- RPS nếu card mạng chỉ có 1 hàng đợi.
- Bảng conntrack lớn.

**Chế độ chơi game** (bật sẵn): giữ ít dữ liệu chờ gửi trong socket (`tcp_notsent_lowat` 8 KB, tắt autocorking), để gói của game không phải xếp sau khối dữ liệu tải về. Đổi hồ sơ hoặc tắt chế độ này ở `nekomenu` → 13.

**Mẹo giảm ping khi chơi game:**
- Chọn VPS gần máy chủ game: game máy chủ Việt Nam thì dùng VPS Việt Nam; game máy chủ Singapore/Hồng Kông thì dùng VPS ở đó. VPS Việt Nam đi quốc tế bị ảnh hưởng mỗi khi cáp quang biển gặp sự cố.
- Dùng cấu hình **REALITY 2443** hoặc **TCP 2053** (đi thẳng tới VPS). Các cấu hình qua CDN thêm một chặng; XHTTP packet-up chậm nhất với game.
- Tắt mux trong app khi chơi game.

## nekomenu

1–10: như bản cũ (kiểm tra, link, đổi UUID, chứng chỉ, tải, khởi động lại, nhật ký, chẩn đoán, cài lại, cập nhật Xray).

11. Đưa VPS lên Neko Panel
12. Agent tự chữa (bật / tắt / chữa ngay / nhật ký)
13. Tối ưu mạng theo vị trí
14. Tình trạng agent
15. Gỡ agent
16. Gỡ toàn bộ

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

## Gỡ

- `neko-uninstall`: gỡ toàn bộ, gồm cả agent, tự chữa và tối ưu mạng.
- `nekomenu` → 15: chỉ gỡ agent.
- Xoá VPS khỏi panel: Panel → **Xoá VPS cũ**.

Script không chứa token hay mật khẩu nào. Khoá của VPS lưu ở `/etc/neko-agent.env` (quyền 600).
