import CoreGraphics
import Foundation
import ImageIO

@MainActor private var failures = 0

@MainActor private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if condition() {
        print("✓ \(message)")
    } else {
        print("✗ \(message)")
        failures += 1
    }
}

private func solidImage(width: Int, height: Int) -> CGImage {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

private func colorImage(
    width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat,
    space: CGColorSpace = CGColorSpaceCreateDeviceRGB()
) -> CGImage {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(colorSpace: space, components: [red, green, blue, 1])!)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

/// Red, green, blue across three pixels, so the sampled one names which pixel was read.
private func stripedImage() -> CGImage {
    let context = CGContext(
        data: nil, width: 3, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
    context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    context.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 2, y: 0, width: 1, height: 1))
    return context.makeImage()!
}

private func decodedImage(_ data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

private func pixel(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
    pixels.withUnsafeMutableBytes { bytes in
        let context = CGContext(
            data: bytes.baseAddress,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(
            image,
            in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    let base = (y * image.width + x) * 4
    return (pixels[base], pixels[base + 1], pixels[base + 2], pixels[base + 3])
}

private func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
    pixel(image, x: x, y: y).a
}

@main
private enum ScreenshotTest {
    @MainActor
    static func main() {
        let frozen = ScreenshotSnapshot(image: solidImage(width: 200, height: 120), pointSize: CGSize(width: 100, height: 60))
        let retinaCrop = frozen.cropped(to: CGRect(x: 10, y: 5, width: 30, height: 20), scale: .retina)
        check(retinaCrop?.width == 60 && retinaCrop?.height == 40, "frozen Retina region preserves pixel density")
        let oneXCrop = frozen.cropped(to: CGRect(x: 10, y: 5, width: 30, height: 20), scale: .oneX)
        check(oneXCrop?.width == 30 && oneXCrop?.height == 20, "frozen region respects 1x output")
        check(frozen.cropped(to: CGRect(x: -1, y: 0, width: 2, height: 2), scale: .retina) == nil, "frozen crop rejects outside-display regions")
        let stripes = ScreenshotSnapshot(image: stripedImage(), pointSize: CGSize(width: 3, height: 1))
        let green = stripes.cropped(to: CGRect(x: 1, y: 0, width: 1, height: 1), scale: .oneX)!
        check(ScreenshotColorSampler.hexColor(from: green) == "#00FF00", "color mode samples the original frozen pixel")
        let rows = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        rows.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        rows.fill(CGRect(x: 0, y: 2, width: 4, height: 2))
        rows.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        rows.fill(CGRect(x: 0, y: 0, width: 4, height: 2))
        let rowSnapshot = ScreenshotSnapshot(image: rows.makeImage()!, pointSize: CGSize(width: 2, height: 2))
        let topRect = ScreenshotGeometry.captureRect(fromScreenLocal: CGRect(x: 0, y: 1, width: 2, height: 1), screenHeight: 2)
        let top = rowSnapshot.cropped(to: topRect, scale: .oneX)!
        check(ScreenshotColorSampler.hexColor(from: top) == "#FF0000", "AppKit top selection crops the top snapshot row without flipping")

        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        check(
            ScreenshotGeometry.selectionRect(
                from: CGPoint(x: 500, y: 400),
                to: CGPoint(x: 100, y: 200),
                within: bounds)
                == CGRect(x: 100, y: 200, width: 400, height: 200),
            "reverse drag normalizes the selection")
        check(
            ScreenshotGeometry.selectionRect(
                from: CGPoint(x: 100, y: 100),
                to: CGPoint(x: 1600, y: -20),
                within: bounds)
                == CGRect(x: 100, y: 0, width: 1340, height: 100),
            "selection clamps to its display")

        let capture = ScreenshotGeometry.captureRect(
            fromScreenLocal: CGRect(x: 120, y: 100, width: 300, height: 200),
            screenHeight: 900)
        check(
            capture == CGRect(x: 120, y: 600, width: 300, height: 200),
            "display-local selection converts to top-origin capture space")
        let secondaryCapture = ScreenshotGeometry.captureRect(
            fromScreenLocal: CGRect(x: 50, y: 1500, width: 100, height: 200),
            screenHeight: 2048)
        check(
            secondaryCapture == CGRect(x: 50, y: 348, width: 100, height: 200),
            "secondary-display capture is independent of its global origin")

        check(ScreenshotGeometry.isCapturable(CGRect(x: 0, y: 0, width: 1, height: 1)),
              "one-point selection is capturable")
        check(!ScreenshotGeometry.isCapturable(CGRect(x: 0, y: 0, width: 0, height: 20)),
              "zero-width click is rejected")

        check(ScreenshotGeometry.cornerRadiusPixels == 4, "corner radius is exactly four pixels")
        check(
            ScreenshotGeometry.roundedCornerRadius(forPixelSize: CGSize(width: 6, height: 20)) == 3,
            "small captures clamp the radius to half their shortest side")

        check(
            ScreenshotGeometry.colorSampleRect(
                around: CGPoint(x: 10.6, y: 20.4), within: bounds)
                == CGRect(x: 10, y: 20, width: 1, height: 1),
            "a colour sample reads the one point under the pointer")
        check(
            ScreenshotGeometry.colorSampleRect(
                around: CGPoint(x: 1440, y: 900), within: bounds)
                == CGRect(x: 1439, y: 899, width: 1, height: 1),
            "a sample on the display edge stays on the display")

        check(
            ScreenshotColorSampler.hexColor(
                from: colorImage(width: 1, height: 1, red: 1, green: 0, blue: 0)) == "#FF0000",
            "a red pixel names itself #FF0000")
        check(
            ScreenshotColorSampler.hexColor(
                from: colorImage(width: 1, height: 1, red: 0, green: 1, blue: 0)) == "#00FF00",
            "the hex channel order is red-green-blue")
        check(
            ScreenshotColorSampler.hexColor(from: stripedImage()) == "#00FF00",
            "a multi-pixel capture samples its centre")
        let p3Hex = ScreenshotColorSampler.hexColor(
            from: colorImage(
                width: 1, height: 1, red: 0.8, green: 0.2, blue: 0.2,
                space: CGColorSpace(name: CGColorSpace.displayP3)!))
        check(
            p3Hex != nil && p3Hex != "#CC3333",
            "a Display-P3 capture converts to sRGB rather than reading raw bytes")

        let candidates = [
            ScreenshotWindowCandidate(
                id: 1, layer: 0, alpha: 1,
                bounds: CGRect(x: 100, y: 100, width: 400, height: 300)),
            ScreenshotWindowCandidate(
                id: 2, layer: 0, alpha: 1,
                bounds: CGRect(x: 0, y: 0, width: 1440, height: 900)),
        ]
        check(
            ScreenshotWindowPicker.target(
                at: CGPoint(x: 200, y: 200), in: candidates, excluding: [])?.id == 1,
            "the front-most window under the pointer wins")
        check(
            ScreenshotWindowPicker.target(
                at: CGPoint(x: 800, y: 200), in: candidates, excluding: [])?.id == 2,
            "the pointer outside the front window falls through to the one below")
        check(
            ScreenshotWindowPicker.target(
                at: CGPoint(x: 200, y: 200), in: candidates, excluding: [1])?.id == 2,
            "the capture's own overlay panels are never a target")
        check(
            ScreenshotWindowPicker.target(
                at: CGPoint(x: 2000, y: 2000), in: candidates, excluding: []) == nil,
            "the pointer over no window highlights nothing")

        let floating = [
            ScreenshotWindowCandidate(
                id: 6, layer: 3, alpha: 1,
                bounds: CGRect(x: 0, y: 0, width: 440, height: 320)),
        ]
        check(
            ScreenshotWindowPicker.target(
                at: CGPoint(x: 10, y: 10), in: floating, excluding: [])?.id == 6,
            "a floating utility window — Spotter's own Notes among them — is capturable")

        let rejected = [
            ScreenshotWindowCandidate(
                id: 3, layer: 25, alpha: 1,
                bounds: CGRect(x: 0, y: 0, width: 400, height: 300)),
            ScreenshotWindowCandidate(
                id: 4, layer: 0, alpha: 0,
                bounds: CGRect(x: 0, y: 0, width: 400, height: 300)),
            ScreenshotWindowCandidate(
                id: 5, layer: 0, alpha: 1,
                bounds: CGRect(x: 0, y: 0, width: 400, height: 12)),
            ScreenshotWindowCandidate(
                id: 7, layer: 1000, alpha: 1,
                bounds: CGRect(x: 0, y: 0, width: 400, height: 300)),
        ]
        check(
            ScreenshotWindowPicker.target(
                at: CGPoint(x: 10, y: 10), in: rejected, excluding: []) == nil,
            "menu-bar layers, the capture overlay's level, invisible windows and slivers are skipped")

        let flipped = ScreenshotWindowPicker.appKitRect(
            fromDisplaySpace: CGRect(x: 120, y: 100, width: 300, height: 200),
            primaryScreenMaxY: 900)
        check(
            flipped == CGRect(x: 120, y: 600, width: 300, height: 200),
            "a top-origin window rectangle flips into AppKit's global space")
        check(
            ScreenshotWindowPicker.displaySpacePoint(
                fromAppKit: CGPoint(x: 120, y: 600), primaryScreenMaxY: 900)
                == CGPoint(x: 120, y: 300),
            "an AppKit pointer location flips into window-server space")
        check(
            ScreenshotWindowCandidate(id: 9, layer: 0, alpha: 1, bounds: .zero).ownerPID == 0,
            "a window candidate without an owner defaults to no Accessibility target")

        // The W×H readout beside a drag.
        check(ScreenshotGeometry.sizeLabelText(for: CGSize(width: 212.6, height: 314.2)) == "213×314",
            "the size readout rounds to whole points with a multiplication sign")
        let labelBounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let labelSize = CGSize(width: 60, height: 18)
        check(ScreenshotGeometry.sizeLabelFrame(size: labelSize, pointer: CGPoint(x: 500, y: 400), within: labelBounds)
                == CGRect(x: 514, y: 368, width: 60, height: 18),
            "the size readout sits below-right of the pointer")
        check(ScreenshotGeometry.sizeLabelFrame(size: labelSize, pointer: CGPoint(x: 980, y: 400), within: labelBounds).maxX
                == 966,
            "near the right edge the readout flips to the pointer's left")
        check(ScreenshotGeometry.sizeLabelFrame(size: labelSize, pointer: CGPoint(x: 500, y: 10), within: labelBounds).minY
                == 24,
            "near the bottom edge the readout flips above the pointer")
        let cornered = ScreenshotGeometry.sizeLabelFrame(
            size: labelSize, pointer: CGPoint(x: 1000, y: 800), within: labelBounds)
        check(labelBounds.contains(cornered), "in the top-right corner the readout still stays on the display")

        // Hover element picking: leaf-first chain from the Accessibility hit test.
        let pickWindow = CGRect(x: 100, y: 100, width: 800, height: 600)
        let pickPoint = CGPoint(x: 210, y: 215)
        let chain = [
            ScreenshotElementNode(frame: CGRect(x: 205, y: 210, width: 4, height: 12), role: "AXStaticText"),
            ScreenshotElementNode(frame: CGRect(x: 200, y: 200, width: 120, height: 32), role: "AXButton"),
            ScreenshotElementNode(frame: CGRect(x: 199, y: 199, width: 121, height: 33), role: "AXGroup"),
            ScreenshotElementNode(frame: CGRect(x: 150, y: 150, width: 400, height: 300), role: "AXGroup"),
            ScreenshotElementNode(frame: CGRect(x: 600, y: 600, width: 50, height: 50), role: "AXGroup"),
            ScreenshotElementNode(frame: CGRect(x: 50, y: 120, width: 2000, height: 900), role: "AXScrollArea"),
            ScreenshotElementNode(frame: pickWindow, role: "AXWindow"),
        ]
        let picked = ScreenshotElementPicker.candidates(chain: chain, point: pickPoint, window: pickWindow)
        check(
            picked == [
                CGRect(x: 199, y: 199, width: 121, height: 33),
                CGRect(x: 150, y: 150, width: 400, height: 300),
                CGRect(x: 100, y: 120, width: 800, height: 580),
                pickWindow,
            ],
            "candidates skip slivers and elements away from the pointer, merge near-identical boxes, clip to the window and end on it")
        check(
            ScreenshotElementPicker.candidates(chain: [], point: pickPoint, window: pickWindow) == [pickWindow],
            "an app that answers nothing still offers its window")
        check(
            ScreenshotElementPicker.candidates(
                chain: [], point: .zero, window: CGRect(x: 0, y: 0, width: 4, height: 400)).isEmpty,
            "a sliver window offers nothing to click")
        check(
            ScreenshotElementPicker.candidates(
                chain: [ScreenshotElementNode(frame: CGRect(x: 300, y: 50, width: 100, height: 100), role: nil)],
                point: CGPoint(x: 350, y: 120), window: pickWindow)
                == [CGRect(x: 300, y: 100, width: 100, height: 50), pickWindow],
            "an element scrolled partly above the window keeps only its visible part")
        check(
            ScreenshotElementPicker.candidates(
                chain: [ScreenshotElementNode(frame: CGRect(x: 320, y: 300, width: -120, height: -100), role: nil)],
                point: CGPoint(x: 250, y: 250), window: pickWindow).first
                == CGRect(x: 200, y: 200, width: 120, height: 100),
            "a negative-size frame is standardized rather than dropped")
        check(
            ScreenshotElementPicker.retainedIndex(previous: nil, in: picked) == 0,
            "with no scroll choice the narrowest element is highlighted")
        check(
            ScreenshotElementPicker.retainedIndex(previous: CGRect(x: 151, y: 150, width: 400, height: 300), in: picked) == 1,
            "a widened box survives a pointer move that stays inside it")
        check(
            ScreenshotElementPicker.retainedIndex(previous: CGRect(x: 0, y: 0, width: 30, height: 30), in: picked) == 0,
            "leaving the widened box falls back to the narrowest element")
        check(
            ScreenshotElementPicker.index(after: 0, steps: 2, count: 4) == 2
                && ScreenshotElementPicker.index(after: 3, steps: 5, count: 4) == 3
                && ScreenshotElementPicker.index(after: 1, steps: -4, count: 4) == 0
                && ScreenshotElementPicker.index(after: 0, steps: 1, count: 0) == 0,
            "scroll steps clamp between the leaf and the window")
        check(
            ScreenshotElementPicker.inspectsAccessibility(ofOwner: 4321, selfPID: 1234)
                && !ScreenshotElementPicker.inspectsAccessibility(ofOwner: 1234, selfPID: 1234)
                && !ScreenshotElementPicker.inspectsAccessibility(ofOwner: 0, selfPID: 1234),
            "hover picking never queries Spotter's own windows, or a window with no owner, through Accessibility")
        check(
            ScreenshotElementPicker.isClick(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 13, y: 7))
                && !ScreenshotElementPicker.isClick(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 14, y: 10)),
            "a press that travels under four points is a click, beyond it a drag")

        var wheel = ScreenshotElementScrollStepper()
        check(wheel.steps(delta: 1, continuous: false) == 1, "one wheel notch is one level")
        check(wheel.steps(delta: -3, continuous: false) == -3, "wheel acceleration moves several levels")
        var pad = ScreenshotElementScrollStepper()
        let padSteps = [1.5, 1.5, 1.5, 1.5, 1.5].map { pad.steps(delta: $0, continuous: true) }
        check(padSteps == [0, 0, 1, 0, 0], "trackpad deltas accumulate to a level every four lines")
        check(pad.steps(delta: -1.5, continuous: true) == 0 && pad.steps(delta: -3, continuous: true) == -1,
            "reversing a trackpad swipe discards the leftover budget from the other direction")
        pad.reset()
        check(pad.steps(delta: 3.9, continuous: true) == 0, "reset clears the trackpad budget")

        let source = solidImage(width: 12, height: 12)
        let roundedData = ScreenshotImageProcessor.tiffData(
            from: source, roundedCorners: true)
        let rounded = roundedData.flatMap(decodedImage)
        check(rounded?.width == 12 && rounded?.height == 12,
              "rounded TIFF preserves pixel dimensions")
        check(rounded.map { alpha($0, x: 0, y: 0) == 0 } == true,
              "rounded TIFF makes the corner transparent")
        check(rounded.map { alpha($0, x: 6, y: 6) == 255 } == true,
              "rounded TIFF preserves interior pixels")

        let squareData = ScreenshotImageProcessor.tiffData(
            from: source, roundedCorners: false)
        let square = squareData.flatMap(decodedImage)
        check(square.map { alpha($0, x: 0, y: 0) == 255 } == true,
              "disabled rounding preserves square corners")

        let head = ScreenshotAnnotationGeometry.arrowHead(
            from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0), width: 4)
        check(head.tip == CGPoint(x: 100, y: 0), "the arrow head tip is the drag end")
        check(
            abs(head.left.y + head.right.y) < 0.001 && head.left.x == head.right.x,
            "the arrow head is symmetric around the shaft")
        check(
            head.shaftEnd.x < 100 && head.shaftEnd.x > 0,
            "the shaft stops inside the head")
        let stubby = ScreenshotAnnotationGeometry.arrowHead(
            from: CGPoint(x: 0, y: 0), to: CGPoint(x: 5, y: 0), width: 4)
        check(stubby.shaftEnd.x >= 0, "a tiny arrow clamps its head to the drag length")

        let base = solidImage(width: 100, height: 100)
        check(
            ScreenshotAnnotationRenderer.flatten(image: base, annotations: []) === base,
            "flattening zero annotations returns the capture untouched")
        let marked = ScreenshotAnnotationRenderer.flatten(
            image: base,
            annotations: [
                ScreenshotAnnotation(
                    shape: .rectangle(CGRect(x: 30, y: 30, width: 40, height: 40)),
                    color: .blue,
                    width: 4)
            ])
        check(marked != nil, "flattening a rectangle produces an image")
        if let marked {
            let edge = pixel(marked, x: 32, y: 50)
            check(
                edge.b > 180 && edge.r < 120,
                "the rectangle edge pixel takes the annotation color")
            let center = pixel(marked, x: 50, y: 50)
            check(
                center.r > 180 && center.b < 120,
                "the rectangle interior keeps the capture pixels")
        }

        check(
            ScreenshotCaptureScale.retina.pixelScale(nativeScale: 2) == 2
                && ScreenshotCaptureScale.oneX.pixelScale(nativeScale: 2) == 1,
            "capture scale honors or ignores the display's native density")
        check(
            ScreenshotCaptureScale.retina.pixelScale(nativeScale: 0.5) == 1,
            "a nonsense native scale never shrinks a retina capture")
        let retinaPixels = ScreenshotCaptureScale.retina.pixelSize(
            forPointSize: CGSize(width: 300, height: 200), nativeScale: 2)
        check(
            retinaPixels.width == 600 && retinaPixels.height == 400,
            "a retina capture doubles its point size on a 2x display")
        let onePixels = ScreenshotCaptureScale.oneX.pixelSize(
            forPointSize: CGSize(width: 300, height: 200), nativeScale: 2)
        check(
            onePixels.width == 300 && onePixels.height == 200,
            "a 1x capture keeps one pixel per point")
        let tiny = ScreenshotCaptureScale.oneX.pixelSize(
            forPointSize: CGSize(width: 0.2, height: 0.2), nativeScale: 2)
        check(tiny.width == 1 && tiny.height == 1, "a sub-pixel region still captures one pixel")

        check(
            ScreenshotFileFormat.png.preservesTransparency
                && !ScreenshotFileFormat.jpeg.preservesTransparency,
            "only PNG can carry a rounded corner")
        check(
            ScreenshotFileFormat.jpeg.fileExtension == "jpg"
                && ScreenshotFileFormat.png.fileExtension == "png",
            "each format names its own extension")
        let corner = solidImage(width: 40, height: 40)
        let pngRounded = ScreenshotImageProcessor.fileData(
            from: corner, format: .png, roundedCorners: true).flatMap(decodedImage)
        check(
            pngRounded.map { alpha($0, x: 0, y: 0) == 0 } == true,
            "a rounded PNG keeps its corner transparent")
        let jpegRounded = ScreenshotImageProcessor.fileData(
            from: corner, format: .jpeg, roundedCorners: true).flatMap(decodedImage)
        check(
            jpegRounded.map { alpha($0, x: 0, y: 0) == 255 } == true,
            "a JPEG squares the corner instead of encoding a black wedge")
        check(
            (ScreenshotImageProcessor.fileData(from: corner, format: .jpeg, roundedCorners: false)?
                .count ?? 0) > 0,
            "JPEG encoding produces data")

        let box = CGSize(width: 124, height: 73)
        let wide = ScreenshotThumbnail.outerSize(
            forPixelSize: CGSize(width: 1600, height: 900), maximum: box, border: 4)
        check(
            wide.width == 124 && wide.height <= 73,
            "a wide capture fills the thumbnail box's width")
        let tall = ScreenshotThumbnail.outerSize(
            forPixelSize: CGSize(width: 400, height: 1200), maximum: box, border: 4)
        check(
            tall.height == 73 && tall.width < 124,
            "a tall capture fits the box's height instead of letterboxing")
        check(
            ScreenshotThumbnail.outerSize(
                forPixelSize: CGSize(width: 65, height: 65), maximum: box, border: 4)
                == CGSize(width: 73, height: 73),
            "a square capture stays square inside its frame")
        let sliver = ScreenshotThumbnail.outerSize(
            forPixelSize: CGSize(width: 2000, height: 1), maximum: box, border: 4)
        check(
            sliver.height >= 1 + 8 && sliver.width <= 124,
            "a one-pixel-tall capture still gets a visible thumbnail")
        check(
            ScreenshotThumbnail.outerSize(forPixelSize: .zero, maximum: box, border: 4) == box,
            "an empty capture falls back to the full box")

        func fragment(_ text: String, _ x: Double, _ y: Double, _ h: Double = 0.05)
            -> ScreenshotTextLayout.Fragment
        {
            ScreenshotTextLayout.Fragment(
                string: text, box: CGRect(x: x, y: y, width: 0.2, height: h))
        }
        // Vision hands back fragments in no useful order; these arrive deliberately scrambled.
        let page = [
            fragment("world", 0.35, 0.80), fragment("Hello", 0.10, 0.80),
            fragment("third", 0.10, 0.40), fragment("second", 0.10, 0.60),
        ]
        check(
            ScreenshotTextLayout.text(from: page) == "Hello world\nsecond\nthird",
            "fragments reassemble top-to-bottom then left-to-right")
        check(ScreenshotTextLayout.lines(from: page).count == 3, "same-row fragments share a line")
        check(
            ScreenshotTextLayout.text(from: []).isEmpty,
            "no fragments recognize to an empty string")
        check(
            ScreenshotTextLayout.text(from: [fragment("", 0.1, 0.5), fragment("kept", 0.1, 0.5)])
                == "kept",
            "empty fragments drop out rather than padding the line")
        // A tall heading must not swallow the smaller row beneath it.
        let heading = fragment("Heading", 0.10, 0.70, 0.12)
        let below = fragment("body", 0.10, 0.66, 0.03)
        check(
            ScreenshotTextLayout.lines(from: [heading, below]).count == 2,
            "a tall fragment does not absorb a shorter one below it")
        check(
            ScreenshotTextLayout.overlap(
                of: CGRect(x: 0, y: 0, width: 1, height: 0.1),
                and: CGRect(x: 0, y: 0.2, width: 1, height: 0.1)) == 0,
            "fragments that never overlap vertically score zero")
        check(
            ScreenshotTextLayout.overlap(
                of: CGRect(x: 0, y: 0, width: 1, height: 0.1),
                and: CGRect(x: 0, y: 0, width: 1, height: 0.1)) == 1,
            "identical spans score a full overlap")
        check(
            ScreenshotTextLayout.text(fromTranscript: "\n\nLine 1  \n\n\n  第二行\r\nThird\n\n")
                == "Line 1\n第二行\nThird",
            "a Live Text transcript loses its stray blank lines and edge spaces but keeps its order")
        check(ScreenshotTextLayout.text(fromTranscript: "  \n\n ").isEmpty, "a blank transcript is empty text")
        check(ScreenshotTextLayout.text(fromTranscript: "a  b") == "a  b", "spacing inside a line is left alone")
        check(
            ScreenshotTextLayout.text(fromTranscript: "Error: file not found （code 404） ［x］")
                == "Error: file not found (code 404) [x]",
            "full-width brackets around ASCII return to ASCII")
        check(
            ScreenshotTextLayout.text(fromTranscript: "请注意（重要）和（v1.0 版本）")
                == "请注意（重要）和（v1.0 版本）",
            "full-width brackets around Chinese stay full-width")

        let stamp = Date(timeIntervalSince1970: 1_785_000_000)
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        check(
            ScreenshotFileName.name(forApp: "Claude", at: stamp, timeZone: tokyo)
                == "Claude_SpotterScreenshot_2607260220",
            "a capture is named after the app it came from")
        check(
            ScreenshotFileName.name(forApp: "Visual Studio Code", at: stamp, timeZone: tokyo)
                == "VisualStudioCode_SpotterScreenshot_2607260220",
            "spaces and separators are stripped out of the app name")
        check(
            ScreenshotFileName.name(forApp: nil, at: stamp, timeZone: tokyo)
                == "SpotterScreenshot_2607260220",
            "an unknown app leaves the marker and the stamp")
        check(
            ScreenshotFileName.name(forApp: "  ", at: stamp, timeZone: tokyo)
                == "SpotterScreenshot_2607260220",
            "an app name with nothing usable in it is dropped")
        check(
            ScreenshotFileName.isScreenshot(
                fileName: ScreenshotFileName.name(forApp: "Mail", at: stamp) + ".png"),
            "a name this scheme wrote reads back as a screenshot")
        check(
            !ScreenshotFileName.isScreenshot(fileName: "IMG_4021.png"),
            "an ordinary image is not a screenshot")

        if failures > 0 { exit(1) }
        print("All screenshot tests passed.")
    }
}
