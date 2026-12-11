import CoreGraphics
import XCTest

/// Tests for the blank-capture guard that keeps a missing Screen Recording
/// grant from writing a note whose image contains only annotations.
final class CaptureValidationTests: XCTestCase {

    func testFlatPrivacyPlaceholderIsDetected() {
        let image = makeImage(width: 400, height: 260) { context in
            context.setFillColor(red: 45 / 255, green: 45 / 255, blue: 49 / 255, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 260))
        }

        XCTAssertTrue(ImageUtilities.isNearlyUniform(image))
    }

    func testScreenshotWithContentIsNotTreatedAsBlank() {
        let image = makeImage(width: 600, height: 400) { context in
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
            context.setFillColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1)
            for row in 0..<8 {
                for column in 0..<10 {
                    let rect = CGRect(x: 30 + column * 54,
                                      y: 30 + row * 44,
                                      width: 36,
                                      height: 24)
                    context.fill(rect)
                }
            }
        }

        XCTAssertFalse(ImageUtilities.isNearlyUniform(image))
    }

    func testMenuBarFragmentOutsideCenterDoesNotDefeatDetection() {
        let image = makeImage(width: 600, height: 400) { context in
            context.setFillColor(red: 45 / 255, green: 45 / 255, blue: 49 / 255, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
            // A short strip along the very top edge, like the menu bar or dock
            // fragment that can still appear in a denied capture.
            context.setFillColor(red: 0.8, green: 0.8, blue: 0.85, alpha: 1)
            context.fill(CGRect(x: 0, y: 394, width: 600, height: 6))
        }

        XCTAssertTrue(ImageUtilities.isNearlyUniform(image))
    }

    // MARK: - Helpers

    private func makeImage(width: Int,
                           height: Int,
                           draw: (CGContext) -> Void) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: 0,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else {
            XCTFail("Could not create test bitmap context")
            return CGImage.empty
        }
        draw(context)
        guard let image = context.makeImage() else {
            XCTFail("Could not render test image")
            return CGImage.empty
        }
        return image
    }
}

private extension CGImage {
    static var empty: CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil,
                                width: 1,
                                height: 1,
                                bitsPerComponent: 8,
                                bytesPerRow: 0,
                                space: colorSpace,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }
}
