import Foundation

/// Splits a file handle's bytes into `\n`-terminated lines (without the terminator).
///
/// Reads happen on a dedicated thread with blocking `read(2)`, not on the Swift
/// concurrency pool: `FileHandle.bytes` blocks a cooperative thread per reader,
/// which starves the pool when several connections run at once.
enum LineReader {
    static func lines(from handle: FileHandle) -> AsyncThrowingStream<Data, any Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
        let thread = Thread {
            let descriptor = handle.fileDescriptor
            let chunkSize = 64 * 1024
            var chunk = [UInt8](repeating: 0, count: chunkSize)
            var line = Data()
            while true {
                let count = chunk.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, chunkSize) }
                if count < 0 {
                    if errno == EINTR { continue }
                    continuation.finish(throwing: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
                    return
                }
                if count == 0 {
                    break
                }
                var start = 0
                for index in 0..<count where chunk[index] == UInt8(ascii: "\n") {
                    line.append(contentsOf: chunk[start..<index])
                    continuation.yield(line)
                    line.removeAll(keepingCapacity: true)
                    start = index + 1
                }
                line.append(contentsOf: chunk[start..<count])
            }
            if !line.isEmpty {
                continuation.yield(line)
            }
            continuation.finish()
        }
        thread.name = "com.willswire.fm-acp.line-reader"
        thread.start()
        return stream
    }
}
