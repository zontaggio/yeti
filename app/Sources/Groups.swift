import AppKit

/// Tabs kept together under a name and a color. A group lives as long as one of its tabs does.
final class Group {
  let id: UUID
  var name: String, hue: Int, open: Bool
  weak var agent: Agent?  // the AI agent working in it, while there is one
  init(_ name: String, hue: Int, open: Bool = true, id: UUID = UUID()) { self.name = name; self.hue = hue; self.open = open; self.id = id }
  convenience init(saved s: SavedGroup) { self.init(s.name, hue: s.hue, open: s.open, id: s.id) }
  var saved: SavedGroup { SavedGroup(id: id, name: name, hue: hue, open: open) }

  static let hues: [(name: String, light: Int, dark: Int)] = [
    ("Gray", 0x7A828C, 0x9AA3AE), ("Blue", 0x2F6FED, 0x6EA2FF), ("Teal", 0x0E8F96, 0x5CD9DF), ("Green", 0x2E9550, 0x6BD68B),
    ("Yellow", 0xC28A00, 0xF2C94C), ("Orange", 0xD9641E, 0xFF9A5C), ("Pink", 0xD43C7F, 0xFF83B4), ("Purple", 0x7B52DB, 0xB195FF)]
  var color: NSColor { Self.color(hue) }
  static func color(_ i: Int) -> NSColor { let h = hues[((i % hues.count) + hues.count) % hues.count]; return Look.dyn(h.light, h.dark) }
  static func dot(_ i: Int) -> NSImage { NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in color(i).setFill(); NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill(); return true } }
}

extension Browser {
  /// In sidebar order. Nothing else keeps the list.
  var groups: [Group] { tabs.compactMap(\.group).reduce(into: []) { l, g in if !l.contains(where: { $0 === g }) { l.append(g) } } }
  func members(_ g: Group) -> [Tab] { tabs.filter { $0.group === g } }
  /// Shown in the sidebar: a closed group shows only the tab in use.
  func shown(_ t: Tab) -> Bool { !t.stashed && (t.group?.open != false || t === current) }

  /// Pins first, then loose tabs and groups in order, with each group's tabs side by side.
  func ordered(_ l: [Tab]) -> [Tab] {
    var out = l.filter(\.pinned), done = Set<UUID>()
    out.forEach { $0.group = nil }
    for t in l where !t.pinned {
      guard let g = t.group else { out.append(t); continue }
      if done.insert(g.id).inserted { out += l.filter { $0.group === g && !$0.pinned } }
    }
    return out
  }

  @discardableResult
  func group(_ l: [Tab], name: String? = nil) -> Group {
    let used = Set(groups.map(\.hue)), hue = (1..<Group.hues.count).first { !used.contains($0) } ?? Int.random(in: 1..<Group.hues.count)
    let g = Group(name ?? "New group", hue: hue)
    for t in l { t.home = nil; t.group = g }
    changed(); return g
  }
  func join(_ t: Tab, _ g: Group?) {
    t.home = nil
    if let g { // to the end of the group
      t.group = nil; tabs.removeAll { $0 === t }
      tabs.insert(t, at: (tabs.lastIndex { $0.group === g } ?? tabs.count - 1) + 1); t.group = g
    } else if let old = t.group { // just below the group it leaves
      t.group = nil; tabs.removeAll { $0 === t }
      tabs.insert(t, at: (tabs.lastIndex { $0.group === old } ?? tabs.count - 1) + 1)
    }
    g?.agent?.lend(t); changed()
  }
  func toggle(_ g: Group) { g.open.toggle(); changed() }
  func ungroup(_ g: Group) { members(g).forEach { $0.group = nil }; changed() }
  func close(_ g: Group) {
    let l = members(g), out = tabs.filter { $0.group !== g && !$0.stashed && ($0.awake || !$0.pinned) }.max { $0.seen < $1.seen }
    for t in l where t !== current { close(t) }
    if let c = current, l.contains(where: { $0 === c }) { close(c, thenShow: out) }
    sidebar.say(l.count == 1 ? "Closed 1 tab" : "Closed \(l.count) tabs")
  }
  func putOnIce(_ g: Group) { let l = members(g).filter { !$0.stashed }; (l.filter { $0 !== current } + l.filter { $0 === current }).forEach(stash) }
  func move(_ g: Group, onto o: Tab, below: Bool) {
    let l = members(g); guard o.group !== g, !o.stashed else { return }
    tabs.removeAll { $0.group === g }
    let block = o.group.map { h in tabs.indices.filter { tabs[$0].group === h } } ?? [tabs.firstIndex { $0 === o }!]
    let i = o.pinned ? tabs.filter(\.pinned).count : below ? block.last! + 1 : block.first!
    tabs.insert(contentsOf: l, at: i); sidebar.refresh()
  }
  /// Two or more loose tabs of one site become a group.
  @objc func groupBySite() {
    let loose = tabs.filter { !$0.pinned && !$0.stashed && $0.group == nil && !$0.host.isEmpty }
    let sites = Dictionary(grouping: loose, by: \.host).filter { $0.value.count > 1 }
    if sites.isEmpty { return sidebar.say("No two tabs share a site") }
    for (host, l) in sites.sorted(by: { $0.key < $1.key }) { group(l, name: Links.short(host)) }
  }
  @objc func groupCurrent() {
    guard let c = current, !c.pinned else { return }
    let g = group([c]); if sidebar.window != nil { sidebar.rename(g) }
  }
  @objc func ungroupCurrent() { if let c = current, c.group != nil { join(c, nil) } }

  func menu(for g: Group) -> NSMenu {
    let m = NSMenu(), paint = NSMenu(), n = members(g).filter { !$0.stashed }.count
    func add(_ s: String, _ f: @escaping () -> Void) { m.addItem(ActionItem(s, f)) }
    if let a = g.agent {
      add("Stop \(a.name)") { Agents.shared.stop(a) }
      let did = NSMenu(), i = NSMenuItem(title: "What it did", action: nil, keyEquivalent: ""); i.submenu = did; m.addItem(i); m.addItem(.separator())
      for x in a.log.suffix(20).reversed() { did.addItem(withTitle: "\(x.at.formatted(date: .omitted, time: .shortened))  \(x.what.prefix(90))", action: nil, keyEquivalent: "") }
    }
    add("New tab in group") { self.addTab(to: g) }
    add("Rename…") { self.sidebar.rename(g) }
    for (i, h) in Group.hues.enumerated() { let x = ActionItem(h.name) { g.hue = i; self.changed() }; x.image = Group.dot(i); x.state = g.hue == i ? .on : .off; paint.addItem(x) }
    let c = NSMenuItem(title: "Color", action: nil, keyEquivalent: ""); c.submenu = paint; m.addItem(c)
    m.addItem(.separator()); add("Put group on ice") { self.putOnIce(g) }; add("Ungroup") { self.ungroup(g) }
    m.addItem(.separator()); add(n == 1 ? "Close 1 tab" : "Close \(n) tabs") { self.close(g) }
    return m
  }
  func groupItems(for t: Tab) -> [NSMenuItem] {
    let into = NSMenu(), i = NSMenuItem(title: "Group", action: nil, keyEquivalent: "")
    into.addItem(ActionItem("New group") { let g = self.group([t]); self.sidebar.rename(g) })
    let l = groups.filter { $0 !== t.group }; if !l.isEmpty { into.addItem(.separator()) }
    for g in l { let x = ActionItem(g.name) { self.join(t, g) }; x.image = Group.dot(g.hue); into.addItem(x) }
    if t.group != nil { into.addItem(.separator()); into.addItem(ActionItem("Remove from group") { self.join(t, nil) }) }
    i.submenu = into; return [i]
  }
}
