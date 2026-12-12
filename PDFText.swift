import Foundation
import PDFKit
import Darwin

if CommandLine.arguments.count != 2 { exit(1) }
guard let file = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments[1])), !file.isLocked else { exit(2) }
var output = ""
for i in 0..<min(10,file.pageCount) {
    if let s = file.page(at:i)?.string { output += String(s.prefix(4900)) + " " }
    if output.count >= 4800 { break }
}
print(String(output.prefix(4800)))
