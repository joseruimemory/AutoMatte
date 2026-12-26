import AutoMatteCore
import Foundation

let usage = """
usage: automatte <image>... [-o <dir>] [--size 2048] [--square] [--area 0.42] [--margin 0.04]
                 [--format png,jpeg,avif] [--flatten FFFFFF] [--bg-tolerance 8]
                 [--shadow-tolerance 45] [--vision-only] [--centroid] [--sku <sku>] [--json]

Cuts product photos out of their background. The image is cut to the object's edges, with the photo's
own pixels: never enlarged, only made smaller when its longest side passes --size. With --square, every
object goes on a square canvas of --size instead, scaled to the same visual weight (equal-area
normalisation, --area, --margin, --centroid). --vision-only uses Apple's subject mask alone, as the app's
AI SUBJECT engine, even on a plain background. Everything runs on this Mac: no network.

Exit status: 0 when every image was written (an image that needs a look is still written, and marked
"review" in the output and in --json), 1 when an image could not be read or written.
"""

struct Arguments {
    var inputs: [URL] = []
    var outputDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    var options = MatteOptions()
    var formats: [OutputFormat] = [.png]
    var flatten = SIMD3<Float>(1, 1, 1)
    var sku: String?
    var json = false
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("automatte: " + message + "\n").utf8))
    exit(1)
}

func hexColor(_ s: String) -> SIMD3<Float>? {
    let hex = s.hasPrefix("#") ? String(s.dropFirst()) : s
    guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
    return SIMD3(Float((v >> 16) & 0xFF) / 255, Float((v >> 8) & 0xFF) / 255, Float(v & 0xFF) / 255)
}

func parse(_ argv: [String]) -> Arguments {
    var a = Arguments()
    var it = argv.makeIterator()
    func value(_ flag: String) -> String {
        guard let v = it.next() else { fail("\(flag) needs a value") }
        return v
    }
    func number(_ flag: String) -> Double {
        guard let d = Double(value(flag)) else { fail("\(flag) needs a number") }
        return d
    }
    while let arg = it.next() {
        switch arg {
        case "-h", "--help": print(usage); exit(0)
        case "-o", "--output": a.outputDir = URL(fileURLWithPath: value(arg), isDirectory: true)
        case "--area": a.options.targetArea = number(arg)
        case "--size": a.options.canvasSize = Int(number(arg))
        case "--margin": a.options.minMargin = number(arg)
        case "--bg-tolerance": a.options.backgroundTolerance = Float(number(arg))
        case "--shadow-tolerance": a.options.shadowTolerance = Float(number(arg))
        case "--vision-only": a.options.visionOnly = true
        case "--centroid": a.options.centering = .centroid
        case "--square": a.options.layout = .square
        case "--sku": a.sku = value(arg)
        case "--json": a.json = true
        case "--flatten":
            guard let c = hexColor(value(arg)) else { fail("--flatten needs a colour such as FFFFFF") }
            a.flatten = c
        case "--format":
            let list = value(arg).lowercased().split(separator: ",").map { $0 == "jpg" ? "jpeg" : String($0) }
            a.formats = list.map {
                guard let f = OutputFormat(rawValue: $0) else { fail("unknown format \($0) (png, jpeg, avif)") }
                guard OutputFormat.available.contains(f) else { fail("this Mac cannot write \($0)") }
                return f
            }
        default:
            if arg.hasPrefix("-") { fail("unknown option \(arg)\n\n\(usage)") }
            a.inputs.append(URL(fileURLWithPath: arg))
        }
    }
    if a.inputs.isEmpty { print(usage); exit(1) }
    if a.sku != nil && a.inputs.count > 1 { fail("--sku only makes sense with a single image") }
    return a
}

let args = parse(Array(CommandLine.arguments.dropFirst()))
do { _ = try args.options.validated() } catch { fail("\(error)") }
try? FileManager.default.createDirectory(at: args.outputDir, withIntermediateDirectories: true)

let matte = Matte(options: args.options)
var status: Int32 = 0
var report: [[String: Any]] = []

for input in args.inputs {
    do {
        let r = try matte.process(input)
        var written: [String] = []
        for f in args.formats {
            let out = args.outputDir.appendingPathComponent(OutputNaming.outputName(for: input, sku: args.sku, format: f))
            try Exporter.write(r.image, as: f, to: out, flatten: args.flatten)
            written.append(out.path)
        }
        let flags = r.flags.sorted().map(\.rawValue)
        if args.json {
            report.append(["input": input.path, "outputs": written, "mode": r.mode.rawValue,
                           "area": (r.area * 1000).rounded() / 1000, "scale": (r.scale * 1000).rounded() / 1000,
                           "review": flags])
        } else {
            let tag = flags.isEmpty ? "ok" : "review (" + flags.joined(separator: ", ") + ")"
            print("\(input.lastPathComponent)  →  \(written.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))  "
                  + "[\(r.mode.rawValue), area \(String(format: "%.3f", r.area)), scale \(String(format: "%.2f", r.scale))]  \(tag)")
        }
    } catch {
        status = 1
        if args.json {
            report.append(["input": input.path, "error": "\(error)"])
        } else {
            FileHandle.standardError.write(Data("\(input.lastPathComponent): \(error)\n".utf8))
        }
    }
}

if args.json, let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
    print(String(decoding: data, as: UTF8.self))
}
exit(status)
