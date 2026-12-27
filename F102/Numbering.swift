import Foundation

extension Draft {
    func sceneNumber(_ scene: SequenceScene) -> String { sceneNumber(scene.id) }

    private func supplement(_ previous: String?, reserved: Set<String>, prefix: String = "") -> String {
        // Repeated inserts after 02A use 02B, 02C … 02Z, 02AA, independently of display sort.
        var stem = previous ?? (prefix + "00")
        if let firstLetter = stem.lastIndex(where: { !$0.isASCII || !$0.isUppercase }),
            stem[firstLetter].isNumber
        {
            stem = String(stem[...firstLetter])
        }
        var i = 0
        while true {
            i += 1
            var n = i
            var suffix = ""
            while n > 0 {
                n -= 1
                suffix = String(UnicodeScalar(65 + n % 26)!) + suffix
                n /= 26
            }
            if !reserved.contains(stem + suffix) { return stem + suffix }
        }
    }

    mutating func setNumberLock(_ value: Bool) {
        guard (state.numberLocked == true) != value else { return }
        if value {
            let numbers = ShotLabels(self)
            var issued = Set(state.issuedNumbers ?? [])
            for i in state.scenes.indices {
                let code = sceneNumber(state.scenes[i])
                state.scenes[i].number = code
                issued.insert(code)
            }
            for i in items.indices {
                let code = numbers[items[i].id]
                items[i].info.frozenNumber = code
                items[i].info.releasedNumber = nil
                issued.insert(code)
            }
            state.issuedNumbers = issued.sorted()
        } else {
            // Leave every issued number in place as a manual value until deliberately edited.
            for i in items.indices {
                guard let code = items[i].info.frozenNumber else { continue }
                let scene = sceneNumber(items[i].info.scene)
                let prefix = scene.isEmpty ? "" : scene + "-"
                let sameScene = !prefix.isEmpty && code.hasPrefix(prefix)
                items[i].info.number = sameScene ? String(code.dropFirst(prefix.count)) : code
                // The original prefix may belong to a different scene after a locked move.
                items[i].info.releasedNumber = sameScene ? nil : code
                items[i].info.frozenNumber = nil
            }
        }
        state.numberLocked = value
    }
    mutating func issueNewNumbers(previous: Draft) {
        guard state.numberLocked == true else { return }
        if previous.state.numberLocked != true {
            if items.contains(where: { $0.info.frozenNumber == nil }) {
                state.numberLocked = false
                setNumberLock(true)
            }
            return
        }
        let scenes = Dictionary(
            uniqueKeysWithValues: previous.state.scenes.map { ($0.id, previous.sceneNumber($0)) })
        let known = Dictionary(uniqueKeysWithValues: previous.items.map { ($0.id, $0.info.frozenNumber) })
        var issued = Set(previous.state.issuedNumbers ?? [])
        issued.formUnion(scenes.values)
        issued.formUnion(known.values.compactMap { $0 })
        for i in state.scenes.indices {
            let code =
                scenes[state.scenes[i].id]
                ?? supplement(i > 0 ? state.scenes[i - 1].number : nil, reserved: issued)
            state.scenes[i].number = code
            issued.insert(code)
        }
        var last = [UUID?: String]()
        for i in items.indices {
            let scene = items[i].info.scene
            let prefix = scene.map { sceneNumber($0) + "-" } ?? ""
            let code = known[items[i].id] ?? nil
            let anchor = last[scene].flatMap { $0.hasPrefix(prefix) ? $0 : nil }
            let slot = code ?? supplement(anchor, reserved: issued, prefix: prefix)
            items[i].info.frozenNumber = slot
            issued.insert(slot)
            last[scene] = slot
        }
        state.issuedNumbers = issued.sorted()
    }
    @discardableResult mutating func insertScene(after: UUID?) -> UUID {
        let prior = self
        let i =
            state.scenes.firstIndex { $0.id == after }.map { $0 + 1 } ?? (after == nil ? 0 : state.scenes.count)
        let scene = SequenceScene()
        state.scenes.insert(scene, at: i)
        issueNewNumbers(previous: prior)
        return scene.id
    }
}
