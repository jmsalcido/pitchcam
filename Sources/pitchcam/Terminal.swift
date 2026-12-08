import Foundation

enum C {
    static let reset = "\u{1B}[0m"
    static let bold = "\u{1B}[1m"
    static let dim = "\u{1B}[2m"
    static let red = "\u{1B}[31m"
    static let green = "\u{1B}[32m"
    static let yellow = "\u{1B}[33m"
    static let blue = "\u{1B}[34m"
    static let magenta = "\u{1B}[35m"
    static let cyan = "\u{1B}[36m"
}

func fail(_ message: String) -> Never {
    Term.restore()
    print("\n\(C.red)✗\(C.reset) \(message)")
    exit(1)
}

func info(_ label: String, _ value: String) {
    print("  \(C.cyan)▸\(C.reset) \(C.dim)\(label.padding(toLength: 10, withPad: " ", startingAt: 0))\(C.reset) \(value)")
}

func formatTime(_ t: TimeInterval) -> String {
    let s = max(0, Int(t))
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
        : String(format: "%02d:%02d", s / 60, s % 60)
}

enum Term {
    nonisolated(unsafe) private static var original: termios?

    /// Numbered menu. Returns the 0-based index chosen.
    static func menu(_ title: String, _ items: [String], defaultIndex: Int = 0) -> Int {
        print("\n\(C.bold)\(title)\(C.reset)")
        for (i, item) in items.enumerated() {
            let mark = i == defaultIndex ? "\(C.cyan)›\(C.reset)" : " "
            print("  \(mark) \(C.dim)\(String(format: "%2d", i + 1)))\(C.reset) \(item)")
        }
        while true {
            print("  \(C.dim)choose [\(defaultIndex + 1)]:\(C.reset) ", terminator: "")
            guard let line = readLine() else { exit(0) }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return defaultIndex }
            if let n = Int(t), n >= 1, n <= items.count { return n - 1 }
            print("  \(C.yellow)Enter a number between 1 and \(items.count).\(C.reset)")
        }
    }

    /// Single keypresses without Enter, no echo. Ctrl‑C still raises SIGINT.
    static func enableRaw() {
        var t = termios()
        guard tcgetattr(STDIN_FILENO, &t) == 0 else { return }
        original = t
        t.c_lflag &= ~tcflag_t(ICANON | ECHO)
        tcsetattr(STDIN_FILENO, TCSANOW, &t)
        print("\u{1B}[?25l", terminator: "")  // hide cursor
    }

    static func restore() {
        if var o = original {
            tcsetattr(STDIN_FILENO, TCSANOW, &o)
            original = nil
        }
        print("\u{1B}[?25h", terminator: "")  // show cursor
    }

    static func readKeys(_ handler: @escaping @Sendable (UInt8) -> Void) {
        let thread = Thread {
            var b: UInt8 = 0
            while read(STDIN_FILENO, &b, 1) == 1 {
                let c = b
                DispatchQueue.main.async { handler(c) }
            }
        }
        thread.start()
    }

    static func statusLine(_ s: String) {
        print("\r\u{1B}[2K\(s)", terminator: "")
    }
}
