import CoreImage
import Foundation
import ImageIO
import ScannerKit

// Usage: page-cleanup [--known-issuers <file.json>] <output directory> <page images or .text.json files...>
// The known issuers are a JSON list of names for every page, or an object giving the list of each page by its name.
// Writes the automatic result and every look of each page, its text as <name>.text.json, prints the analysis,
// then writes scan.pdf with all pages in their automatic look.
// A .text.json file written by an earlier run is only detected again, in a fraction of the time.
// The details and the PDF are made by the app's ScanProcessor, on a scan kept in a temporary folder
// whose flat pages are the files given, or the file turned upright when it says it is turned.
var arguments = CommandLine.arguments.dropFirst()
var knownIssuers: (String) -> KnownIssuers = { _ in KnownIssuers() }
if arguments.first == "--known-issuers", arguments.count >= 2 {
    let data = try Data(contentsOf: URL(filePath: arguments.dropFirst().first!))
    if let names = try? JSONDecoder().decode([String].self, from: data) {
        let known = KnownIssuers(names)
        knownIssuers = { _ in known }
    } else {
        let names = try JSONDecoder().decode([String: [String]].self, from: data)
        knownIssuers = { KnownIssuers(names[$0] ?? []) }
    }
    arguments = arguments.dropFirst(2)
}
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("Usage: page-cleanup [--known-issuers <file.json>] <output directory> <page images...>\n".utf8))
    exit(1)
}
let output = URL(filePath: arguments.first!)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let context = CIContext(options: [.cacheIntermediates: false])
let cleaner = PageCleaner(context: context)
let extractor = PageExtractor(context: context)
let temporary = FileManager.default.temporaryDirectory.appending(path: "page-cleanup-\(UUID().uuidString)")
defer { try? FileManager.default.removeItem(at: temporary) }
let store = ScanStore(scansDirectory: temporary, documentsDirectory: temporary, keptDirectory: temporary)
let processor = ScanProcessor(store: store, paper: .a4)
var scan = Scan(name: "Scan")
try FileManager.default.createDirectory(at: store.directory(of: scan.id), withIntermediateDirectories: true)

struct PageText: Codable {
    var aspectRatio: Double
    var lines: [TextLine]
}

func printDetails(of document: DetectedDocument) {
    let details = document.details
    print("  names: \(FileNamer.names(for: document.parts, date: .now))")
    print("  details: \(details.documentType.rawValue) · issuer \(details.issuer ?? "-") · date \(details.date.map(FileNamer.isoDate) ?? "-") · number \(details.number ?? "-") · keys \(document.issuerKeys)")
}

for path in arguments.dropFirst() {
    let url = URL(filePath: path)
    if path.hasSuffix(".text.json") {
        let text = try JSONDecoder().decode(PageText.self, from: Data(contentsOf: url))
        let name = String(url.lastPathComponent.dropLast(".text.json".count))
        printDetails(of: DocumentDetector().detect(lines: text.lines, aspectRatio: text.aspectRatio, knownIssuers: knownIssuers(name)))
        print("\(name): text, ")
        continue
    }
    guard let page = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
        print("\(url.lastPathComponent): cannot read")
        continue
    }
    let started = Date()
    let analysis = try await cleaner.analyze(page)
    let analyzed = Date()
    let scanPage = ScanPage(quad: nil, analysis: analysis)
    let name = url.deletingPathExtension().lastPathComponent
    for look in [nil] + PageLook.allCases.map(Optional.some) {
        let image = cleaner.render(page, analysis: analysis, look: look ?? analysis.suggestedLook)
        if look == nil {
            let reading = Date()
            let document = try await processor.detectDocument(on: scanPage, flat: page, scanID: scan.id, knownIssuers: knownIssuers(name))
            let lines = store.text(of: scanPage, scanID: scan.id) ?? []
            print(String(format: "  text: %d lines, %d characters, %.0f ms", lines.count, lines.reduce(0) { $0 + $1.text.count }, Date().timeIntervalSince(reading) * 1000))
            let text = PageText(aspectRatio: image.extent.width / image.extent.height, lines: lines)
            try JSONEncoder().encode(text).write(to: output.appending(path: "\(name).text.json"))
            printDetails(of: document)
        }
        guard let data = extractor.jpegData(of: image, quality: 0.8) else { continue }
        try data.write(to: output.appending(path: "\(name)-\(look?.rawValue ?? "auto").jpg"))
    }
    let flat = store.flatURL(scanID: scan.id, page: scanPage)
    if (page.properties[kCGImagePropertyOrientation as String] as? Int ?? 1) == 1 {
        try FileManager.default.copyItem(at: url, to: flat)
    } else if let data = extractor.jpegData(of: page, quality: 0.9) {
        try data.write(to: flat)
    }
    scan.pages.append(scanPage)
    print(String(format: "%@: %@, %@, skew %.2f°, color %.4f, picture %.3f, marks %.4f, line %.4f, analysis %.0f ms", name, analysis.suggestedLook.rawValue, analysis.orientation.rawValue, analysis.skewDegrees, analysis.colorFraction, analysis.pictureFraction, analysis.markFraction, analysis.textLineHeight ?? 0, analyzed.timeIntervalSince(started) * 1000))
}

if !scan.pages.isEmpty {
    let started = Date()
    let data = try await processor.pdfData(of: scan)
    try data.write(to: output.appending(path: "scan.pdf"))
    print(String(format: "scan.pdf: %d pages, %d KB, %d KB per page, %.0f ms", scan.pages.count, data.count / 1024, data.count / 1024 / max(1, scan.pages.count), Date().timeIntervalSince(started) * 1000))
}
