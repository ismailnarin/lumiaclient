import Foundation

enum AppLogLevel: String {
    case debug = "DEBUG"
    case info = "INFO"
    case warn = "WARN"
    case error = "ERROR"
}

enum AppLogger {
    static func debug(_ message: @autoclosure () -> String) {
#if DEBUG
        log(.debug, message())
#endif
    }

    static func info(_ message: @autoclosure () -> String) {
        log(.info, message())
    }

    static func warn(_ message: @autoclosure () -> String) {
        log(.warn, message())
    }

    static func error(_ message: @autoclosure () -> String) {
        log(.error, message())
    }

    private static func log(_ level: AppLogLevel, _ message: String) {
        print("[\(level.rawValue)] \(message)")
    }
}

