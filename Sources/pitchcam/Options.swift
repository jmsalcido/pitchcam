import Foundation
import CoreGraphics

enum Corner: String { case bl, br, tl, tr }

struct Options {
    var help = false
    var list = false

    // Target (any of these skips the target menu)
    var screenIndex: Int?
    var window: String?
    var area = false
    var region: CGRect?  // top-left global points

    var mic: String?
    var cam: String?
    var corner: Corner = .bl
    var bubble: CGFloat = 220

    var outDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies/pitchcam")
    var fps = 60
    var maxWidth = 3840
    var crf = 20
    var preset = "slow"
    var keepRaw = false
    var systemAudio = false
    var countdown = 3

    var settings: RecordSettings {
        RecordSettings(outDir: outDir, fps: fps, maxWidth: maxWidth, crf: crf, preset: preset, keepRaw: keepRaw,
                       systemAudio: systemAudio, countdown: countdown, bubble: bubble, corner: corner)
    }

    static let usage = """
    \(C.bold)pitchcam\(C.reset) — record your screen + face bubble + mic, Loom style.

    \(C.bold)USAGE\(C.reset)
      pitchcam [options]          interactive menus for anything not given

    \(C.bold)WHAT TO RECORD\(C.reset)
      --screen N                  whole display N (see --list)
      --window TEXT               window whose app/title contains TEXT
      --area                      jump straight to drag-to-select
      --region X,Y,W,H            exact area in points (top-left origin)

    \(C.bold)DEVICES\(C.reset)
      --mic NAME|N|none           microphone by name fragment or number
      --cam NAME|N|none           camera for the bubble
      --corner bl|br|tl|tr        bubble corner (default bl)
      --bubble s|m|l|POINTS       bubble size (default m = 220pt)
      --system-audio              also record computer sound

    \(C.bold)OUTPUT\(C.reset)
      --out DIR                   default ~/Movies/pitchcam
      --fps N                     default 60
      --max-width PX              default 3840 (4K)
      --crf N                     H.264 quality, lower = better (default 20)
      --fast                      faster, slightly larger encode
      --keep-raw                  keep the original HEVC .mov segments
      --countdown N | --no-countdown

      --list                      list screens, windows, mics, cameras
      -h, --help

    \(C.bold)WHILE RECORDING\(C.reset)
      space  pause/resume    r  restart    q / Enter / Ctrl‑C  stop & save
      Drag the face bubble to move it, double-click it to change size.

    \(C.bold)CREDITS\(C.reset)
    \(Credits.plain.split(separator: "\n").map { "  " + $0 }.joined(separator: "\n"))
    """

    static func parse(_ args: [String]) -> Options {
        var o = Options()
        var it = args.makeIterator()
        func value(_ flag: String) -> String {
            guard let v = it.next() else { fail("\(flag) needs a value") }
            return v
        }
        func int(_ flag: String) -> Int {
            let v = value(flag)
            guard let n = Int(v) else { fail("\(flag) expects a number, got \(v)") }
            return n
        }
        while let a = it.next() {
            switch a {
            case "-h", "--help": o.help = true
            case "--list": o.list = true
            case "--screen", "--display": o.screenIndex = int(a)
            case "--window": o.window = value(a)
            case "--area": o.area = true
            case "--region":
                let parts = value(a).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                guard parts.count == 4 else { fail("--region expects X,Y,W,H") }
                o.region = CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
            case "--mic": o.mic = value(a)
            case "--cam", "--camera": o.cam = value(a)
            case "--corner":
                let v = value(a)
                guard let c = Corner(rawValue: v.lowercased()) else { fail("--corner must be bl, br, tl or tr") }
                o.corner = c
            case "--bubble":
                switch value(a).lowercased() {
                case "s": o.bubble = 160
                case "m": o.bubble = 220
                case "l": o.bubble = 300
                case let v:
                    guard let n = Double(v), n >= 80 else { fail("--bubble must be s, m, l or points ≥ 80") }
                    o.bubble = n
                }
            case "--out": o.outDir = URL(fileURLWithPath: (value(a) as NSString).expandingTildeInPath)
            case "--fps": o.fps = max(10, min(120, int(a)))
            case "--max-width": o.maxWidth = max(320, int(a))
            case "--crf": o.crf = max(0, min(51, int(a)))
            case "--fast": o.preset = "veryfast"
            case "--keep-raw": o.keepRaw = true
            case "--system-audio": o.systemAudio = true
            case "--countdown": o.countdown = max(0, int(a))
            case "--no-countdown": o.countdown = 0
            default: fail("Unknown option \(a). Try --help")
            }
        }
        return o
    }
}
