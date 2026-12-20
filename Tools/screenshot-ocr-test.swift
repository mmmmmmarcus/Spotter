import AppKit

// Runs the real on-device text recognizer against rendered mixed Chinese and English, so an engine change cannot silently regress reading.
@main
@MainActor
struct ScreenshotOCRTests {
    static var failures = 0

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if condition() { print("PASS  \(message)") } else { failures += 1; print("FAIL  \(message)") }
    }

    static let truth = [
        "Spotter 是一个 macOS 菜单栏启动器", "Press Tab to recognise text in a region", "今天下午三点在会议室讨论发布计划",
        "The build finished in 58 seconds", "请把截图里的文字复制到剪贴板", "Accessibility permission is required",
        "北京时间 2026年12月20日 星期日", "Clipboard history keeps 500 items", "设置 → 通用 → 天气 → 立即更新",
        "Error: file not found (code 404)", "我们需要在周五之前完成代码审查", "Rounded corners use a 4-pixel radius",
    ]

    static func render(lines: [String], pointSize: CGFloat, width: CGFloat, scale: CGFloat = 2) -> CGImage {
        let height = CGFloat(max(lines.count, 1)) * pointSize * 1.7 + 40
        let context = CGContext(
            data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 0.97, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width * scale, height: height * scale))
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for (index, line) in lines.enumerated() {
            (line as NSString).draw(
                at: CGPoint(x: 20, y: height - 30 - CGFloat(index) * pointSize * 1.7),
                withAttributes: [.font: NSFont.systemFont(ofSize: pointSize), .foregroundColor: NSColor(white: 0.1, alpha: 1)])
        }
        return context.makeImage()!
    }

    static func characters(_ text: String) -> [Character] { Array(text.filter { !$0.isWhitespace }) }

    static func accuracy(of output: String) -> Double {
        let expected = characters(truth.joined()), actual = characters(output)
        guard !actual.isEmpty else { return 0 }
        var row = Array(0...actual.count)
        for i in 1...expected.count {
            var diagonal = row[0]
            row[0] = i
            for j in 1...actual.count {
                let above = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, diagonal + (expected[i - 1] == actual[j - 1] ? 0 : 1))
                diagonal = above
            }
        }
        return 1 - Double(row[actual.count]) / Double(expected.count)
    }

    static func timed(_ image: CGImage) async -> (text: String, ms: Int) {
        let start = CFAbsoluteTimeGetCurrent()
        let text = (try? await ScreenshotTextRecognizer.text(in: image)) ?? ""
        return (text, Int((CFAbsoluteTimeGetCurrent() - start) * 1000))
    }

    static func main() async {
        _ = NSApplication.shared
        check(ScreenshotTextRecognizer.usesLiveText, "this Mac reads text through Live Text")

        let first = await timed(render(lines: truth, pointSize: 13, width: 420))
        print("      first read: \(first.ms) ms")
        // Vision's cold model load took ~27 s; anything near that is the regression this switch removed.
        check(first.ms < 8_000, "the first read in a fresh process finishes without a cold model load")
        let lines = first.text.split(separator: "\n").map(String.init)
        let exact = truth.compactMap { expected in lines.firstIndex { characters($0) == characters(expected) } }
        print("      exact lines \(exact.count)/\(truth.count), accuracy \(String(format: "%.1f", accuracy(of: first.text) * 100))%")
        check(exact.count >= 10, "at least ten of twelve mixed-language lines read exactly")
        check(accuracy(of: first.text) >= 0.97, "at least 97% of characters read correctly")
        check(exact == exact.sorted(), "lines come back in reading order")
        check(lines.allSatisfy { !$0.isEmpty && $0 == $0.trimmingCharacters(in: .whitespaces) },
            "the copied text has no blank lines or edge spaces")
        check(first.text.contains("今天下午三点在会议室讨论发布计划") && first.text.contains("Error: file not found (code 404)"),
            "a Chinese line and an English line with punctuation both survive intact")

        let wide = await timed(render(lines: truth, pointSize: 15, width: 1600))
        print("      wide read: \(wide.ms) ms")
        check(wide.ms < 3_000, "a warm full-width read stays interactive")
        check(accuracy(of: wide.text) >= 0.97, "a full-width capture reads as accurately as a narrow one")

        let blank = await timed(render(lines: [], pointSize: 13, width: 300))
        check(blank.text.isEmpty, "a capture with no text recognizes to an empty string")

        print(failures == 0 ? "All screenshot OCR checks passed" : "\(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
