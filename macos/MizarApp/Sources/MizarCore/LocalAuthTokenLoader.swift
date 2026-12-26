import Darwin
import Foundation

public enum LocalAuthTokenError: LocalizedError, Equatable {
    case emptyPath
    case openFailed(Int32)
    case symlinkRejected
    case notRegularFile
    case wrongOwner(expected: uid_t, actual: uid_t)
    case insecurePermissions(mode: mode_t)
    case tooLarge(Int)
    case readFailed(Int32)
    case invalidTokenFormat

    public var errorDescription: String? {
        switch self {
        case .emptyPath:
            return MizarStrings.text("Local auth token path is empty")
        case .openFailed(let code):
            return MizarStrings.text("Unable to open local auth token file (errno %@)", "\(code)")
        case .symlinkRejected:
            return MizarStrings.text("Local auth token path must not be a symlink")
        case .notRegularFile:
            return MizarStrings.text("Local auth token path must be a regular file")
        case .wrongOwner:
            return MizarStrings.text("Local auth token file owner does not match current user")
        case .insecurePermissions(let mode):
            let octal = String(mode & 0o777, radix: 8)
            return MizarStrings.text("Local auth token file permissions are too permissive (0%@); expected 0600", "\(octal)")
        case .tooLarge:
            return MizarStrings.text("Local auth token file exceeds maximum allowed size")
        case .readFailed(let code):
            return MizarStrings.text("Unable to read local auth token file (errno %@)", "\(code)")
        case .invalidTokenFormat:
            return MizarStrings.text("Local auth token file contains an invalid token format")
        }
    }
}

public enum LocalAuthTokenLoader {
    public static let maxFileBytes = 4096
    public static let minTokenLength = 16
    public static let maxTokenLength = 256

    /// Resolves the preferred token file path from control socket status, env override, or default config path.
    public static func resolveTokenPath(
        reportedPath: String?,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: String = NSHomeDirectory()
    ) -> String {
        if let reported = reportedPath?.trimmingCharacters(in: .whitespacesAndNewlines), !reported.isEmpty {
            return reported
        }
        if let envPath = environment["MIZAR_LOCAL_TOKEN_FILE"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envPath.isEmpty {
            return envPath
        }
        return URL(fileURLWithPath: homeDirectory)
            .appendingPathComponent("Library/Application Support/Mizar/local-auth.token")
            .path
    }

    /// Reads a local auth token securely without following symlinks and enforcing owner-only (0600-style) permissions.
    /// Token contents are never included in errors or logs.
    public static func loadToken(
        from path: String,
        expectedUID: uid_t = getuid()
    ) throws -> String {
        let trimmedPath = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else {
            throw LocalAuthTokenError.emptyPath
        }

        let fd = open(trimmedPath, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            let code = errno
            if code == ELOOP {
                throw LocalAuthTokenError.symlinkRejected
            }
            throw LocalAuthTokenError.openFailed(code)
        }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0 else {
            throw LocalAuthTokenError.readFailed(errno)
        }

        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw LocalAuthTokenError.notRegularFile
        }

        guard st.st_uid == expectedUID else {
            throw LocalAuthTokenError.wrongOwner(expected: expectedUID, actual: st.st_uid)
        }

        let permBits = st.st_mode & 0o777
        guard (permBits & 0o077) == 0 else {
            throw LocalAuthTokenError.insecurePermissions(mode: permBits)
        }

        guard st.st_size > 0 else {
            throw LocalAuthTokenError.invalidTokenFormat
        }
        guard st.st_size <= maxFileBytes else {
            throw LocalAuthTokenError.tooLarge(Int(st.st_size))
        }

        var buffer = [UInt8](repeating: 0, count: Int(st.st_size))
        var offset = 0
        while offset < buffer.count {
            let n = read(fd, &buffer[offset], buffer.count - offset)
            if n < 0 {
                if errno == EINTR { continue }
                throw LocalAuthTokenError.readFailed(errno)
            }
            if n == 0 {
                break
            }
            offset += n
        }

        defer {
            // Best-effort zeroing of transient buffer before returning.
            for i in 0..<buffer.count {
                buffer[i] = 0
            }
        }

        let data = Data(buffer.prefix(offset))
        guard let raw = String(data: data, encoding: .utf8) else {
            throw LocalAuthTokenError.invalidTokenFormat
        }

        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidTokenFormat(token) else {
            throw LocalAuthTokenError.invalidTokenFormat
        }
        return token
    }

    public static func isValidTokenFormat(_ token: String) -> Bool {
        let count = token.utf8.count
        guard count >= minTokenLength && count <= maxTokenLength else {
            return false
        }
        // Only printable URL/header-safe token characters (hex, base64url, dashes/underscores).
        for byte in token.utf8 {
            let isDigit = byte >= 0x30 && byte <= 0x39
            let isUpper = byte >= 0x41 && byte <= 0x5A
            let isLower = byte >= 0x61 && byte <= 0x7A
            let isDash = byte == 0x2D
            let isUnderscore = byte == 0x5F
            if !(isDigit || isUpper || isLower || isDash || isUnderscore) {
                return false
            }
        }
        return true
    }
}
