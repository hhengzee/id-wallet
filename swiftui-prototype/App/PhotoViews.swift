import SwiftUI
import UIKit
import PDFKit
import Photos

// MARK: - 图片工具函数

/// 把 EXIF 方向烘焙进像素，得到正向图片。
func normalizedImage(_ image: UIImage) -> UIImage {
    if image.imageOrientation == .up { return image }
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = image.scale
    let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
    return renderer.image { _ in
        image.draw(in: CGRect(origin: .zero, size: image.size))
    }
}

/// JPEG 0.9 存入 store.photosDir，文件名 UUID.jpg，返回 basename。
@discardableResult
func savePhotoImage(_ image: UIImage, store: Store) -> String {
    let name = "\(UUID().uuidString.lowercased()).jpg"
    let dir = store.photosDir
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    if let data = normalizedImage(image).jpegData(compressionQuality: 0.9) {
        try? data.write(to: dir.appendingPathComponent(name))
    }
    return name
}

/// PDF 逐页 2x 渲染成图片。
func renderPDFPages(url: URL) -> [UIImage] {
    guard let document = PDFDocument(url: url) else { return [] }
    var images: [UIImage] = []
    for index in 0..<document.pageCount {
        guard let page = document.page(at: index) else { continue }
        let bounds = page.bounds(for: .mediaBox)
        let size = CGSize(width: bounds.width * 2, height: bounds.height * 2)
        let image = page.thumbnail(of: size, for: .mediaBox)
        images.append(image)
    }
    return images
}

/// 顺时针旋转 90° 并烘焙（文件内私有）。
private func photoRotatedClockwise(_ image: UIImage) -> UIImage {
    let upright = normalizedImage(image)
    let newSize = CGSize(width: upright.size.height, height: upright.size.width)
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = upright.scale
    let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
    return renderer.image { context in
        let cg = context.cgContext
        cg.translateBy(x: newSize.width / 2, y: newSize.height / 2)
        cg.rotate(by: .pi / 2)
        upright.draw(in: CGRect(
            x: -upright.size.width / 2,
            y: -upright.size.height / 2,
            width: upright.size.width,
            height: upright.size.height
        ))
    }
}

/// 把图片覆写回照片文件（旋转/裁剪后就地改写）。
private func photoOverwrite(_ image: UIImage, url: URL) {
    if let data = normalizedImage(image).jpegData(compressionQuality: 0.9) {
        try? data.write(to: url)
    }
}

// MARK: - 相机

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onImage: onImage, dismiss: { dismiss() })
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage) -> Void
        let dismiss: () -> Void

        init(onImage: @escaping (UIImage) -> Void, dismiss: @escaping () -> Void) {
            self.onImage = onImage
            self.dismiss = dismiss
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                onImage(normalizedImage(image))
            }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
        }
    }
}

// MARK: - 全屏查看器

struct PhotoViewer: View {
    let photos: [DocPhoto]
    @State var index: Int
    let store: Store
    /// 裁剪是否固定卡片比例（ID-1 类型由调用方传 true）。
    var cropFixedAspect: Bool = false
    /// 是否显示裁剪入口：仅编辑页入口传 true；详情页/首页入口默认 false，
    /// 无裁剪、无旋转入口（旋转只在裁剪页内）。
    var allowCrop: Bool = false
    /// 裁剪后重新 OCR 的类型提示（编辑页传当前类型 id，未选类型传 nil/空）。
    var ocrHintTypeId: String? = nil
    /// 裁剪确认并重新 OCR 后回调新识别结果；字段合并（手动改过的字段保留）
    /// 由调用方处理。查看器已就地改写照片文件并刷新显示。
    var onCropRecognized: ((DocPhoto, OCRResult) -> Void)? = nil
    var onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var localPhotos: [DocPhoto]
    @State private var refreshToken = 0
    @State private var showShare = false
    @State private var showCrop = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false
    @State private var message: String?
    /// 每张照片各自的缩放状态（按照片 id 存），避免 TabView 预加载相邻页时
    /// 各页 onAppear 互相覆盖同一个 isZoomed 造成竞态。
    @State private var zoomedPhotoIds: Set<String> = []
    @State private var isRecognizing = false
    @State private var dismissOffset: CGSize = .zero

    /// 当前页是否放大（关闭手势只看当前页，不受相邻页影响）。
    private var isZoomed: Bool {
        guard let photo = current else { return false }
        return zoomedPhotoIds.contains(photo.id)
    }

    init(photos: [DocPhoto], index: Int, store: Store,
         cropFixedAspect: Bool = false,
         allowCrop: Bool = false,
         ocrHintTypeId: String? = nil,
         onCropRecognized: ((DocPhoto, OCRResult) -> Void)? = nil,
         onChanged: @escaping () -> Void) {
        self.photos = photos
        self._index = State(initialValue: min(max(index, 0), max(photos.count - 1, 0)))
        self.store = store
        self.cropFixedAspect = cropFixedAspect
        self.allowCrop = allowCrop
        self.ocrHintTypeId = ocrHintTypeId
        self.onCropRecognized = onCropRecognized
        self.onChanged = onChanged
        self._localPhotos = State(initialValue: photos)
    }

    private var current: DocPhoto? {
        guard localPhotos.indices.contains(index) else { return nil }
        return localPhotos[index]
    }

    private func image(for photo: DocPhoto) -> UIImage? {
        _ = refreshToken
        return UIImage(contentsOfFile: store.photoURL(photo.path).path)
    }

    /// 关闭手势（与分页/缩放并行识别，尽量不冲突）：
    /// - 下滑（放大或未放大均可）：以竖直位移为主，松手超过屏高 1/3 关闭；
    ///   放大时图片同时平移，阈值足够大，普通查看平移不会误关。
    /// - 未放大时从左边缘右滑返回：只认起始点在左边缘 24pt 内的横滑，
    ///   普通横滑仍是分页切换；放大时横滑只平移图片、不关闭。
    private func dismissDragGesture(screenHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { value in
                let t = value.translation
                if t.height > 0 && t.height > abs(t.width) {
                    dismissOffset = CGSize(width: 0, height: t.height)
                } else if !isZoomed && value.startLocation.x < 24
                            && t.width > 0 && t.width > abs(t.height) * 1.5 {
                    dismissOffset = CGSize(width: t.width, height: 0)
                } else if dismissOffset != .zero {
                    dismissOffset = .zero
                }
            }
            .onEnded { _ in
                if dismissOffset.height > screenHeight / 3
                    || dismissOffset.width > 90 {
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        dismissOffset = .zero
                    }
                }
            }
    }

    var body: some View {
        GeometryReader { geo in
        ZStack {
            Color.black.ignoresSafeArea()
                .opacity(1 - min(abs(dismissOffset.height) / max(geo.size.height, 1), 0.6))
            if localPhotos.isEmpty {
                Text("没有照片").foregroundStyle(.white)
            } else {
                TabView(selection: $index) {
                    ForEach(Array(localPhotos.enumerated()), id: \.element.id) { offset, photo in
                        PhotoZoomableImage(
                            image: image(for: photo),
                            imageVersion: refreshToken,
                            isZoomed: Binding(
                                get: { zoomedPhotoIds.contains(photo.id) },
                                set: { zoomed in
                                    if zoomed {
                                        zoomedPhotoIds.insert(photo.id)
                                    } else {
                                        zoomedPhotoIds.remove(photo.id)
                                    }
                                }))
                            .tag(offset)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .offset(dismissOffset)
            }
            VStack {
                topBar
                Spacer()
                if let message {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.white.opacity(0.2)))
                        .padding(.bottom, 10)
                }
                bottomBar
            }
            if isRecognizing {
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("正在识别照片…")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                }
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 14)
                    .fill(Color.black.opacity(0.75)))
            }
        }
        .simultaneousGesture(dismissDragGesture(screenHeight: geo.size.height))
        .onChange(of: index) { _, _ in
            dismissOffset = .zero
        }
        }
        .sheet(isPresented: $showShare) {
            if let photo = current {
                PhotoActivitySheet(items: [store.photoURL(photo.path)],
                                   subject: "证件照片")
            }
        }
        .sheet(isPresented: $showCrop) {
            if allowCrop, let photo = current, let img = image(for: photo) {
                CropView(image: img, fixedAspect: cropFixedAspect) { cropped in
                    // 就地改写原文件、回到查看器刷新显示，再重新 OCR，
                    // 新识别结果回调调用方合并（手动字段保留由调用方处理）。
                    photoOverwrite(cropped, url: store.photoURL(photo.path))
                    refreshToken += 1
                    onChanged()
                    recognizeAfterCrop(photo: photo, image: cropped)
                }
            }
        }
        .alert("照片标注", isPresented: $showRename) {
            TextField("如：正面、反面", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let label = String(renameText.trimmingCharacters(in: .whitespaces).prefix(10))
                guard let photo = current, !label.isEmpty else { return }
                store.updatePhotoLabel(id: photo.id, label: label)
                onChanged()
                dismiss()
            }
        }
        .alert("删除这张照片？", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                guard let photo = current else { return }
                store.removePhoto(id: photo.id)
                onChanged()
                dismiss()
            }
        } message: {
            Text("照片文件将从本机删除，无法恢复。")
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
            }
            Spacer()
            if let photo = current {
                VStack(spacing: 2) {
                    if !photo.label.isEmpty {
                        Text(photo.label).font(.subheadline.bold()).foregroundStyle(.white)
                    }
                    Text("\(index + 1) / \(localPhotos.count)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            Spacer()
            Color.clear.frame(width: 28, height: 28)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            bottomButton("分享", "square.and.arrow.up") {
                guard let photo = current else { return }
                if FileManager.default.fileExists(atPath: store.photoURL(photo.path).path) {
                    showShare = true
                } else {
                    showMessage("照片文件已丢失，无法分享，可删除后重新上传")
                }
            }
            bottomButton("保存到相册", "square.and.arrow.down") { saveToAlbum() }
            // 裁剪（内含旋转）仅编辑页入口；详情/首页无裁剪、无旋转入口。
            if allowCrop {
                bottomButton("裁剪", "crop") {
                    guard let photo = current else { return }
                    if image(for: photo) != nil {
                        showCrop = true
                    } else {
                        showMessage("照片文件已丢失，无法裁剪，可删除后重新上传")
                    }
                }
            }
            bottomButton("改标注", "tag") {
                renameText = current?.label ?? ""
                showRename = true
            }
            bottomButton("删除", "trash") { showDeleteConfirm = true }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 16)
    }

    private func bottomButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption2)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .disabled(current == nil || isRecognizing)
    }

    /// 裁剪后重新 OCR：结果（含转正图）就地落盘刷新，再回调调用方合并字段。
    /// 识别期间底部操作禁用，防删图/再次裁剪与回调竞态；关查看器不中断回调。
    private func recognizeAfterCrop(photo: DocPhoto, image: UIImage) {
        isRecognizing = true
        let hint = ocrHintTypeId
        Task {
            // 手动裁剪/旋转方向即最终方向：识别只读字，不自动转正、
            // 不用 correctedImage 覆写（否则转正后又被转回去）。
            let result = await OCRService.recognize(
                image: image, hintTypeId: hint, autoOrient: false)
            await MainActor.run {
                isRecognizing = false
                onCropRecognized?(photo, result)
                onChanged()
            }
        }
    }

    private func saveToAlbum() {
        guard let photo = current else { return }
        let url = store.photoURL(photo.path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            showMessage("照片文件已丢失，无法保存，可删除后重新上传")
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            DispatchQueue.main.async {
                guard status == .authorized || status == .limited else {
                    showMessage("没有相册写入权限，请在系统设置里允许后重试")
                    return
                }
                // 用原文件入相册，不经 UIImage 重编码（原字节/画质不损失）。
                PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                } completionHandler: { success, _ in
                    DispatchQueue.main.async {
                        showMessage(success ? "已保存到相册" : "保存失败，请重试")
                    }
                }
            }
        }
    }

    private func showMessage(_ text: String) {
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if message == text { message = nil }
        }
    }
}

/// 可捏合缩放、拖动平移、双击切换缩放的图片（文件内私有）。
/// 每页独立持有 scale/offset，只把本页是否放大写回按 id 分开的绑定，
/// 不与相邻页共享状态（TabView 预加载不会串扰）。
/// 双击：未放大时以点按位置为中心放大到 2 倍，已放大时复位 1 倍居中
/// （规格 §4.1 只定双指缩放/平移，双击按查看器惯例切换，不单向复位）。
private struct PhotoZoomableImage: View {
    let image: UIImage?
    /// 图片被就地改写（裁剪/转正）后递增，触发本页缩放复位。
    var imageVersion: Int = 0
    @Binding var isZoomed: Bool
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    /// 等比适配：整图完整落在 bounds 内（aspect fit）。
    private static func fittedSize(imageSize: CGSize,
                                   in bounds: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0,
              bounds.width > 0, bounds.height > 0 else { return bounds }
        let ratio = min(bounds.width / imageSize.width,
                        bounds.height / imageSize.height)
        return CGSize(width: imageSize.width * ratio,
                      height: imageSize.height * ratio)
    }

    private func resetZoom(animated: Bool = true) {
        if animated {
            withAnimation { scale = 1; offset = .zero }
        } else {
            scale = 1; offset = .zero
        }
        lastScale = 1
        lastOffset = .zero
        isZoomed = false
    }

    /// 平移钳制：放大后图片边缘不越过画面中心，避免把图拖丢。
    private func clampedOffset(_ value: CGSize, in size: CGSize) -> CGSize {
        let maxX = max(size.width * (scale - 1) / 2, 0)
        let maxY = max(size.height * (scale - 1) / 2, 0)
        return CGSize(width: min(max(value.width, -maxX), maxX),
                      height: min(max(value.height, -maxY), maxY))
    }

    var body: some View {
        GeometryReader { geo in
            Group {
                if let image {
                    // 初始整图适配屏幕：按屏幕尺寸等比算出显示尺寸显式定框，
                    // 不让 resizable 在无界提案下按原图点尺寸显示（超级大）。
                    let fit = Self.fittedSize(imageSize: image.size,
                                              in: geo.size)
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: fit.width, height: fit.height)
                        .scaleEffect(scale)
                        .offset(offset)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    scale = min(max(lastScale * value, 1), 5)
                                    offset = clampedOffset(offset, in: geo.size)
                                    isZoomed = scale > 1.01
                                }
                                .onEnded { _ in
                                    lastScale = scale
                                    isZoomed = scale > 1.01
                                    if scale <= 1 { offset = .zero; lastOffset = .zero }
                                    else { lastOffset = offset }
                                }
                        )
                        .simultaneousGesture(
                            DragGesture()
                                .onChanged { value in
                                    guard scale > 1 else { return }
                                    offset = clampedOffset(CGSize(
                                        width: lastOffset.width + value.translation.width,
                                        height: lastOffset.height + value.translation.height
                                    ), in: geo.size)
                                }
                                .onEnded { _ in lastOffset = offset }
                        )
                        .onTapGesture(count: 2) { location in
                            if scale > 1.01 {
                                resetZoom()
                            } else {
                                // 以点按处为中心放大：点按点在屏幕上保持不动。
                                let target: CGFloat = 2
                                let center = CGPoint(x: geo.size.width / 2,
                                                     y: geo.size.height / 2)
                                let anchored = CGSize(
                                    width: (center.x - location.x) * (target - 1),
                                    height: (center.y - location.y) * (target - 1))
                                withAnimation {
                                    scale = target
                                    offset = anchored
                                }
                                lastScale = target
                                // 钳制后落定，避免下一次拖动从未钳制值起跳
                                offset = clampedOffset(anchored, in: geo.size)
                                lastOffset = offset
                                isZoomed = true
                            }
                        }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "photo").font(.largeTitle)
                        Text("照片文件已丢失").font(.subheadline)
                    }
                    .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onChange(of: imageVersion) { _, _ in
            resetZoom(animated: false)
        }
    }
}

/// 分享条目：文件 URL + subject（邮件等渠道的主题，如「证件照片」）。
private final class PhotoShareItem: NSObject, UIActivityItemSource {
    let url: URL
    let subject: String

    init(url: URL, subject: String) {
        self.url = url
        self.subject = subject
    }

    func activityViewControllerPlaceholderItem(
        _ activityViewController: UIActivityViewController) -> Any { url }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?) -> Any? { url }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        subject
    }
}

/// 系统分享菜单（文件内私有）。subject 非空时 URL 条目包装为带主题的条目源。
private struct PhotoActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    var subject: String? = nil
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let wrapped: [Any] = items.map { item in
            if let subject, let url = item as? URL {
                return PhotoShareItem(url: url, subject: subject)
            }
            return item
        }
        return UIActivityViewController(activityItems: wrapped,
                                        applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - 裁剪（四角拖拽调框，框内拖动移框；可旋转 90°）
//
// 对齐 Flutter photo_crop_screen（spec-features §4.2）：
// - 拖四角调整裁剪框大小，框内拖动移动裁剪框，框外拖动 / 双指捏合
//   缩放移动照片；裁剪框钳制在照片显示区域与画布内，有最小尺寸。
// - 身份证/银行卡/驾驶证/社保卡（ID-1）固定卡片比例 85.6:53.98，
//   其余类型自由比例；由调用方传 fixedAspect。
// - 底部说明分上传时 / 上传后两种文案（isUpload 区分）。
// - 旋转顺时针 90° 可多次，旋转后重置缩放、位移与裁剪框；
//   确认时按当前裁剪框（屏幕坐标映射回原图）裁剪，执行中转圈防重复点，
//   失败弹「裁剪失败」且不关闭（可取消跳过，上传队列不中断）。

struct CropView: View {
    let image: UIImage
    /// 固定卡片比例（ID-1 类型为 true）。
    var fixedAspect: Bool = false
    /// 上传流程中逐张裁剪为 true（底部说明末句不同）。
    var isUpload: Bool = false
    var onCrop: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var workingImage: UIImage
    @State private var userScale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var photoOffset: CGSize = .zero
    /// 裁剪框（画布坐标）；nil = 用默认框（首次拖动时落定）。
    @State private var cropRect: CGRect?
    @State private var dragStartCrop: CGRect?
    @State private var dragStartPhotoOffset: CGSize?
    @State private var isCropping = false
    @State private var showCropFailed = false

    /// ID-1 卡片比例 85.6 : 53.98。
    private static let cardAspect: CGFloat = 85.6 / 53.98
    /// 裁剪框最小边长（画布 pt）。
    private static let minSide: CGFloat = 56

    private enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        /// 角点相对框中心的横向符号（右为 +1）。
        var sx: CGFloat { (self == .topRight || self == .bottomRight) ? 1 : -1 }
        /// 角点相对框中心的纵向符号（下为 +1）。
        var sy: CGFloat { (self == .bottomLeft || self == .bottomRight) ? 1 : -1 }
        var label: String {
            switch self {
            case .topLeft: return "左上角"
            case .topRight: return "右上角"
            case .bottomLeft: return "左下角"
            case .bottomRight: return "右下角"
            }
        }
    }

    init(image: UIImage, fixedAspect: Bool = false, isUpload: Bool = false,
         onCrop: @escaping (UIImage) -> Void) {
        self.image = image
        self.fixedAspect = fixedAspect
        self.isUpload = isUpload
        self.onCrop = onCrop
        self._workingImage = State(initialValue: image)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let canvas = geo.size
                // 照片适配区：四周留边，底部留给说明文字。
                let avail = CGRect(x: 12, y: 12,
                                   width: max(canvas.width - 24, 50),
                                   height: max(canvas.height - 122, 50))
                let fitScale = min(avail.width / max(workingImage.size.width, 1),
                                   avail.height / max(workingImage.size.height, 1))
                let displayScale = fitScale * userScale
                let displaySize = CGSize(width: workingImage.size.width * displayScale,
                                         height: workingImage.size.height * displayScale)
                let fitRect = CGRect(
                    x: avail.midX - workingImage.size.width * fitScale / 2,
                    y: avail.midY - workingImage.size.height * fitScale / 2,
                    width: workingImage.size.width * fitScale,
                    height: workingImage.size.height * fitScale)
                // 裁剪框不得进入底部说明区 / 出画布。
                let canvasBounds = CGRect(x: 8, y: 8,
                                          width: max(canvas.width - 16, 50),
                                          height: max(canvas.height - 110, 50))
                let crop = clampedToCanvas(cropRect ?? defaultCropRect(in: fitRect),
                                           bounds: canvasBounds)
                let effOffset = clampedPhotoOffset(photoOffset, displaySize: displaySize,
                                                   avail: avail, crop: crop)
                let imageRect = CGRect(x: avail.midX + effOffset.width - displaySize.width / 2,
                                       y: avail.midY + effOffset.height - displaySize.height / 2,
                                       width: displaySize.width, height: displaySize.height)
                // 拖框边界：照片显示区 ∩ 画布区（交集过小时退回画布区）。
                let dragBounds = computeDragBounds(imageRect: imageRect, canvasBounds: canvasBounds)

                ZStack(alignment: .topLeading) {
                    Color.black
                        .frame(width: canvas.width, height: canvas.height)
                        .contentShape(Rectangle())
                        .gesture(photoPanGesture(effectiveOffset: effOffset))
                    Image(uiImage: workingImage)
                        .resizable()
                        .frame(width: displaySize.width, height: displaySize.height)
                        .contentShape(Rectangle())
                        .position(x: imageRect.midX, y: imageRect.midY)
                        .gesture(photoPanGesture(effectiveOffset: effOffset))
                    // 框外压暗
                    Path { path in
                        path.addRect(CGRect(origin: .zero, size: canvas))
                        path.addRect(crop)
                    }
                    .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                    .frame(width: canvas.width, height: canvas.height)
                    .allowsHitTesting(false)
                    // 三分网格 + 边框
                    gridPath(crop: crop)
                        .stroke(Color.white.opacity(0.35), lineWidth: 1)
                        .frame(width: canvas.width, height: canvas.height)
                        .allowsHitTesting(false)
                    Rectangle()
                        .stroke(Color.white, lineWidth: 2)
                        .frame(width: crop.width, height: crop.height)
                        .position(x: crop.midX, y: crop.midY)
                        .allowsHitTesting(false)
                    // 框内拖动移框
                    Color.clear
                        .frame(width: crop.width, height: crop.height)
                        .contentShape(Rectangle())
                        .position(x: crop.midX, y: crop.midY)
                        .gesture(moveGesture(crop: crop, bounds: dragBounds))
                        .accessibilityLabel("拖动移动裁剪框")
                    // 四角手柄（44pt 热区，压在框内区域之上）
                    ForEach(Corner.allCases, id: \.label) { corner in
                        cornerHandle(corner, crop: crop, bounds: dragBounds)
                    }
                    Text(hintText)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 20)
                        .frame(width: canvas.width, height: canvas.height,
                               alignment: .bottom)
                        .allowsHitTesting(false)
                    if isCropping {
                        VStack(spacing: 10) {
                            ProgressView()
                                .tint(.white)
                            Text("正在裁剪照片…")
                                .font(.subheadline)
                                .foregroundStyle(.white)
                        }
                        .padding(20)
                        .background(RoundedRectangle(cornerRadius: 14)
                            .fill(Color.black.opacity(0.75)))
                        .frame(width: canvas.width, height: canvas.height)
                    }
                }
                .frame(width: canvas.width, height: canvas.height)
                .clipped()
                .allowsHitTesting(!isCropping)
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { value in
                            userScale = min(max(lastScale * value, 1), 5)
                        }
                        .onEnded { _ in lastScale = userScale }
                )
                .toolbar {
                    ToolbarItemGroup(placement: .confirmationAction) {
                        Button {
                            rotateClockwise()
                        } label: {
                            Image(systemName: "rotate.right")
                        }
                        .disabled(isCropping)
                        .accessibilityLabel("旋转 90°")
                        Button("取消") { dismiss() }
                            .disabled(isCropping)
                        Button {
                            confirmCrop(crop: crop, imageRect: imageRect,
                                        displayScale: displayScale)
                        } label: {
                            if isCropping {
                                ProgressView()
                            } else {
                                Text("确认裁剪")
                            }
                        }
                        .disabled(isCropping)
                    }
                }
            }
            .navigationTitle("裁剪照片")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isCropping)
            .alert("裁剪失败", isPresented: $showCropFailed) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("裁剪失败，请重试。")
            }
        }
    }

    private var hintText: String {
        var text = "点右上角旋转照片；拖动框内移动位置，拖四角调整大小"
        if fixedAspect { text += "（裁剪框已按卡片比例固定）" }
        text += "；双指捏合缩放照片、双指拖动移动照片；"
        text += isUpload ? "确认后按裁剪后的照片识别" : "确认后将重新识别照片内容"
        return text
    }

    // MARK: 手势

    /// 框外拖动移动照片（双指拖动同样落到此手势）。
    private func photoPanGesture(effectiveOffset: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if dragStartPhotoOffset == nil {
                    dragStartPhotoOffset = effectiveOffset
                }
                let start = dragStartPhotoOffset ?? effectiveOffset
                photoOffset = CGSize(width: start.width + value.translation.width,
                                     height: start.height + value.translation.height)
            }
            .onEnded { _ in
                photoOffset = effectiveOffset
                dragStartPhotoOffset = nil
            }
    }

    /// 框内拖动移动裁剪框，钳制在边界内。
    private func moveGesture(crop: CGRect, bounds: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if dragStartCrop == nil { dragStartCrop = crop }
                guard let start = dragStartCrop else { return }
                cropRect = movedRect(start, by: value.translation, bounds: bounds)
            }
            .onEnded { _ in
                cropRect = crop
                dragStartCrop = nil
            }
    }

    /// 四角手柄：L 形角标 + 44pt 热区，拖动改框大小。
    private func cornerHandle(_ corner: Corner, crop: CGRect,
                              bounds: CGRect) -> some View {
        let point = CGPoint(x: corner.sx > 0 ? crop.maxX : crop.minX,
                            y: corner.sy > 0 ? crop.maxY : crop.minY)
        let arm: CGFloat = 24
        return ZStack {
            Color.clear
            Path { path in
                // 本地坐标：角点在热区中心，角标臂向框内延伸。
                let c = CGPoint(x: 22, y: 22)
                path.move(to: CGPoint(x: c.x - corner.sx * arm, y: c.y))
                path.addLine(to: c)
                path.addLine(to: CGPoint(x: c.x, y: c.y - corner.sy * arm))
            }
            .stroke(Color.white,
                    style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            .shadow(color: .black.opacity(0.6), radius: 2)
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .position(x: point.x, y: point.y)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragStartCrop == nil { dragStartCrop = crop }
                    guard let start = dragStartCrop else { return }
                    cropRect = resizedRect(start, corner: corner,
                                           translation: value.translation,
                                           bounds: bounds)
                }
                .onEnded { _ in
                    cropRect = crop
                    dragStartCrop = nil
                }
        )
        .accessibilityLabel("拖动调整裁剪框\(corner.label)")
    }

    private func gridPath(crop: CGRect) -> Path {
        Path { path in
            for i in 1...2 {
                let x = crop.minX + crop.width * CGFloat(i) / 3
                path.move(to: CGPoint(x: x, y: crop.minY))
                path.addLine(to: CGPoint(x: x, y: crop.maxY))
                let y = crop.minY + crop.height * CGFloat(i) / 3
                path.move(to: CGPoint(x: crop.minX, y: y))
                path.addLine(to: CGPoint(x: crop.maxX, y: y))
            }
        }
    }

    // MARK: 几何（纯函数：默认框 / 移框 / 改框 / 钳制）

    /// 默认裁剪框：固定比例时按卡片比例尽量占满照片区，自由比例时内缩 8%。
    private func defaultCropRect(in fitRect: CGRect) -> CGRect {
        if fixedAspect {
            let aspect = Self.cardAspect
            let width = min(fitRect.width * 0.94, fitRect.height * 0.94 * aspect)
            let height = width / aspect
            return CGRect(x: fitRect.midX - width / 2,
                          y: fitRect.midY - height / 2,
                          width: width, height: height)
        }
        return fitRect.insetBy(dx: fitRect.width * 0.08,
                               dy: fitRect.height * 0.08)
    }

    private func computeDragBounds(imageRect: CGRect, canvasBounds: CGRect) -> CGRect {
        let inter = imageRect.intersection(canvasBounds)
        if inter.width >= Self.minSide && inter.height >= Self.minSide {
            return inter
        }
        return canvasBounds
    }

    /// 裁剪框钳制回画布区（转屏/旋转后兜底），尺寸不超边界。
    private func clampedToCanvas(_ rect: CGRect, bounds: CGRect) -> CGRect {
        let width = min(rect.width, bounds.width)
        let height = min(rect.height, bounds.height)
        let x = min(max(rect.minX, bounds.minX), bounds.maxX - width)
        let y = min(max(rect.minY, bounds.minY), bounds.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// 移框：尺寸不变，位置钳制在边界内（框大于边界时贴边界左上）。
    private func movedRect(_ start: CGRect, by translation: CGSize,
                           bounds: CGRect) -> CGRect {
        let maxX = max(bounds.minX, bounds.maxX - start.width)
        let maxY = max(bounds.minY, bounds.maxY - start.height)
        let x = min(max(start.minX + translation.width, bounds.minX), maxX)
        let y = min(max(start.minY + translation.height, bounds.minY), maxY)
        return CGRect(x: x, y: y, width: start.width, height: start.height)
    }

    /// 拖角改框：对角锚定不动；自由比例两边独立钳制（最小边长 + 边界），
    /// 固定比例按卡片比例联动，宽高同时受边界与最小尺寸约束。
    private func resizedRect(_ start: CGRect, corner: Corner,
                             translation: CGSize, bounds: CGRect) -> CGRect {
        let anchor = CGPoint(x: corner.sx > 0 ? start.minX : start.maxX,
                             y: corner.sy > 0 ? start.minY : start.maxY)
        let dragged = CGPoint(
            x: (corner.sx > 0 ? start.maxX : start.minX) + translation.width,
            y: (corner.sy > 0 ? start.maxY : start.minY) + translation.height)
        if fixedAspect {
            let aspect = Self.cardAspect
            // 横竖位移共同决定宽度（竖向按比例折算），双向拖动都有效。
            let widthByX = (dragged.x - anchor.x) * corner.sx
            let widthByY = (dragged.y - anchor.y) * corner.sy * aspect
            let maxWidthByX = corner.sx > 0 ? bounds.maxX - anchor.x
                                            : anchor.x - bounds.minX
            let maxWidthByY = (corner.sy > 0 ? bounds.maxY - anchor.y
                                             : anchor.y - bounds.minY) * aspect
            let minWidth = min(Self.minSide * aspect, maxWidthByX, maxWidthByY)
            let width = min(max((widthByX + widthByY) / 2, minWidth),
                            maxWidthByX, maxWidthByY)
            let height = width / aspect
            return CGRect(x: corner.sx > 0 ? anchor.x : anchor.x - width,
                          y: corner.sy > 0 ? anchor.y : anchor.y - height,
                          width: width, height: height)
        }
        let minWidth = min(Self.minSide, bounds.width)
        let minHeight = min(Self.minSide, bounds.height)
        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY
        if corner.sx > 0 {
            maxX = min(max(dragged.x, minX + minWidth), bounds.maxX)
        } else {
            minX = max(min(dragged.x, maxX - minWidth), bounds.minX)
        }
        if corner.sy > 0 {
            maxY = min(max(dragged.y, minY + minHeight), bounds.maxY)
        } else {
            minY = max(min(dragged.y, maxY - minHeight), bounds.minY)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 照片位移钳制：照片尽量始终盖住裁剪框；照片比框小时居中对齐框。
    private func clampedPhotoOffset(_ offset: CGSize, displaySize: CGSize,
                                    avail: CGRect, crop: CGRect) -> CGSize {
        func clampAxis(_ value: CGFloat, display: CGFloat, center: CGFloat,
                       cropMin: CGFloat, cropMax: CGFloat) -> CGFloat {
            // 照片在该轴的区间 [center+value-display/2, center+value+display/2]
            if display >= cropMax - cropMin {
                let low = cropMax - display / 2 - center
                let high = cropMin + display / 2 - center
                return min(max(value, low), high)
            }
            return (cropMin + cropMax) / 2 - center
        }
        return CGSize(
            width: clampAxis(offset.width, display: displaySize.width,
                             center: avail.midX, cropMin: crop.minX, cropMax: crop.maxX),
            height: clampAxis(offset.height, display: displaySize.height,
                              center: avail.midY, cropMin: crop.minY, cropMax: crop.maxY))
    }

    // MARK: 旋转 / 确认

    /// 顺时针旋转 90°（可多次），重置缩放、位移与裁剪框。
    private func rotateClockwise() {
        workingImage = photoRotatedClockwise(workingImage)
        userScale = 1
        lastScale = 1
        photoOffset = .zero
        cropRect = nil
        dragStartCrop = nil
        dragStartPhotoOffset = nil
    }

    /// 确认裁剪：后台执行，期间转圈并置灰全部操作，防重复点；
    /// 失败弹框且不关闭、不回调（上传队列可取消跳过）。
    private func confirmCrop(crop: CGRect, imageRect: CGRect,
                             displayScale: CGFloat) {
        guard !isCropping else { return }
        isCropping = true
        let source = workingImage
        // 画布坐标 -> 原图点坐标
        let rectInImage = CGRect(
            x: (crop.minX - imageRect.minX) / displayScale,
            y: (crop.minY - imageRect.minY) / displayScale,
            width: crop.width / displayScale,
            height: crop.height / displayScale)
        DispatchQueue.global(qos: .userInitiated).async {
            let cropped = CropView.cropImage(source, rectInImage: rectInImage)
            DispatchQueue.main.async {
                isCropping = false
                if let cropped {
                    onCrop(cropped)
                    dismiss()
                } else {
                    showCropFailed = true
                }
            }
        }
    }

    private static func cropImage(_ image: UIImage,
                                  rectInImage: CGRect) -> UIImage? {
        let upright = normalizedImage(image)
        guard let cg = upright.cgImage else { return nil }
        // 原图点坐标 -> 像素坐标（cgImage 像素 = 点 * scale），并夹到图内。
        let pixelScale = CGFloat(cg.width) / max(upright.size.width, 1)
        var rect = CGRect(x: rectInImage.minX * pixelScale,
                          y: rectInImage.minY * pixelScale,
                          width: rectInImage.width * pixelScale,
                          height: rectInImage.height * pixelScale)
        rect = rect.intersection(CGRect(x: 0, y: 0, width: CGFloat(cg.width),
                                        height: CGFloat(cg.height)))
        guard rect.width > 1, rect.height > 1,
              let cropped = cg.cropping(to: rect.integral) else { return nil }
        return UIImage(cgImage: cropped, scale: upright.scale, orientation: .up)
    }
}
