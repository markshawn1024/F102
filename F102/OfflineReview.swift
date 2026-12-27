import Foundation

extension Suggestions {
    // Only previews. The offline adapter never constructs a URL request or reads
    // account metadata. It uses the same manual selection and adoption path.
    func previewLocally(_ plan: RequestPlan) async {
        guard LocalSettings.isolated, !running, !adopted else { return }
        running = true
        defer { running = false }
        for i in plan.inputs.indices where results[i] == nil {
            do {
                try await Task.sleep(for: .milliseconds(120))
                var rows: [Proposal] = []
                let text = plan.inputs[i]
                switch plan.purpose {
                case .planning:
                    rows = plan.targets.map { Proposal(text: "模拟核对 · 沿用当前顺序，逐项确认工时与地点。", reference: $0.id) }
                case .match:
                    rows = []
                case .drawing:
                    // An existing, synthetic trial frame illustrates adoption without a model.
                    let kind = plan.variant(i).kind
                    let url = Paths.base.appendingPathComponent(
                        "Images/frame-" + (i % 2 == 0 ? "03-01" : "06-01") + ".png")
                    guard let data = try? Data(contentsOf: url), data.count < 4_000_000 else {
                        throw Problem("此隔离库没有合成样张，请手动导入参考图。")
                    }
                    rows = [Proposal(text: "模拟样张", picture: data, pictureCredit: "隔离样张 · " + kind)]
                case .shots, .coverage:
                    rows = [Proposal(text: "模拟拆镜 · " + String(text.prefix(100)), size: "中景", motion: "固定")]
                case .notes:
                    rows = [Proposal(text: text, note: "模拟整理，请核对原文")]
                case .lighting:
                    rows = [Proposal(text: "模拟清单 · 核对主光、相机供电和同期声环境。")]
                case .check:
                    rows = [Proposal(text: "模拟检查 · 请核对集合点、到场时间和停车说明。")]
                case .mood:
                    rows = [Proposal(text: "模拟风格说明 · 日间以环境光为主，夜间保留屏幕和桌灯的亮度差。")]
                case .narrative, .writing:
                    rows = [Proposal(text: "模拟候选 · 以现场声开场，跟随人物完成一个动作，再切到环境细节。")]
                }
                if plan.targets.indices.contains(i) && plan.purpose != .planning {
                    for j in rows.indices { rows[j].target = plan.targets[i].id }
                }
                results[i] = rows
                failures[i] = nil
            } catch is CancellationError { return } catch { failures[i] = error.localizedDescription }
            completed = results.count + failures.count
        }
    }
}
