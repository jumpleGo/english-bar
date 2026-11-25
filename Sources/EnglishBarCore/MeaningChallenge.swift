import Foundation

public enum ItemText: String, Sendable, CaseIterable {
  case en, ru, example, tr, lit, exRu, traps, trapsRu
}
public enum DrillText: String, Sendable, CaseIterable {
  case prompt, options, answer, explain, full, ru, how
}
public enum SourceSelection: Sendable {
  case items(set: String, ids: [String], using: [ItemText])
  case grammar(ruleID: String, drillID: String, using: [DrillText])
}
public struct SourceError: LocalizedError {
  public let record: String, reason: String
  public var errorDescription: String? { "\(record): \(reason)" }
}

public struct SourceCopy: Sendable {
  public let selection: SourceSelection
  public let items: [Item]
  public let rule: GrammarRule?
  public let drill: Drill?

  private init(_ selection: SourceSelection, _ s: Store) throws {
    self.selection = selection
    switch selection {
    case let .items(key, ids, fields):
      guard s.profile.customSets[key] != nil else { throw error(key,"set is not registered") }
      guard !ids.isEmpty else { throw error(key,"empty selection") }
      var seen = Set<String>(), chosen: [Item] = []
      for id in ids {
        guard seen.insert(id).inserted else { throw error(id,"duplicate selection") }
        let i = try unique(s.items.filter { $0.id == id },id)
        guard i.topic == key else { throw error(id,"topic differs from set") }
        try texts(i,fields.map(\.rawValue),id); chosen.append(i)
      }
      items = chosen; rule = nil; drill = nil
    case let .grammar(rid, did, fields):
      let r = try unique(s.rules.filter { $0.id == rid },rid)
      try texts(r,["summary"],rid)
      let d = try unique(s.drills.filter { $0.id == did },did)
      guard d.ruleId == rid else { throw error(did,"ruleId differs from rule") }
      try texts(d,fields.map(\.rawValue),did)
      items = []; rule = r; drill = d
    }
  }
  fileprivate static func make(_ selection: SourceSelection, _ s: Store) throws -> Self {
    try Self(selection,s)
  }
  public func recheck(in store: Store) throws {
    let c = try capture(selection,in:store)
    for (a,b) in zip(items,c.items) { try unchanged(a,b,a.id) }
    try unchanged(rule,c.rule,rule?.id ?? "rule")
    try unchanged(drill,c.drill,drill?.id ?? "drill")
  }
}
public func capture(_ selection: SourceSelection, in store: Store) throws -> SourceCopy {
  try SourceCopy.make(selection,store)
}
private func error(_ id: String, _ why: String) -> SourceError { SourceError(record:id,reason:why) }
private func unique<T>(_ v: [T], _ id: String) throws -> T {
  guard v.count == 1 else { throw error(id,"found \(v.count), expected 1") }; return v[0]
}
// Побайтовая сверка.
private func encoded<T: Encodable>(_ v: T) throws -> Data {
  let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return try e.encode(v)
}
private func unchanged<T: Encodable>(_ a: T, _ b: T, _ id: String) throws {
  guard try encoded(a) == encoded(b) else { throw error(id,"record changed") }
}
private func texts<T: Encodable>(_ v: T, _ fields: [String], _ id: String) throws {
  let o = try JSONSerialization.jsonObject(with:encoded(v)) as! [String:Any]
  for f in fields {
    let a = (o[f] as? String).map { [$0] } ?? (o[f] as? [String]) ?? []
    guard !a.isEmpty, a.allSatisfy({ !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }) else {
      throw error(id,"empty used field \(f)")
    }
  }
}
