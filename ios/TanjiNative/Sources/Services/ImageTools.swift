import UIKit

/// 图片处理：头像裁圆压缩、随手拍缩略图。
///
/// 与 Web 版 `www/imaging.js` 同一套口径：
///   头像 = 正方形中心裁剪 + 128×128 + JPEG dataURL（上限 200KB 字符）
///   随手拍 = 长边缩到 320 + JPEG dataURL（上限 12KB 字符）
enum ImageTools {

    static func image(fromDataURL dataURL: String) -> UIImage? {
        guard let range = dataURL.range(of: "base64,") else { return nil }
        let base64 = String(dataURL[range.upperBound...])
        guard let data = Data(base64Encoded: base64) else { return nil }
        return UIImage(data: data)
    }

    /// 缩放到长边不超过 maxDimension
    static func resized(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// 正方形中心裁剪
    static func squareCropped(_ image: UIImage) -> UIImage {
        let size = image.size
        let side = min(size.width, size.height)
        let origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return renderer.image { _ in
            image.draw(in: CGRect(x: -origin.x, y: -origin.y, width: side, height: side))
        }
    }

    /// 压成 JPEG dataURL，体积不超过 maxBytes（逐步降质）。
    static func dataURL(from image: UIImage, maxBytes: Int) -> String? {
        var quality: CGFloat = 0.9
        var payload = image.jpegData(compressionQuality: quality)
        while let data = payload, data.count > maxBytes, quality > 0.2 {
            quality -= 0.1
            payload = image.jpegData(compressionQuality: quality)
        }
        guard let data = payload, data.count <= maxBytes else { return nil }
        return "data:image/jpeg;base64,\(data.base64EncodedString())"
    }

    /// 账号头像：正方裁剪 → 128×128 → JPEG（≤200KB）
    static func avatarDataURL(from image: UIImage) -> String? {
        let cropped = squareCropped(image)
        let target = resized(cropped, maxDimension: 128)
        return dataURL(from: target, maxBytes: ImageStore.avatarLimit)
    }

    /// 按取景框裁头像（`AvatarCropView` 确认时用）。
    ///
    /// 几何关系必须和裁剪页一致：图片先按「铺满 viewport 的基准尺寸」居中摆好，
    /// 再缩放 zoom、再平移 offset；取景框里露出来的那一块正方形就是要存的内容。
    ///
    /// 注意单位：center / side 是「图片缩到基准尺寸之后」的点，不是原图的点。
    /// 原图可能有几千点宽，要乘 `原图宽 / 基准宽` 才是原图上的位置。
    /// 返回 128pt 的正方形（像素数随屏幕倍率）。
    static func croppedSquare(_ image: UIImage, zoom: CGFloat, offset: CGSize, viewport: CGFloat) -> UIImage {
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0, zoom > 0, viewport > 0 else { return squareCropped(image) }
        let base = w >= h
            ? CGSize(width: viewport * w / h, height: viewport)
            : CGSize(width: viewport, height: viewport * h / w)
        // 取景框中心落在图片的哪个点、盖住多宽（单位：基准尺寸下的点）。
        let center = CGPoint(x: base.width / 2 - offset.width / zoom,
                             y: base.height / 2 - offset.height / zoom)
        let side = viewport / zoom
        let origin = CGPoint(x: center.x - side / 2, y: center.y - side / 2)

        // 取景块在图上的占比（宽高同比缩放，对宽算就够了）。
        let sideRatio = side / base.width
        // 真机照片动辄几千点：一步缩到 128 会发虚，先对半缩几步，
        // 缩到取景块不到 768 像素（约是输出的两倍）为止。
        var working = image
        while working.size.width * working.scale * sideRatio > 768,
              working.size.width >= 2, working.size.height >= 2 {
            working = halved(working)
        }
        // 基准尺寸下的点 → 缩小后的图上的点。
        let unit = working.size.width / base.width
        let output: CGFloat = 128
        let ratio = output / (side * unit)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: output, height: output))
        return renderer.image { _ in
            working.draw(in: CGRect(x: -origin.x * unit * ratio, y: -origin.y * unit * ratio,
                                    width: base.width * unit * ratio, height: base.height * unit * ratio))
        }
    }

    /// 长宽各缩一半，倍率不变（每次不超过 1/2，比一步缩到位清楚）。
    private static func halved(_ image: UIImage) -> UIImage {
        let target = CGSize(width: (image.size.width / 2).rounded(),
                            height: (image.size.height / 2).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// 随手拍缩略图：长边 320 → JPEG（≤12KB）
    static func doorThumbDataURL(from image: UIImage) -> String? {
        let target = resized(image, maxDimension: 320)
        return dataURL(from: target, maxBytes: ImageStore.doorLimit)
    }
}
