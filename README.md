# ViePN Photo AI
Ứng dụng iOS độc lập thay thế toàn bộ SmartVideo/VieLens ở nhánh main. Bundle ID giữ nguyên `com.nguyendp911.smartvideo`. iOS 17+.

## 1.0 — Offline Photo Intelligence
- PhotosPicker, xem trước, đối chiếu ảnh gốc, điều chỉnh cường độ.
- Vision nhận diện khuôn mặt và phân loại cảnh; phân tích histogram, màu trung tính và chi tiết.
- Core Image áp dụng phơi sáng, sáng/tối, tương phản, màu, nâng sáng cục bộ khuôn mặt; kiểm tra độ cắt sáng/tối, độ bão hòa, chi tiết trước khi chấp nhận đề xuất; giảm cường độ nếu cần.
- Công cụ chỉnh tay, khử nhiễu và tăng nét Core Image; xuất JPEG/HEIC/PNG SDR sRGB không ghi đè ảnh gốc, không chép GPS/EXIF.
- GitHub Actions build IPA unsigned arm64, chạy XCTest trên simulator.

## 2.0 — Advanced Studio
- Vision foreground instance mask, local exposure, background blur and saturation, face-region noise reduction (not skin segmentation); explicit error if segmentation fails.
- Reference color matching from luminance/contrast/saturation and neutral color statistics (not a learned LUT).
- Horizon detection, center crop, manual clone/feather healing, contrast-based dehaze.
- Explicitly saved local style samples with scene/brightness matching; no image data stored; reset available.
- Batch Auto Pro up to 30 images, per-image analysis and export.
- Real-ESRGAN x4v3 denoise Core ML model downloaded with SHA256 verification during CI, compiled and bundled. RGB NCHW 4x tiled inference, overlapping context and cropped borders; source limited to 1024 px per dimension. Availability and runtime compatibility must be tested on device. No interpolation substitute if the model fails.
- Still not implemented: generative inpainting/outpainting, semantic sky/hair/skin-specific networks, face restoration model, RAW/HDR export, full-resolution large image tiled neural restoration. Technical quality metrics are heuristics, not aesthetic ground truth.
- Build: `python3 scripts/icon.py && bash scripts/fetch-model.sh && xcodegen generate`. IPA unsigned arm64. Third-party model license bundled.

## 3.0 — Full resolution restoration
- Removed fixed 1024 px input side cap. 1x restoration, 2x and 4x super-resolution using the same real 4x network with box averaging per tile for lower factors. Context padding expanded. Final output budget 16–64 MP by physical memory; not a guarantee against iOS jetsam. No silent input downsampling.

## 3.1 — Semantic sky and generative repair
- SkySegSmall model with pinned weights, sky-only exposure and saturation. Vision landmarks for eyes and lips (not skin/hair segmentation).
- LaMa Core ML 800x800 image + mask inpainting; localized tap-to-remove circular masks, feathered ROI and full-resolution compositing. Up to 12 regions per image. Preview and export use same pipeline, outputs can differ at different resolution.
- CI verifies SHA256, compiles and bundles both new models. Large IPA; runtime validation pending. Still no hair/skin-specific network, face restoration, outpainting or RAW/HDR export.

- Quality gate regression: underexposed inputs cannot be darkened by Auto Pro. Added tests for actual LaMa inference and all restoration scale modes.

## 3.2 — Visible Auto Pro
- Compare up to 21 rendered candidates with explicit gamma/midtone recovery, exposure, adaptive color and local face correction. Rank technical improvements and require measured RGB difference; reject unsafe changes. No silent claim of editing if no candidate passes.
- Apply selected preview immediately, clarify original/edited state, expose midtone and pixel delta, and require measurable improvement on synthetic underexposed and muted-color test images. XCTest attachments show real before/after renders.

## 4.0 — Adaptive Auto Engine (automatic editing only)
- Adaptive luminance curve with independent shadow lift, highlight shoulder and chroma/gamut preservation; scene-conditioned candidates and actual RGB scoring. High-key scene targets retained.
- Automatically detect sky and foreground, measure the masked regions and refine only if the output passes the quality gate. Low-confidence/empty masks are skipped. Small source-specific masks are held with the edit recipe for consistent preview/export; excluded from learned style storage.
- Tests for adaptive tone, highlight protection and local masks. No new manual tool surface.

## 4.1 — Premium Adaptive Collection
Ten distinct authored 33³ sRGB 3D LUTs, with nonlinear tonal response, split toning, selective blue/green color and heuristic warm-tone/skin protection. Auto Pro first optimizes exposure and semantic regions, then evaluates the recommended or chosen look at multiple strengths and keeps a technically safe result. Thumbnails render the actual imported photo with each look at full strength; final output adapts strength to the image. Monochrome is explicit only. No external preset assets or pretrained aesthetic model; subjective quality still requires review on real photographs.

## 5.0 — Professional automatic finishing
- Scene-conditioned multi-scale local contrast, highlight-limited shadow curve, estimated noise suppression, detail refinement and conservative neutral color correction. Compare technically safe finishing recipes and preset amounts. On iOS 18+, use Apple Vision's real aesthetic model to rerank up to four rendered finalists; fall back to technical ranking when the API is unavailable. Scores are not proof of expert-level aesthetics.
- CI downloads two public-domain real photographs from scikit-image v0.25.2 (NASA astronaut, SpaceX rocket), verifies Git blob SHA, and renders reference, intentionally degraded input and actual Auto Pro output as XCTest attachments. Synthetic regression tests remain. The fixture photos are not bundled in the shipping app. Real user photos and professional human review remain needed.

## 5.1 — Portrait and glass retouch
- Pinned BiSeNet Core ML face parsing with 19 classes; separate retouch masks for skin, eyes, brows, nose, lips, hair, neck and glasses. Person segmentation provides a non-head body lighting mask, not body skin parsing or reshaping. Auto Pro applies region-specific edits and checks clipping/detail. Source-specific masks excluded from learned styles.
- Automatically suppress bright glare in detected eyeglass regions. Glass spot tool targets glare on selected windows or mirrors. Existing LaMa inpainting can reconstruct small opaque reflections from neighboring content; neither suppression nor inpainting is physical single-image reflection separation. No promise to recover hidden eyes or erased detail. Full trained SIRR model is not bundled.

## 6.0 — Texture-preserving auto portrait & body retouch
- Replaces automatic facial skin denoising with bounded low-frequency corrections that keep original high-frequency residual; reduces portrait-wide sharpening and disables automatic portrait denoise. Erodes native masks before rescaling and narrowly feathers edges. Manual portrait softness also uses texture-preserving corrections.
- Adds pinned MediaPipe Selfie Multiclass Core ML FP16 model (body skin vs face/hair/clothing/background) and pose-guided classification of visible skin into upper chest, shoulders, arms, hands, legs and torso. Only confident exposed skin and detected anatomy are retouched; skip uncertain/unseen regions. No body warping. The specific model contract must pass actual inference tests before declaring it supported.
- Full-resolution review button loads actual processed original-sized image (memory budget enforced, no silent downsampling); supports pinch and 100% pixel inspection. Independent controls for auto-detected regions. Full-resolution export still uses original source, not enlarged preview.
- Tests verify full-resolution dimensions, low-frequency retouch texture contrast, segmentation inference contract and masked region behavior. User photograph is not uploaded to the repository.

## 6.1 — Body Reshape (geometry)
- Dedicated Hình thể tab with chest, shoulders, waist, hips, arms, hands, legs and neck geometry controls. Independent zero-centered amount per part; automatic pose landmarks propose editable regions and manual taps work when detection fails. No unsolicited body reshaping.
- Compact, smooth inverse warp composed into a single sampling pass on original resolution, before final rotation/crop. Zero is identity, outside support is unchanged; local background deformation can still occur. Full-res review and undo remain available. Existing color/texture retouch is independent.

## 6.2 — Natural Detail Guard and verified export
- Automatic portrait recipes retain original pixel-scale detail using a bounded low-frequency grade correction, with edge protection. No automatic eye sharpening; lower lip saturation and skin correction, lower automatic portrait LUT intensity. Explicit user edits remain available. The detail guard is heuristic, not a learned photorealism model; it cannot restore source detail already lost.
- Core Image half-float working intermediates and default lossless 16-bit PNG export, actual encoded dimension/depth validation. PNG16 excludes optional 8-bit Real-ESRGAN reconstruction. JPEG/HEIC remain available. Original-size processing remains unchanged; no screenshot or preview-based export.
- Native pixel contrast and actual exported file tests plus real-photo comparison attachments. No private user image uploaded.

## 7.0 — Neural Restoration 8K
- RealPLKSR 1xDeJPG model (pinned archive SHA-256, CC BY 4.0) removes JPEG artifacts before grading; overlap assembly and conservative original blend. Real-ESRGAN inference uses smooth overlapping tiles rather than hard crop/stitch. 1x/2x/4x and long edge 7680 mode, preserve aspect ratio and enforce memory cap. 8K may involve final Lanczos scaling, not a guarantee of genuine 8K source detail.
- Export Neural Restoration defaults to lossless 8-bit PNG when switching from PNG16. Existing 16-bit non-neural pipeline and body/portrait controls retained. No dedicated generative face model or SUPIR yet; no claim of guaranteed identity or artifact-free results. Tests cover actual DeJPEG inference, tile partition, native-size and target dimensions.

## 7.1 — Mockup Studio
- Tab **Mockup** mở một studio toàn màn hình: thư viện **71 mockup thật** (WebP có alpha) chia 10 nhóm — Light & Shadow, Nature Shadow, Photography Effects, Texture & Surface, Glass, Weather, Retro, Background, Frame Mockup, Product Mockup — với tìm kiếm không phân biệt dấu, lọc theo loại, yêu thích, dùng gần đây.
- Chạm thẻ để thêm, hoặc **kéo thả** thẻ lên khung ảnh; xem thử trên ảnh của bạn bằng nút mắt (hoặc giữ thẻ / rê chuột trên iPad). Trên khung ảnh: chạm để chọn (chạm lại để chuyển qua các lớp chồng nhau), kéo để di chuyển, chụm để thu phóng, hai ngón để xoay, có căn giữa và góc 45°.
- Mỗi lớp: opacity, scale, rotation, vị trí X/Y, 11 chế độ blend (Normal, Multiply, Screen, Overlay, Soft Light, Hard Light, Darken, Lighten, Color Dodge, Color Burn, Difference), blur, độ sáng, tương phản, bão hòa, lật ngang/dọc, mask (mờ dần 4 hướng, giữ/khoét vùng tròn, chỉ giữ viền, đảo), khóa, ẩn, sắp xếp, nhân bản, đặt lại. Hoàn tác/làm lại riêng trong studio; lưu và mở lại **bố cục** đã đặt tên.
- **Nền** biến ảnh thành thẻ bo góc có bóng trên phông; **Khung / Sản phẩm** đặt ảnh vào ô trống của mockup (kéo để dịch, chụm để thu phóng ảnh trong ô) và đổi tỉ lệ ảnh theo mockup.
- Mockup nằm trong `PhotoSettings.mockups` nên đi qua đúng một pipeline Core Image với bản xem trước, hoàn tác của app và **mọi định dạng xuất** (kể cả PNG 16-bit); kích thước blur/shadow tính theo tỉ lệ khung nên bản xuất độ phân giải cao giống bản xem thử.
- Asset là tranh vẽ gốc bằng mã (`scripts/mockup-assets`, chạy `node generate.mjs`), không dùng ảnh bên thứ ba. Một số hiệu ứng là **mô phỏng** (Chromatic Aberration chỉ là viền màu ở mép, Glass Blur chỉ là lớp sương, không làm nhòe ảnh bên dưới). Trường `isPremium` có trong dữ liệu nhưng app chưa có cơ chế mở khóa nên chưa asset nào bị khóa.
- Chưa kiểm thử trên iPhone thật: kéo thả, hiệu năng với ảnh lớn và bộ nhớ khi duyệt cả thư viện cần thử trên thiết bị.
