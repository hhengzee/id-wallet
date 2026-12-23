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
    let name = "\(UUID().uuidString).jpg"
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
    @State private var isZoomed = false
    @State private var dismissOffset: CGSize = .zero

    init(photos: [DocPhoto], index: Int, store: Store, onChanged: @escaping () -> Void) {
        self.photos = photos
        self._index = State(initialValue: min(max(index, 0), max(photos.count - 1, 0)))
        self.store = store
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
                        PhotoZoomableImage(image: image(for: photo), isZoomed: $isZoomed)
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
        }
        .simultaneousGesture(dismissDragGesture(screenHeight: geo.size.height))
        .onChange(of: index) { _, _ in
            dismissOffset = .zero
        }
        }
        .sheet(isPresented: $showShare) {
            if let photo = current {
                PhotoActivitySheet(items: [store.photoURL(photo.path)])
            }
        }
        .sheet(isPresented: $showCrop) {
            if let photo = current, let img = image(for: photo) {
                CropView(image: img) { cropped in
                    photoOverwrite(cropped, url: store.photoURL(photo.path))
                    refreshToken += 1
                    onChanged()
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
            bottomButton("旋转", "rotate.right") {
                guard let photo = current, let img = image(for: photo) else { return }
                photoOverwrite(photoRotatedClockwise(img), url: store.photoURL(photo.path))
                refreshToken += 1
                onChanged()
            }
            bottomButton("裁剪", "crop") { showCrop = true }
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
        .disabled(current == nil)
    }

    private func saveToAlbum() {
        guard let photo = current else { return }
        guard let img = image(for: photo) else {
            showMessage("照片文件已丢失，无法保存，可删除后重新上传")
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            DispatchQueue.main.async {
                guard status == .authorized || status == .limited else {
                    showMessage("没有相册写入权限，请在系统设置里允许后重试")
                    return
                }
                PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: img)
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

/// 可捏合缩放、拖动平移、双击复位的图片（文件内私有）。
private struct PhotoZoomableImage: View {
    let image: UIImage?
    @Binding var isZoomed: Bool
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = min(max(lastScale * value, 1), 5)
                                isZoomed = scale > 1.01
                            }
                            .onEnded { _ in
                                lastScale = scale
                                isZoomed = scale > 1.01
                                if scale <= 1 { offset = .zero; lastOffset = .zero }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { value in
                                guard scale > 1 else { return }
                                offset = CGSize(
                                    width: lastOffset.width + value.translation.width,
                                    height: lastOffset.height + value.translation.height
                                )
                            }
                            .onEnded { _ in lastOffset = offset }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation {
                            scale = 1
                            lastScale = 1
                            offset = .zero
                            lastOffset = .zero
                        }
                        isZoomed = false
                    }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.largeTitle)
                    Text("照片文件已丢失").font(.subheadline)
                }
                .foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { isZoomed = scale > 1.01 }
    }
}

/// 系统分享菜单（文件内私有）。
private struct PhotoActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - 裁剪（固定裁剪框，图片拖动缩放；可旋转 90°）
//
// 未做：四角拖拽调裁剪框大小/卡片比例固定框（工作量较大，本次保留固定框，
// 报告已说明）。旋转会重置缩放与位移，确认时按旋转后的工作图裁剪。

struct CropView: View {
    let image: UIImage
    var onCrop: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var workingImage: UIImage
    @State private var userScale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var isCropping = false

    init(image: UIImage, onCrop: @escaping (UIImage) -> Void) {
        self.image = image
        self.onCrop = onCrop
        self._workingImage = State(initialValue: image)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let cropWidth = max(geo.size.width - 32, 100)
                let cropHeight = cropWidth * 2 / 3
                let baseScale = max(cropWidth / workingImage.size.width,
                                    cropHeight / workingImage.size.height)
                let displayScale = baseScale * userScale
                let displaySize = CGSize(
                    width: workingImage.size.width * displayScale,
                    height: workingImage.size.height * displayScale
                )
                ZStack {
                    Color.black.ignoresSafeArea()
                    Image(uiImage: workingImage)
                        .resizable()
                        .frame(width: displaySize.width, height: displaySize.height)
                        .offset(offset)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    offset = CGSize(
                                        width: lastOffset.width + value.translation.width,
                                        height: lastOffset.height + value.translation.height
                                    )
                                }
                                .onEnded { _ in lastOffset = offset }
                        )
                        .simultaneousGesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    userScale = min(max(lastScale * value, 0.5), 5)
                                }
                                .onEnded { _ in lastScale = userScale }
                        )
                    Rectangle()
                        .stroke(Color.white, lineWidth: 2)
                        .frame(width: cropWidth, height: cropHeight)
                        .allowsHitTesting(false)
                    VStack {
                        Spacer()
                        Text("点右上角旋转照片；拖动移动照片、双指捏合缩放，框内为保留区域")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.8))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 20)
                    }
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
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .allowsHitTesting(!isCropping)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                            .disabled(isCropping)
                    }
                    ToolbarItemGroup(placement: .confirmationAction) {
                        Button {
                            rotateClockwise()
                        } label: {
                            Image(systemName: "rotate.right")
                        }
                        .disabled(isCropping)
                        .accessibilityLabel("旋转 90°")
                        Button {
                            confirmCrop(cropWidth: cropWidth,
                                        cropHeight: cropHeight,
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
        }
    }

    /// 顺时针旋转 90°（可多次），重置缩放与位移。
    private func rotateClockwise() {
        workingImage = photoRotatedClockwise(workingImage)
        userScale = 1
        lastScale = 1
        offset = .zero
        lastOffset = .zero
    }

    /// 确认裁剪：后台执行，期间转圈并置灰全部操作，防重复点。
    private func confirmCrop(cropWidth: CGFloat, cropHeight: CGFloat,
                             displayScale: CGFloat) {
        guard !isCropping else { return }
        isCropping = true
        let source = workingImage
        let currentOffset = offset
        DispatchQueue.global(qos: .userInitiated).async {
            let cropped = CropView.cropImage(source, cropWidth: cropWidth,
                                             cropHeight: cropHeight,
                                             displayScale: displayScale,
                                             offset: currentOffset)
            DispatchQueue.main.async {
                isCropping = false
                if let cropped {
                    onCrop(cropped)
                }
                dismiss()
            }
        }
    }

    private static func cropImage(_ image: UIImage, cropWidth: CGFloat,
                                  cropHeight: CGFloat, displayScale: CGFloat,
                                  offset: CGSize) -> UIImage? {
        let upright = normalizedImage(image)
        guard let cg = upright.cgImage else { return nil }
        // 显示坐标 -> 原图像素坐标（cgImage 像素 = 点 * scale）
        let pixelScale = CGFloat(cg.width) / upright.size.width
        let displayWidth = upright.size.width * displayScale
        let displayHeight = upright.size.height * displayScale
        let originX = ((displayWidth - cropWidth) / 2 - offset.width) / displayScale
        let originY = ((displayHeight - cropHeight) / 2 - offset.height) / displayScale
        var rect = CGRect(
            x: originX * pixelScale,
            y: originY * pixelScale,
            width: (cropWidth / displayScale) * pixelScale,
            height: (cropHeight / displayScale) * pixelScale
        )
        rect = rect.intersection(CGRect(x: 0, y: 0, width: CGFloat(cg.width), height: CGFloat(cg.height)))
        guard rect.width > 1, rect.height > 1, let cropped = cg.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped, scale: upright.scale, orientation: .up)
    }
}
