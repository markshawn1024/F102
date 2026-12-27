import Foundation

extension Book {
    // An independent copy includes pending work and frozen notice bases. IDs in
    // editable prose are not identifiers and must never be rewritten.
    mutating func duplicateProject(_ original: Project) throws {
        var p = original
        var production = production(p.id)
        var members = drafts.filter { $0.owner == original.id }
        var map: [UUID: UUID] = [:]
        func newID(_ old: UUID) -> UUID {
            if let mapped = map[old] { return mapped }
            let id = UUID()
            map[old] = id
            return id
        }
        func links(_ ids: [UUID]) -> [UUID] { ids.compactMap { map[$0] } }
        func canvas(_ c: CanvasData) -> CanvasData {
            var updated = c
            for i in c.elements.indices {
                updated.elements[i].id = newID(c.elements[i].id)
                updated.elements[i].reference = c.elements[i].reference.flatMap { map[$0] }
            }
            return updated
        }
        func setup(_ s: Setup) -> Setup {
            Setup(id: newID(s.id), name: s.name, drawing: canvas(s.drawing), history: s.history.map(canvas))
        }
        func strip(_ old: Strip) -> Strip {
            var s = old
            s.id = newID(old.id)
            s.scene = old.scene.flatMap { map[$0] }
            return s
        }
        func snapshot(_ old: NoticeBase) -> NoticeBase {
            var copy = old
            for i in old.lines.indices { copy.lines[i].id = newID(old.lines[i].id) }
            return copy
        }
        func copyItem(_ item: Item) -> Item {
            var r = item
            r.id = newID(r.id)
            if let source = r.source, map[source] == nil { r.text = event(item) }
            r.source = r.source.flatMap { map[$0] }
            guard var info = item.detail else { return r }
            info.scene = info.scene.flatMap { map[$0] }
            info.setup = info.setup.map(newID)
            info.stripID = info.stripID.map(newID)
            info.location = info.location.flatMap { map[$0] }
            info.photographers = links(info.photographers)
            info.personnel = links(info.personnel)
            info.references = links(info.references)
            info.accepted = false
            info.overlapKeys = nil
            if let o = info.origin {
                info.origin = Origin(draft: newID(o.draft), blocks: o.blocks.map(newID), quote: o.quote)
            }
            r.detail = info
            return r
        }
        p.id = newID(p.id)
        p.archived = false
        p.name += " 副本"
        for i in p.resources.indices { p.resources[i].id = newID(p.resources[i].id) }
        for i in production.sets.indices { production.sets[i].id = newID(production.sets[i].id) }
        for d in members {
            _ = newID(d.id)
            for r in d.items { _ = newID(r.id) }
            for s in d.state.scenes { _ = newID(s.id) }
            for look in d.state.references { _ = newID(look.id) }
        }
        for i in members.indices {
            var d = members[i]
            d.id = newID(d.id)
            d.project = p.name
            d.state.owner = p.id
            d.state.focus = d.state.focus.flatMap { map[$0] }
            d.state.boardFilter = nil
            for j in d.state.references.indices {
                let old = d.state.references[j].id
                d.state.references[j].id = newID(old)
            }
            d.state.mood = canvas(d.state.mood)
            for j in d.state.scenes.indices {
                var s = d.state.scenes[j]
                s.id = newID(s.id)
                s.setID = s.setID.flatMap { map[$0] }
                s.people = links(s.people)
                s.equipment = s.equipment.map(links)
                s.location = s.location.flatMap { map[$0] }
                s.references = links(s.references)
                d.state.scenes[j] = s
            }
            d.items = d.items.map(copyItem)
            d.state.strips = d.state.strips?.map(strip)
            d.state.setups = d.state.setups.map(setup)
            d.state.notices = d.state.notices.map { n in
                var v = n
                v.id = newID(n.id)
                v.base = n.base.map(snapshot)
                v.content = snapshot(n.content)
                v.ignored = n.ignored.map { value in
                    guard let id = UUID(uuidString: String(value.suffix(36))) else { return value }
                    return String(value.dropLast(36)) + newID(id).uuidString
                }
                return v
            }
            d.state.noticeID = d.state.noticeID.map(newID)
            members[i] = d
        }
        p.references = links(p.references)
        production.owner = p.id
        production.id = p.id
        production.dayOrder = links(production.dayOrder)
        production.boards = production.boards.map(links)
        production.pending = production.pending.map(copyItem)
        production.setups = production.setups.map(setup)
        production.strips = production.strips.map(strip)
        production.focus = production.focus.flatMap { map[$0] }
        production.filters = nil
        production.query = ""
        production.breakdownFilter = nil
        prefs.projects.append(p)
        drafts += members
        setProduction(production)
        navigate(.production, scope: p.id.uuidString)
    }

    mutating func dissolveProduction(_ project: Project) {
        var target = production(nil)
        let source = production(project.id)
        target.dayOrder = days(nil).map(\.id) + days(project.id).map(\.id)
        target.localResources = (target.localResources ?? []) + project.resources
        target.pending += source.pending
        target.setups += source.setups
        target.sets += source.sets
        target.strips += source.strips
        target.boards = nil
        target.breakdownFilter = nil
        productions?.removeAll { $0.owner == project.id }
        setProduction(target)
    }

    mutating func forgetDraft(_ d: Draft) {
        guard d.kind == .plan || d.kind == .shots else { return }
        var p = production(d.owner)
        if d.kind == .plan {
            p.dayOrder.removeAll { $0 == d.id }
            if d.items.contains(where: { $0.stripID == p.focus }) { p.focus = nil }
        } else {
            let scenes = Set(d.state.scenes.map(\.id))
            p.boards?.removeAll { $0 == d.id }
            p.breakdownFilter = nil
            func detached(_ strip: Strip) -> Strip {
                var result = strip
                if let scene = strip.scene, scenes.contains(scene) {
                    result.scene = nil
                    if strip.title.isEmpty { result.title = d.sceneNumber(scene) + " · 原场次已移除" }
                }
                return result
            }
            p.strips = p.strips.map(detached)
            for i in drafts.indices where drafts[i].owner == d.owner && drafts[i].kind == .plan {
                drafts[i].state.strips = drafts[i].state.strips?.map(detached)
            }
        }
        setProduction(p)
    }
}
