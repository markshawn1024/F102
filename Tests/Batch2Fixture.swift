import PDFKit
import XCTest

@testable import F102

enum Batch2Fixture {
    static func make() -> Book {
        let places = ["南山园区东门", "南山 A 栋 8F", "宝安仓库北门"].map { Resource(kind: "地点", name: $0) }
        let person = Resource(kind: "人物", name: "运营员小林")
        let camera = Resource(kind: "成员", name: "摄影甲")
        let project = Project(
            name: "数字人下班以后", fields: ["类型": "人物纪录片", "画幅": "16:9"],
            resources: places + [person, camera, Resource(kind: "设备", name: "A 机")])
        let owner = project.id
        var book = Book(version: 2)
        book.updateProject(project)
        let titles = ["上班的人流", "数字人开播", "查看直播数据", "最后一车发货", "核对当日订单", "空房间里的播报"]
        let narrative = [
            "八点半，门禁一声接一声响起。人流穿过园区东门，涌进办公楼。",
            "直播间的补光灯亮了。屏幕里，数字人开始介绍今天的第一件商品。",
            "小林对着后台看完曲线，把文案里的「立刻」删掉。屏幕里的声音没有停。",
            "傍晚，仓库卷帘门升起。最后一车货离开北门。",
            "小林逐笔核对订单，顺手关掉桌灯。",
            "直播间已经没人。数字人仍在播报，玻璃上只有空椅子的倒影。",
        ]
        var script = Draft(kind: .text, title: "下班以后 · 拍摄脚本", project: project.name)
        script.state.owner = owner
        script.items = titles.indices.map { Item(text: narrative[$0], detail: Details(heading: titles[$0])) }
        script.state.emoji = "✍️"
        book.add(script)
        var plan = book.production(owner)
        plan.sets = ["园区门口", "直播间", "运营工位", "装卸区"].map { Resource(kind: "剧情场景", name: $0) }
        var board = Draft(kind: .shots, title: "数字人下班以后", project: project.name)
        board.state.owner = owner
        board.state.emoji = "🎬"
        let scenes = [0, 1, 2, 2, 2, 3, 4, 5]
        let sites = [0, 1, 1, 2, 1, 1]
        for i in titles.indices {
            let location = places[sites[i]]
            var scene = SequenceScene(
                name: titles[i], place: location.name, interior: [0, 3].contains(i) ? "外景" : "内景",
                period: i >= 4 ? "夜" : "日", info: titles[i], location: location.id)
            scene.setID = plan.sets[[0, 1, 2, 3, 2, 1][i]].id
            if [2, 4].contains(i) { scene.people = [person.id] }
            scene.breakdown = [
                "故事日": "1", "道具": [2, 4].contains(i) ? "工作电脑" : "",
                "预计拍摄分钟": String([30, 45, 60, 45, 50, 25][i]),
            ]
            board.state.scenes.append(scene)
        }
        let text = ["上班的人流", "数字人开播", "小林查看直播数据", "屏幕上的实时曲线", "手部改词补镜", "最后一车发货", "核对当日订单", "空房间里的播报"]
        for (i, scene) in scenes.enumerated() {
            let origin = Origin(draft: script.id, blocks: [script.items[scene].id], quote: narrative[scene])
            board.items.append(
                Item(
                    text: text[i], size: ["大全景", "中景", "中近景", "近景", "特写", "全景", "中景", "全景"][i], motion: "固定",
                    detail: Details(origin: origin, scene: board.state.scenes[scene].id)))
        }
        board.state.focus = board.items[2].id
        book.add(board)
        plan.boards = [board.id]
        var setup = Setup(name: "Setup A")
        var key = Element.make("柔光灯", at: CGPoint(x: -118, y: -95))
        key.rotation = 38
        setup.drawing.elements = [
            Element.make("相机", at: CGPoint(x: -150, y: 36)), key,
            Element.make("人物", at: CGPoint(x: 20, y: 36)), Element.make("桌", at: CGPoint(x: 90, y: 24)),
            Element.make("走位", at: CGPoint(x: 20, y: 98)),
        ]
        setup.history = [CanvasData(elements: [setup.drawing.elements[0]])]
        for n in 0...1 {
            var day = Draft(
                kind: .plan, title: n == 0 ? "DAY 01" : "DAY 02", project: project.name,
                date: n == 0 ? "2027-01-12" : "2027-01-13")
            day.state.owner = owner
            day.state.startTime = n == 0 ? "08:30" : "16:30"
            if n == 0 { day.state.setups = [setup] }
            day.state.strips = []
            let entries: [([Int], Int)] =
                n == 0 ? [([0], 30), ([1], 45), ([2, 3], 40)] : [([5], 45), ([], 60), ([6], 50), ([7], 25)]
            for (indices, minutes) in entries {
                let scene = indices.first.map { board.state.scenes[scenes[$0]] }
                let strip = Strip(
                    title: scene?.info ?? "转场至南山", scene: scene?.id, estimate: indices.count > 1 ? minutes : nil
                )
                day.state.strips?.append(strip)
                if indices.isEmpty {
                    day.items.append(
                        Item(
                            text: strip.title, place: "仓库至南山",
                            detail: Details(stripID: strip.id, minutes: minutes)))
                }
                for j in indices {
                    let shot = board.items[j]
                    var row = Item(
                        place: scene?.place ?? "", source: shot.id,
                        detail: Details(
                            location: scene?.location, snapshot: book.shotName(shot.id),
                            personnel: scene?.people ?? [], photographers: [camera.id], camera: "A 机",
                            stripID: strip.id, minutes: indices.count > 1 ? nil : minutes))
                    if indices.count > 1 {
                        row.info.setup = setup.id
                        plan.focus = strip.id
                    }
                    day.items.append(row)
                }
            }
            day.state.focus = n == 0 ? day.items[2].id : day.items.first?.id
            plan.dayOrder.append(day.id)
            book.drafts.append(day)
        }
        let shot = board.items[4]
        let waiting = Strip(title: shot.text, scene: shot.info.scene)
        plan.strips = [waiting]
        plan.pending = [
            Item(
                place: places[1].name, source: shot.id,
                detail: Details(
                    location: places[1].id, snapshot: book.shotName(shot.id), stripID: waiting.id, minutes: 20))
        ]
        book.setProduction(plan)
        for day in plan.dayOrder { try! book.calculateDay(day) }
        book.navigate(.production, scope: owner.uuidString)
        return book
    }
    static func notices(_ book: inout Book) {
        for i in book.drafts.indices where book.drafts[i].kind == .plan {
            let base = book.noticeBase(book.drafts[i])
            book.drafts[i].generate(base)
            book.drafts[i].editableNotice.confirmed = true
            if book.drafts[i].label == "DAY 02" {
                let v1 = book.drafts[i].editableNotice
                book.drafts[i].fork(v1)
                book.drafts[i].editableNotice.fields["停车"] = "北门访客车位"
                book.drafts[i].editableNotice.fields["各岗位与个人到场时间"] = "摄影甲 16:00"
                book.drafts[i].editableNotice.content.lines[0].place = "北门装卸平台"
            }
            book.drafts[i].state.secondary = false
        }
    }
}
