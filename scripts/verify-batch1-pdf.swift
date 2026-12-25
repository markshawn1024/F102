import Foundation
import PDFKit

let base = URL(fileURLWithPath: CommandLine.arguments[1])
var count = 0
var pages = 0
var versions = 0
func expect(_ ok: Bool, _ msg: String) {
    if !ok {
        print("校验中止", msg)
        exit(1)
    }
}
for sub in ["样张", "验收证据"] {
    let folder = base.appendingPathComponent(sub)
    for file
        in (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)!.allObjects as! [URL])
        .sorted(by: { $0.path < $1.path }) where file.pathExtension == "pdf"
    {
        let doc = PDFDocument(url: file)!
        let name = file.lastPathComponent
        let text = (doc.string ?? "").filter { !$0.isWhitespace }
        expect(doc.pageCount > 0 && !text.isEmpty && !text.contains("隔离实测"), name)
        for k in 0..<doc.pageCount {
            let r = doc.page(at: k)!.bounds(for: .mediaBox)
            expect(abs(r.width - 595) < 2 && abs(r.height - 842) < 2, name + " A4")
            pages += 1
        }
        if name.contains("V1") || name.contains("V2") {
            versions += 1
            let first = name.contains("V1")
            expect(
                text.contains(first ? "V1" : "V2") && text.contains(first ? "09:30" : "10:00")
                    && !text.contains(first ? "10:00" : "09:30"), name + " version")
            for word in ["东门停车场", "模拟制片甲", "布光08:30", "被摄者09:00"] {
                expect(text.contains(word), name + " field")
            }
            var last = text.startIndex
            for id in ["03-03", "03-05", "03-04", "03-02", "03-01"] {
                let range = text.range(of: id, range: last..<text.endIndex)
                expect(range != nil, name + " order")
                last = range!.upperBound
            }
        }
        if name.contains("窄列") { expect(text.contains("最后一行") && doc.pageCount > 1, name) }
        print(
            "通过", sub, file.deletingLastPathComponent().lastPathComponent == "分页回归" ? "分页回归" : "", name,
            doc.pageCount, "页")
        count += 1
    }
}
expect(count > 0, "没有可供检查的 PDF")
print(count, "份", pages, "页 A4，均有可提取文字，未见测试内部备注。")
if versions > 0 { print(versions, "份通告的版本、时段、顺序和手填字段符合预期。") }
