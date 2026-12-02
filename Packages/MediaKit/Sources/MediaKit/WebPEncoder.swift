import CWebP
import Foundation

enum WebPEncoder {
    /// Lossy WebP at the given quality, equivalent to `cwebp -q <quality>`.
    /// Opaque images get no alpha chunk; libwebp drops alpha when every pixel is opaque.
    static func encode(_ pixels: SRGBPixels, quality: Float) throws -> Data {
        var output: UnsafeMutablePointer<UInt8>?
        let size = pixels.rgba.withUnsafeBufferPointer { buffer in
            WebPEncodeRGBA(
                buffer.baseAddress, Int32(pixels.width), Int32(pixels.height), Int32(pixels.bytesPerRow),
                quality, &output
            )
        }
        guard size > 0, let output else { throw ImagePipelineError.encodeFailed }
        defer { WebPFree(output) }
        return Data(bytes: output, count: size)
    }
}

/// Reads the chunk list of a WebP (RIFF) file. Used to prove no metadata chunks were written.
public enum WebPContainer {
    /// Four-character chunk IDs in file order, such as `["VP8 "]` or `["VP8X", "ALPH", "VP8 "]`.
    /// Returns nil when the data isn't a well-formed WebP file.
    public static func chunkIDs(in data: Data) -> [String]? {
        let bytes = [UInt8](data)
        guard bytes.count >= 12,
              String(decoding: bytes[0..<4], as: UTF8.self) == "RIFF",
              String(decoding: bytes[8..<12], as: UTF8.self) == "WEBP"
        else { return nil }
        let riffEnd = min(bytes.count, 8 + Int(readLE32(bytes, 4)))

        var ids: [String] = []
        var offset = 12
        while offset + 8 <= riffEnd {
            ids.append(String(decoding: bytes[offset..<offset + 4], as: UTF8.self))
            let length = Int(readLE32(bytes, offset + 4))
            offset += 8 + length + (length & 1)  // chunks are padded to an even length
        }
        return offset == riffEnd ? ids : nil
    }

    private static func readLE32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }
}
