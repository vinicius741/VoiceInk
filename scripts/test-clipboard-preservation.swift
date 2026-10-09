import AppKit
import SwiftUI

// Only the clipboard message view depends on the app theme.
enum AppTheme {
    enum Status { static let positive = Color.green }
}

@main
struct ClipboardPreservationTests {
    @MainActor
    static func main() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let preserver = ClipboardPreserver(pasteboard: pasteboard)
        var assertions = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            precondition(condition(), message)
            assertions += 1
        }
        func copy(_ text: String) {
            pasteboard.clearContents()
            precondition(pasteboard.setString(text, forType: .string))
        }
        func pause(_ seconds: Double) async throws {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }

        copy("Original clipboard")
        let first = preserver.prepare("First dictation", restoreClipboard: true)!
        expect(pasteboard.string(forType: .string) == "First dictation", "Prepare the dictated text for paste")
        expect(pasteboard.string(forType: ClipboardManager.pasteSessionType) == first.id, "Mark temporary paste sessions")
        preserver.scheduleRestore(for: first, after: 0.02)
        try await pause(0.06)
        expect(pasteboard.string(forType: .string) == "Original clipboard", "Restore the original clipboard after a paste")
        expect(pasteboard.string(forType: ClipboardManager.pasteSessionType) == nil, "Remove temporary markers after restoration")

        copy("Original before rapid dictations")
        let rapidFirst = preserver.prepare("Rapid first", restoreClipboard: true)!
        preserver.scheduleRestore(for: rapidFirst, after: 0.02)
        let rapidSecond = preserver.prepare("Rapid second", restoreClipboard: true)!
        try await pause(0.06)
        expect(pasteboard.string(forType: .string) == "Rapid second", "Cancel older restore timers during another paste")
        preserver.restoreNow(for: rapidFirst)
        expect(pasteboard.string(forType: .string) == "Rapid second", "Ignore completion of an older paste")
        let rapidThird = preserver.prepare("Rapid third", restoreClipboard: true)!
        preserver.scheduleRestore(for: rapidThird, after: 0.02)
        try await pause(0.06)
        expect(pasteboard.string(forType: .string) == "Original before rapid dictations", "Restore the original across three overlapping dictations")
        expect(!preserver.isCurrent(rapidSecond), "Restored clipboard invalidates older paste ownership")

        copy("Old clipboard")
        let beforeNewCopy = preserver.prepare("Dictation", restoreClipboard: true)!
        preserver.scheduleRestore(for: beforeNewCopy, after: 0.02)
        copy("New user copy")
        try await pause(0.06)
        expect(pasteboard.string(forType: .string) == "New user copy", "Keep a new copy made during the restore delay")

        let sameText = preserver.prepare("Identical text", restoreClipboard: true)!
        preserver.scheduleRestore(for: sameText, after: 0.02)
        copy("Identical text")
        expect(!preserver.isCurrent(sameText), "Detect a new user copy even when its text matches dictation")
        try await pause(0.06)
        expect(pasteboard.string(forType: .string) == "Identical text", "Do not overwrite a same-text user copy")

        let interrupted = preserver.prepare("Interrupted dictation", restoreClipboard: true)!
        copy("Copied during dictation")
        let afterCopy = preserver.prepare("Next dictation", restoreClipboard: true)!
        preserver.restoreNow(for: interrupted)
        preserver.restoreNow(for: afterCopy)
        expect(pasteboard.string(forType: .string) == "Copied during dictation", "Use the latest user copy as the next original clipboard")

        pasteboard.clearContents()
        let empty = preserver.prepare("From empty clipboard", restoreClipboard: true)!
        preserver.restoreNow(for: empty)
        expect((pasteboard.pasteboardItems ?? []).isEmpty, "Restore an empty clipboard")

        let richText = Data("{\\rtf1\\ansi Rich clipboard}".utf8)
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32
        )!
        let imageData = bitmap.tiffRepresentation!
        let richItem = NSPasteboardItem()
        richItem.setString("Rich clipboard", forType: .string)
        richItem.setData(richText, forType: .rtf)
        richItem.setData(imageData, forType: .tiff)
        let fileItem = NSPasteboardItem()
        fileItem.setString("file:///tmp/clipboard-test.txt", forType: .fileURL)
        pasteboard.clearContents()
        expect(pasteboard.writeObjects([richItem, fileItem]), "Prepare a clipboard with several items and formats")
        let richSession = preserver.prepare("Rich dictation", restoreClipboard: true)!
        preserver.restoreNow(for: richSession)
        let restoredItems = pasteboard.pasteboardItems!
        expect(restoredItems.count == 2, "Keep all clipboard items")
        expect(restoredItems[0].string(forType: .string) == "Rich clipboard", "Keep the text representation")
        expect(restoredItems[0].data(forType: .rtf) == richText, "Keep rich text bytes")
        expect(restoredItems[0].data(forType: .tiff) == imageData, "Keep image bytes")
        expect(restoredItems[1].string(forType: .fileURL) == "file:///tmp/clipboard-test.txt", "Keep copied files")

        copy("Before failed paste")
        let failed = preserver.prepare("Undelivered text", restoreClipboard: true)!
        preserver.restoreNow(for: failed)
        expect(pasteboard.string(forType: .string) == "Before failed paste", "Restore immediately when a paste command fails")

        let disabled = preserver.prepare("Explicitly retained dictation", restoreClipboard: false)!
        preserver.scheduleRestore(for: disabled, after: 0.02)
        try await pause(0.06)
        expect(pasteboard.string(forType: .string) == "Explicitly retained dictation", "Respect disabling clipboard preservation")
        expect(pasteboard.string(forType: ClipboardManager.pasteSessionType) == nil, "Intentional clipboard copies have no temporary session marker")

        print("Passed \(assertions) clipboard preservation regression checks.")
    }
}
