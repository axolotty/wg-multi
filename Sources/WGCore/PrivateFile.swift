import Darwin
import Foundation

public struct PrivateFileError: Error, Equatable {
    public let errno: Int32
    public var message: String { String(cString: strerror(errno)) }
}

/// Writes a file readable by its owner only (600), atomically: the data goes into a
/// temp file created 600 next to the destination (O_EXCL, so never through a link),
/// then rename(2) puts it in place. A link at the destination is replaced, not followed.
public enum PrivateFile {
    public static func write(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent().path
        var template = Array((dir + "/." + url.lastPathComponent + ".XXXXXX").utf8CString)
        let fd = mkstemp(&template)  // mode 600, O_EXCL
        guard fd >= 0 else { throw PrivateFileError(errno: errno) }
        let tmp = String(cString: template)
        var done = false
        defer {
            close(fd)
            if !done { unlink(tmp) }
        }
        guard fchmod(fd, 0o600) == 0 else { throw PrivateFileError(errno: errno) }
        try data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < buf.count {
                let n = Darwin.write(fd, buf.baseAddress! + offset, buf.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw PrivateFileError(errno: errno)
                }
                offset += n
            }
        }
        guard fsync(fd) == 0 else { throw PrivateFileError(errno: errno) }
        guard rename(tmp, url.path) == 0 else { throw PrivateFileError(errno: errno) }
        done = true
    }
}
