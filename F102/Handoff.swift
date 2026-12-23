import SwiftUI

struct Handoff: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var lib: Library
    @State var target = Target.final
    @State var scope = Scope.reel
    @State var exclude = false
    @State var message = ""
    @State var job: Task<Void, Never>?
    @State var output: URL?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("交给剪辑师").font(.title2.bold())
            Picker("目标", selection: $target) {
                ForEach(Target.allCases, id: \.self) { t in Text(t.rawValue).tag(t) }
            }.pickerStyle(.segmented)
            Text(target.version).font(.caption).foregroundStyle(.secondary)
            Picker("范围", selection: $scope) {
                ForEach(Scope.allCases, id: \.self) { s in Text(s.rawValue).tag(s) }
            }
            Text("拖出文件只传整条原片。保留入点和出点请输出精选时间线。").foregroundStyle(.secondary)
            Toggle("排除检查不通过的文件，并记录原因", isOn: $exclude)
            ScrollView { Text(message).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                .frame(height: 98)
            HStack {
                Button("关闭") { dismiss() }.disabled(job != nil)
                Spacer()
                if let output { Button("在 Finder 查看") { NSWorkspace.shared.open(output) } }
                if let job {
                    Button("取消检查") { job.cancel() }
                } else {
                    Button("选择交接位置…") { export() }.buttonStyle(.borderedProminent)
                }
            }
        }.padding(24).frame(width: 530).interactiveDismissDisabled(job != nil)
    }
    func export() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = Delivery(lib, target, scope)
        let skip = exclude
        message = "正在核对原片、帧边界与音轨…"
        output = nil
        job = Task {
            defer { job = nil }
            do {
                try lib.safeDestination(url)
                let checked = try await snapshot.checked(exclude: skip)
                try Task.checkCancellation()
                let folder = try checked.write(url)
                output = folder
                message =
                    "已交接 \(checked.files.count) 个文件、\(checked.choices.count) 个范围。排除 \(checked.excluded.count) 项。\n"
                    + folder.path
            } catch is CancellationError { message = "已取消" } catch { message = error.localizedDescription }
        }
    }
}
