import XCTest
@testable import TanjiNative

/// 头像裁剪的几何：取景框里露出来的那一块，必须和裁剪页显示的一致。
final class ImageToolsTests: XCTestCase {

    /// 200×100 的图：左半红、右半蓝。
    private func halfRedHalfBlue() -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100))
        return renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
        }
    }

    /// 取图上某一点的 RGB。`point` 用 0…1 的归一化坐标，原点在左上。
    private func rgb(_ image: UIImage, at point: CGPoint) -> (Int, Int, Int) {
        let cg = image.cgImage!
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .none
        // 按 1:1 画，只让目标那一个像素落到画布上；整张图缩进 1 像素会被平均混色。
        let width = CGFloat(cg.width), height = CGFloat(cg.height)
        let column = Int(point.x * width), row = Int(point.y * height)
        context.draw(cg, in: CGRect(x: -CGFloat(column), y: CGFloat(row + 1) - height, width: width, height: height))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    private func isRed(_ image: UIImage, at point: CGPoint) -> Bool {
        let (r, g, b) = rgb(image, at: point)
        return r > 200 && g < 60 && b < 60
    }

    private func isBlue(_ image: UIImage, at point: CGPoint) -> Bool {
        let (r, g, b) = rgb(image, at: point)
        return b > 200 && r < 60 && g < 60
    }

    func testCroppedSquareIsSquareOutput() {
        let out = ImageTools.croppedSquare(halfRedHalfBlue(), zoom: 1, offset: .zero, viewport: 100)
        XCTAssertEqual(out.size.width, out.size.height, accuracy: 0.01)
    }

    /// 不缩放不平移：取景框居中，盖住图片 x∈[50,150]，左红右蓝各露一半。
    func testCenteredViewportKeepsBothHalves() {
        let out = ImageTools.croppedSquare(halfRedHalfBlue(), zoom: 1, offset: .zero, viewport: 100)
        XCTAssertTrue(isRed(out, at: CGPoint(x: 0.25, y: 0.5)))
        XCTAssertTrue(isBlue(out, at: CGPoint(x: 0.75, y: 0.5)))
    }

    /// 图片右移 50：取景框落到图片最左边 x∈[0,100]，整块都是红。
    func testDraggingRightRevealsLeftEdge() {
        let out = ImageTools.croppedSquare(halfRedHalfBlue(), zoom: 1,
                                           offset: CGSize(width: 50, height: 0), viewport: 100)
        XCTAssertTrue(isRed(out, at: CGPoint(x: 0.25, y: 0.5)))
        XCTAssertTrue(isRed(out, at: CGPoint(x: 0.75, y: 0.5)))
    }

    /// 放大两倍后拖到右边界：取景框落在 x∈[0,50]；拖到左边界则落在 x∈[150,200]。
    func testZoomedAndDraggedToEdges() {
        let right = ImageTools.croppedSquare(halfRedHalfBlue(), zoom: 2,
                                             offset: CGSize(width: 150, height: 0), viewport: 100)
        XCTAssertTrue(isRed(right, at: CGPoint(x: 0.5, y: 0.5)))
        let left = ImageTools.croppedSquare(halfRedHalfBlue(), zoom: 2,
                                            offset: CGSize(width: -150, height: 0), viewport: 100)
        XCTAssertTrue(isBlue(left, at: CGPoint(x: 0.5, y: 0.5)))
    }

    /// 400×200 的图：左半红、右半蓝。宽高都不是取景框（100）的整数倍关系下的「1 倍」，
    /// 专门暴露「取景框坐标」和「原图坐标」混用——真机上的照片几千点，取景框只有 320 点。
    private func bigHalfRedHalfBlue() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: format)
        return renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
        }
    }

    /// 照片比取景框大得多时，裁出来的仍必须是取景框里露出来的那一块。
    func testLargeImageCropsTheSelectedRegion() {
        // 不缩放不平移：取景框盖住原图 x∈[100,300]，左红右蓝各一半。
        let centered = ImageTools.croppedSquare(bigHalfRedHalfBlue(), zoom: 1, offset: .zero, viewport: 100)
        XCTAssertTrue(isRed(centered, at: CGPoint(x: 0.25, y: 0.5)), "放大图不拖动：左边应是红")
        XCTAssertTrue(isBlue(centered, at: CGPoint(x: 0.75, y: 0.5)), "放大图不拖动：右边应是蓝")

        // 图往左拖到头：取景框盖住原图右半 x∈[200,400]，整块是蓝。
        let left = ImageTools.croppedSquare(bigHalfRedHalfBlue(), zoom: 1,
                                            offset: CGSize(width: -50, height: 0), viewport: 100)
        XCTAssertTrue(isBlue(left, at: CGPoint(x: 0.5, y: 0.5)), "拖到左边界后应整块是蓝")

        // 放大两倍：取景框盖住原图中间 x∈[150,250]，仍是左红右蓝。
        let zoomed = ImageTools.croppedSquare(bigHalfRedHalfBlue(), zoom: 2, offset: .zero, viewport: 100)
        XCTAssertTrue(isRed(zoomed, at: CGPoint(x: 0.25, y: 0.5)), "放大两倍：左边应是红")
        XCTAssertTrue(isBlue(zoomed, at: CGPoint(x: 0.75, y: 0.5)), "放大两倍：右边应是蓝")
    }

    func testDegenerateInputFallsBackToCenterSquare() {
        let out = ImageTools.croppedSquare(halfRedHalfBlue(), zoom: 0, offset: .zero, viewport: 100)
        XCTAssertEqual(out.size.width, out.size.height, accuracy: 0.01)
    }
}
