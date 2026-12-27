import SwiftUI

enum ProductionView: String, Codable, CaseIterable {
    case scenes = "顺场表"
    case sets = "分景表"
    case strips = "排期板"
}

// The order and execution fields belong to the items. Strip metadata never owns
// another copy of them. A one-row legacy strip has an implicit ID equal to its row.
struct Strip: Codable, Identifiable, Equatable {
    var id = UUID(), title = ""
    var scene: UUID?, estimate: Int?
    var priority = ""
}

struct ProductionPlan: Codable, Identifiable, Equatable {
    var id = UUID(), owner: UUID?, boards: [UUID]?
    var dayOrder: [UUID] = [], sets: [Resource] = []
    var pending: [Item] = [], setups: [Setup] = [], strips: [Strip] = []
    var view: ProductionView = .strips
    var focus: UUID?, query = ""
    var filters: [String: String]?
    var localResources: [Resource]?
    var breakdownFilter: BreakdownFilter?
}

extension Item {
    var stripID: UUID { info.stripID ?? id }
}

extension Book {
    func resources(_ owner: UUID?) -> [Resource] {
        if owner == nil { return production(nil).localResources ?? [] }
        return project(owner)?.resources ?? []
    }
    func production(_ owner: UUID?) -> ProductionPlan {
        productions?.first { $0.owner == owner }
            ?? ProductionPlan(
                id: owner ?? UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)), owner: owner)
    }
    mutating func setProduction(_ p: ProductionPlan) {
        if let i = productions?.firstIndex(where: { $0.owner == p.owner }) {
            productions?[i] = p
        } else {
            if productions == nil { productions = [] }
            productions?.append(p)
        }
    }
    func days(_ owner: UUID?) -> [Draft] {
        let list = group(.plan, owner)
        var lookup = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ordered = production(owner).dayOrder.compactMap { lookup.removeValue(forKey: $0) }
        return ordered + list.filter { lookup[$0.id] != nil }
    }
    func boards(_ owner: UUID?) -> [Draft] {
        let list = group(.shots, owner)
        guard let ids = production(owner).boards else { return list.count <= 1 ? list : [] }
        return list.filter { ids.contains($0.id) }
    }
    mutating func registerDay(_ day: Draft) {
        guard day.kind == .plan else { return }
        var p = production(day.owner)
        p.dayOrder = days(day.owner).filter { $0.id != day.id }.map(\.id) + [day.id]
        setProduction(p)
    }
}

extension Studio {
    @discardableResult func perform(_ edit: (inout Book) throws -> Void) -> Bool {
        guard !locked, !loading else { return false }
        var next = book
        do {
            try edit(&next)
            guard next != book else { return true }
            checkpoint()
            book = next
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
    func openProduction(_ owner: UUID?, view: ProductionView = .strips, focus: UUID? = nil) {
        if let i = book.current { trail.append((book.drafts[i].id, book.drafts[i].state.focus)) }
        var p = book.production(owner)
        p.view = view
        if let focus {
            if view == .scenes {
                var filter = BreakdownFilter()
                filter.sceneFocus = focus
                p.breakdownFilter = filter
            } else {
                p.focus = focus
                p.query = ""
                p.filters = nil
            }
        }
        book.setProduction(p)
        book.navigate(.production, scope: owner?.uuidString ?? "-")
    }
    func goBack() {
        if let (d, i) = trail.popLast() {
            if let scope = productionReturns.removeValue(forKey: d) {
                book.navigate(.production, scope: scope)
            } else {
                jump(d, i, remember: false)
            }
        }
    }
}
