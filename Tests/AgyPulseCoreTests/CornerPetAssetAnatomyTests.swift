import AgyPulseCore
import CoreGraphics
import Foundation
import ImageIO
import XCTest

/// 柯基分层萌宠贴图解剖比例与像素洁净度门禁测试
///
/// 用于在代码与资产演进期间自动拦截：
/// 1. 双爪过近/飞出，或左/右不对称及退化为平趴横爪；
/// 2. 红围巾断角在窗沿半头切线带（y ∈ 0.51...0.57）穿帮露出；
/// 3. 绿幕抠图边缘残留色溢污染。
final class CornerPetAssetAnatomyTests: XCTestCase {
    private struct RGBABuffer {
        let width: Int
        let height: Int
        let bytes: [UInt8]
    }

    private struct AlphaBox {
        let minX: Int
        let maxX: Int
        let minY: Int
        let maxY: Int

        var width: Double { Double(maxX - minX + 1) }
        var height: Double { Double(maxY - minY + 1) }
        var centerX: Double { Double(minX + maxX) * 0.5 }
    }

    func testAllLayeredCorgiPawsHaveNaturalShoulderSpanAndSymmetry() throws {
        let root = cornerPetResourcesURL()
        let variants = [
            ("corgi-red-scarf", CornerPetRigManifest.defaultCorgiRedScarfSpec),
            ("corgi-tricolor-geek", CornerPetRigManifest.defaultCorgiTricolorGeekSpec),
            ("corgi-caramel-bowtie", CornerPetRigManifest.defaultCorgiCaramelBowtieSpec),
        ]
        let spreadRatio = CornerPetEdgeCalibration.goldenDefault.topForegroundPawSpreadPt

        for (folder, spec) in variants {
            let base = try loadRGBA(url: root.appendingPathComponent("\(folder)/rig-layers/base-head-body.png"))
            let leftPaw = try loadRGBA(url: root.appendingPathComponent("\(folder)/rig-layers/paw-left.png"))
            let rightPaw = try loadRGBA(url: root.appendingPathComponent("\(folder)/rig-layers/paw-right.png"))

            let faceSpan = try measureCheekWidthInLedgeBand(base)
            let leftBox = try XCTUnwrap(measureAlphaBox(leftPaw), "\(folder) 左爪为空")
            let rightBox = try XCTUnwrap(measureAlphaBox(rightPaw), "\(folder) 右爪为空")

            // 1) 结合运行时外推偏移后的双爪中心距必须落在自然肩宽区间（0.80 ~ 1.12）
            let spreadPx = Double(leftPaw.width) * (spreadRatio / spec.baseWidthPt)
            let effectiveSpan = (rightBox.centerX + spreadPx) - (leftBox.centerX - spreadPx)
            let spanRatio = effectiveSpan / faceSpan
            XCTAssertGreaterThanOrEqual(spanRatio, 0.80, "\(folder) 双爪间距过近: ratio=\(spanRatio)")
            XCTAssertLessThanOrEqual(spanRatio, 1.12, "\(folder) 双爪间距过宽: ratio=\(spanRatio)")

            // 2) 左右爪相对画布中线保持高度对称且宽高统一
            let midX = Double(leftPaw.width) * 0.5
            let leftDist = midX - leftBox.centerX
            let rightDist = rightBox.centerX - midX
            XCTAssertLessThanOrEqual(abs(leftDist - rightDist), 10.0, "\(folder) 左右爪偏心不对称")
            XCTAssertLessThanOrEqual(abs(leftBox.width - rightBox.width), 6.0, "\(folder) 左右爪宽度差异过大")
            XCTAssertLessThanOrEqual(abs(leftBox.height - rightBox.height), 6.0, "\(folder) 左右爪高度差异过大")

            // 3) 拒绝扁平卧趴横臂：扒沿垂爪高宽比应 >= 0.80
            XCTAssertGreaterThanOrEqual(leftBox.height / leftBox.width, 0.80, "\(folder) 左爪比例扁平不像垂挂")
            XCTAssertGreaterThanOrEqual(rightBox.height / rightBox.width, 0.80, "\(folder) 右爪比例扁平不像垂挂")
        }
    }

    func testAllLayeredCorgiAssetsHaveZeroRedScarfLeakAndZeroGreenSpill() throws {
        let root = cornerPetResourcesURL()
        let redBase = try loadRGBA(
            url: root.appendingPathComponent("corgi-red-scarf/rig-layers/base-head-body.png")
        )
        let redLeakCount = countRedScarfLeakPixelsInLedgeBand(redBase)
        XCTAssertEqual(redLeakCount, 0, "红围巾柯基窗沿窄带仍残留红围巾穿帮像素")

        for folder in ["corgi-red-scarf", "corgi-tricolor-geek", "corgi-caramel-bowtie"] {
            for side in ["paw-left.png", "paw-right.png"] {
                let paw = try loadRGBA(
                    url: root.appendingPathComponent("\(folder)/rig-layers/\(side)")
                )
                let greenCount = countGreenSpillPixels(paw)
                XCTAssertEqual(greenCount, 0, "\(folder)/\(side) 存在绿幕边缘残留像素: \(greenCount)")
            }
        }
    }
}

private extension CornerPetAssetAnatomyTests {
    private func cornerPetResourcesURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources", isDirectory: true)
            .appendingPathComponent("CornerPet", isDirectory: true)
    }

    private func loadRGBA(url: URL) throws -> RGBABuffer {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil), "无法读取图片: \(url.path)")
        let cgImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), "无法解码图片: \(url.path)")
        let width = cgImage.width
        let height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let context = try XCTUnwrap(
            CGContext(
                data: &bytes,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return RGBABuffer(width: width, height: height, bytes: bytes)
    }

    private func measureAlphaBox(_ img: RGBABuffer) -> AlphaBox? {
        var minX = img.width
        var maxX = -1
        var minY = img.height
        var maxY = -1
        for y in 0..<img.height {
            for x in 0..<img.width {
                let a = img.bytes[(y * img.width + x) * 4 + 3]
                if a > 20 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                    minY = min(minY, y)
                    maxY = max(maxY, y)
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return AlphaBox(minX: minX, maxX: maxX, minY: minY, maxY: maxY)
    }

    private func measureCheekWidthInLedgeBand(_ img: RGBABuffer) throws -> Double {
        let yStart = Int(Double(img.height) * 0.50)
        let yEnd = Int(Double(img.height) * 0.57)
        var minX = img.width
        var maxX = -1
        for y in yStart..<yEnd {
            for x in 0..<img.width {
                let a = img.bytes[(y * img.width + x) * 4 + 3]
                if a > 30 {
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                }
            }
        }
        XCTAssertGreaterThan(maxX, minX)
        return Double(maxX - minX)
    }

    private func countRedScarfLeakPixelsInLedgeBand(_ img: RGBABuffer) -> Int {
        let yStart = Int(Double(img.height) * 0.50)
        let yEnd = Int(Double(img.height) * 0.64)
        let mouthMinX = Int(Double(img.width) * 0.43)
        let mouthMaxX = Int(Double(img.width) * 0.57)
        var count = 0
        for y in yStart..<yEnd {
            for x in 0..<img.width where x < mouthMinX || x > mouthMaxX {
                let idx = (y * img.width + x) * 4
                let a = Int(img.bytes[idx + 3])
                guard a > 30 else { continue }
                // 还原非预乘色彩，精准识别鲜红围巾像素（排除暖焦糖脸颊毛）
                let r = Double(img.bytes[idx]) * 255.0 / Double(a)
                let g = Double(img.bytes[idx + 1]) * 255.0 / Double(a)
                let b = Double(img.bytes[idx + 2]) * 255.0 / Double(a)
                if r > 110.0 && r > g * 1.65 && r > b * 1.65 {
                    count += 1
                }
            }
        }
        return count
    }

    private func countGreenSpillPixels(_ img: RGBABuffer) -> Int {
        var count = 0
        for i in stride(from: 0, to: img.bytes.count, by: 4) {
            let a = Int(img.bytes[i + 3])
            guard a > 20 else { continue }
            let r = Int(img.bytes[i]) * 255 / a
            let g = Int(img.bytes[i + 1]) * 255 / a
            let b = Int(img.bytes[i + 2]) * 255 / a
            if g - max(r, b) > 14 {
                count += 1
            }
        }
        return count
    }
}
