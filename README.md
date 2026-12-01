# ViePN Photo AI
Ứng dụng iOS độc lập thay thế toàn bộ SmartVideo/VieLens ở nhánh main. Bundle ID giữ nguyên `com.nguyendp911.smartvideo`. iOS 17+.

## 1.0 — Offline Photo Intelligence
- PhotosPicker, xem trước, đối chiếu ảnh gốc, điều chỉnh cường độ.
- Vision nhận diện khuôn mặt và phân loại cảnh; phân tích histogram, màu trung tính và chi tiết.
- Core Image áp dụng phơi sáng, sáng/tối, tương phản, màu, nâng sáng cục bộ khuôn mặt; kiểm tra độ cắt sáng/tối, độ bão hòa, chi tiết trước khi chấp nhận đề xuất; giảm cường độ nếu cần.
- Công cụ chỉnh tay, khử nhiễu và tăng nét Core Image; xuất JPEG/HEIC/PNG SDR sRGB không ghi đè ảnh gốc, không chép GPS/EXIF.
- GitHub Actions build IPA unsigned arm64, chạy XCTest trên simulator.

Các ngưỡng là heuristic, chưa chứng minh chất lượng thẩm mỹ. Chưa có Core ML restoration, super-resolution, tách bầu trời/đối tượng, xóa vật thể sinh ảnh, học gu màu, batch hoặc HDR/RAW pipeline. Không gắn nhãn các tính năng chưa làm.

## Build
`python3 scripts/icon.py && xcodegen generate`; mở ViePNPhoto.xcodeproj trên Xcode. IPA unsigned phải được ký hợp lệ trước khi cài iPhone. Không lưu tài khoản ký vào repo.
