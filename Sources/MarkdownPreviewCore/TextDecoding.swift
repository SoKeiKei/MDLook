import Foundation

public enum TextDecoding {
    /// Decodes UTF-8 first, then UTF-16/32 by byte order mark, then common East Asian legacy encodings.
    public static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE, 0, 0]) || data.starts(with: [0, 0, 0xFE, 0xFF]) {
            return String(data: data, encoding: .utf32)
        }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        // Binary data that merely carries a Markdown extension.
        guard !data.prefix(8_192).contains(0) else {
            return nil
        }

        let candidates: [CFStringEncodings] = [.GB_18030_2000, .big5, .shiftJIS, .EUC_KR]
        let suggested = candidates.map {
            NSNumber(value: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding($0.rawValue)))
        }
        var converted: NSString?
        var lossy: ObjCBool = false
        let encoding = NSString.stringEncoding(
            for: data,
            encodingOptions: [
                .suggestedEncodingsKey: suggested,
                .useOnlySuggestedEncodingsKey: true,
                .allowLossyKey: false
            ],
            convertedString: &converted,
            usedLossyConversion: &lossy
        )
        if encoding != 0, !lossy.boolValue, let converted {
            return converted as String
        }

        // A few damaged bytes should not hide an otherwise readable UTF-8 file.
        let repaired = String(decoding: data, as: UTF8.self)
        let damaged = repaired.unicodeScalars.lazy.filter { $0 == "\u{FFFD}" }.count
        return damaged * 50 < repaired.unicodeScalars.count ? repaired : nil
    }
}
