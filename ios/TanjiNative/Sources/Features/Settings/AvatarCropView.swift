import SwiftUI

/// 待裁剪的原图。
struct CropCandidate: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// 头像裁剪：拖动挪位置、双指缩放，圆形取景框里看到什么就存什么。
///
/// 之前是选完图直接取正中一个正方形，竖幅人像里偏上的脸经常被裁掉。
/// 这里只负责记下「缩放 + 偏移」，真正的裁切交给 `ImageTools.croppedSquare`，
/// 两边用同一套几何：图片先按铺满取景框的基准尺寸居中摆好，再缩放、再平移。
struct AvatarCropView: View {
    let image: UIImage
    /// 确认后回调裁好的头像（正方形）。
    let onConfirm: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss

    /// 取景框边长。
    private let side: CGFloat
    private let maxZoom: CGFloat = 5

    @State private var zoom: CGFloat = 1
    @State private var steadyZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var steadyOffset: CGSize = .zero

    init(image: UIImage, side: CGFloat = 320, onConfirm: @escaping (UIImage) -> Void) {
        self.image = image
        self.side = side
        self.onConfirm = onConfirm
    }

    /// 图片铺满取景框时的基准尺寸（长边贴边）。
    private var baseSize: CGSize {
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0 else { return CGSize(width: side, height: side) }
        return w >= h
            ? CGSize(width: side * w / h, height: side)
            : CGSize(width: side, height: side * h / w)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack {
                    Text("调整头像")
                        .font(Theme.body(17, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("取消")
                }
                .padding(.horizontal, 12)
                Text("拖动调整位置，双指缩放")
                    .font(Theme.body(12))
                    .foregroundStyle(.white.opacity(0.72))
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                Spacer(minLength: 0)
                viewport
                Spacer(minLength: 0)
                Button {
                    confirm()
                } label: {
                    Text("就用这张")
                        .font(Theme.body(15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 50)
                        .background(Theme.brandAction, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .accessibilityIdentifier("avatar.crop.confirm")
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
    }

    // MARK: - 取景框

    private var viewport: some View {
        let base = baseSize
        return ZStack {
            Image(uiImage: image)
                .resizable()
                .frame(width: base.width, height: base.height)
                .scaleEffect(zoom)
                .offset(offset)
        }
        .frame(width: side, height: side)
        .clipped()
        .overlay {
            // 圆框外的四个角压暗：存下来的是圆的这一块。
            Path { path in
                path.addRect(CGRect(x: 0, y: 0, width: side, height: side))
                path.addEllipse(in: CGRect(x: 6, y: 6, width: side - 12, height: side - 12))
            }
            .fill(Color.black.opacity(0.42), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)
        }
        .overlay {
            Circle()
                .stroke(Theme.brand, lineWidth: 2)
                .frame(width: side - 12, height: side - 12)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .gesture(drag.simultaneously(with: magnify))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("头像取景区")
        .accessibilityValue("缩放 \(Int(zoom * 100))%")
        // 读屏用户没法双指缩放：上下扫动代替。
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: steadyZoom = min(maxZoom, steadyZoom * 1.25)
            case .decrement: steadyZoom = max(1, steadyZoom / 1.25)
            @unknown default: return
            }
            zoom = steadyZoom
            offset = clamped(steadyOffset)
            steadyOffset = offset
        }
    }

    // MARK: - 手势

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                offset = clamped(CGSize(width: steadyOffset.width + value.translation.width,
                                        height: steadyOffset.height + value.translation.height))
            }
            .onEnded { _ in steadyOffset = offset }
    }

    private var magnify: some Gesture {
        MagnificationGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                zoom = min(maxZoom, max(1, steadyZoom * value))
                offset = clamped(steadyOffset)
            }
            .onEnded { _ in
                steadyZoom = zoom
                steadyOffset = offset
            }
    }

    /// 缩放、拖动后都收一次：图片必须始终盖满取景框，不能露底。
    private func clamped(_ value: CGSize) -> CGSize {
        let base = baseSize
        let maxX = max(0, (base.width * zoom - side) / 2)
        let maxY = max(0, (base.height * zoom - side) / 2)
        return CGSize(width: min(maxX, max(-maxX, value.width)),
                      height: min(maxY, max(-maxY, value.height)))
    }

    private func confirm() {
        onConfirm(ImageTools.croppedSquare(image, zoom: zoom, offset: offset, viewport: side))
        dismiss()
    }
}
