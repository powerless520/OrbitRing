import Foundation
import Darwin

/// A single bounded request and reply per connection, shared only within the current uid.
enum MCPTransport {
    enum Failure: Error { case unavailable, invalid }
    private static let directory = "/private/tmp/OrbitRing-\(geteuid())"
    private static let path = directory + "/mcp.sock"
    private static let limit = 4 * 1024 * 1024

    private static func socketFD() throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.unavailable }
        return fd
    }

    private static func address(_ action: (UnsafePointer<sockaddr>, socklen_t) -> Int32) throws {
        var addr = sockaddr_un()
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { throw Failure.invalid }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { buffer in
            buffer.copyBytes(from: bytes.map { UInt8(bitPattern: $0) })
        }
        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                action($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { throw Failure.unavailable }
    }

    private static func checkDirectory() throws {
        var info = stat()
        guard lstat(directory, &info) == 0, info.st_uid == geteuid(),
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR), info.st_mode & 0o077 == 0 else { throw Failure.unavailable }
    }

    private static func prepare(_ fd: Int32, seconds: Int) throws {
        var uid = uid_t(), gid = gid_t()
        var flag: Int32 = 1
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid(),
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &flag, socklen_t(MemoryLayout<Int32>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0 else { throw Failure.unavailable }
    }

    private static func send<T: Encodable>(_ value: T, to fd: Int32) throws {
        let data = try JSONEncoder().encode(value)
        guard data.count <= limit else { throw Failure.invalid }
        var count = UInt32(data.count).bigEndian
        var frame = Data(bytes: &count, count: 4)
        frame.append(data)
        try frame.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Failure.unavailable }
                offset += n
            }
        }
    }

    private static func read(_ count: Int, from fd: Int32) throws -> Data {
        guard count > 0, count <= limit else { throw Failure.invalid }
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            var offset = 0
            while offset < count {
                let n = Darwin.read(fd, buffer.baseAddress!.advanced(by: offset), count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Failure.unavailable }
                offset += n
            }
        }
        return data
    }

    private static func receive<T: Decodable>(_ type: T.Type, from fd: Int32) throws -> T {
        let length = try read(4, from: fd).reduce(0) { ($0 << 8) | Int($1) }
        return try JSONDecoder().decode(type, from: read(length, from: fd))
    }

    static func call(_ request: MCPRequest) throws -> MCPReply {
        try checkDirectory()
        let fd = try socketFD()
        defer { close(fd) }
        try address { Darwin.connect(fd, $0, $1) }
        try prepare(fd, seconds: request.tool == .preview ? 310 : 10)
        try send(request, to: fd)
        return try receive(MCPReply.self, from: fd)
    }

    typealias Handler = @MainActor (MCPRequest, @escaping (MCPReply) -> Void) -> Void

    static func listen(handler: @escaping Handler) throws -> () -> Void {
        guard mkdir(directory, 0o700) == 0 || errno == EEXIST else { throw Failure.unavailable }
        try checkDirectory()
        let lock = open(directory + "/listener.lock", O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw Failure.unavailable }
        let fd: Int32
        do { fd = try socketFD() } catch { close(lock); throw error }
        do {
            var info = stat()
            if lstat(path, &info) == 0 {
                guard info.st_uid == geteuid(), info.st_mode & mode_t(S_IFMT) == mode_t(S_IFSOCK), unlink(path) == 0
                else { throw Failure.unavailable }
            }
            try address { Darwin.bind(fd, $0, $1) }
            guard Darwin.listen(fd, 4) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw Failure.unavailable }
        } catch {
            close(fd)
            close(lock)
            throw error
        }
        let queue = DispatchQueue(label: "OrbitRing.mcp")
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            do {
                guard fcntl(client, F_SETFL, 0) == 0 else { throw Failure.unavailable }
                try prepare(client, seconds: 5)
                let request = try receive(MCPRequest.self, from: client)
                DispatchQueue.main.async {
                    handler(request) { reply in
                        queue.async {
                            defer { close(client) }
                            try? send(reply, to: client)
                        }
                    }
                }
            } catch { close(client) }
        }
        source.setCancelHandler {
            close(fd)
            unlink(path)
            close(lock)
        }
        source.resume()
        return { source.cancel() }
    }
}
