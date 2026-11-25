import Foundation

public struct MeaningChallengeDraftError: LocalizedError {
  public let reason: String
  public var errorDescription: String? { reason }
}

/// Структурно проверенный, но неподтверждённый черновик; образцы закрыты для ученика.
public struct MeaningChallengeDraft: Sendable {
  public enum Status: Sendable { case unapproved }
  public var status: Status { .unapproved }
  public let source: SourceCopy
  public let version: Int
  public let topic, construction, circumstances, misunderstanding: String
  public let conditions, samples: [String]

  private struct Form: Decodable {
    let version: Int
    let topic, construction, circumstances, misunderstanding: String
    let conditions, samples: [String]
  }
  private init(_ form: Form, _ source: SourceCopy) {
    self.source = source
    version = form.version; topic = form.topic; construction = form.construction
    circumstances = form.circumstances; misunderstanding = form.misunderstanding
    conditions = form.conditions; samples = form.samples
  }

  // Целочисленность проверяется по цифрам и степени, без округления.
  private static func integerToken(_ token: String) -> Bool {
    guard let first = token.utf8.first, first == 45 || (48...57).contains(first) else { return true }
    let parts = token.lowercased().split(separator: "e", omittingEmptySubsequences: false)
    guard parts.count <= 2, let exponent = Int(parts.count == 2 ? String(parts[1]) : "0") else { return false }
    let mantissa = parts[0].split(separator: ".", omittingEmptySubsequences: false)
    let decimals = mantissa.count == 2 ? mantissa[1].count : 0
    if exponent >= decimals { return true }
    let digits = parts[0].filter { $0 != "." && $0 != "-" }
    if exponent < -digits.count { return digits.allSatisfy { $0 == "0" } }
    let tail = digits.suffix(decimals - exponent)
    return tail.count == decimals - exponent && tail.allSatisfy { $0 == "0" }
  }

  public static func parse(_ response: String, source: SourceCopy, in store: Store) throws -> Self {
    // Лишняя запятая проверяется вне строк.
    var quoted = false, escaped = false, comma = false
    let bytes = Array(response.utf8)
    var names = [Set<String>](), start = 0
    func skipSpace(_ offset: Int) -> Int {
      var i = offset
      while i < bytes.count && [9, 10, 13, 32].contains(bytes[i]) { i += 1 }
      return i
    }
    for (index, byte) in bytes.enumerated() {
      if quoted {
        if escaped { escaped = false }
        else if byte == 92 { escaped = true }
        else if byte == 34 {
          quoted = false
          let colon = skipSpace(index + 1)
          if colon < bytes.count && bytes[colon] == 58 && !names.isEmpty {
            guard let key = try? JSONSerialization.jsonObject(with: Data(bytes[start...index]),
              options: .fragmentsAllowed) as? String else {
              throw MeaningChallengeDraftError(reason: "invalid JSON object")
            }
            guard names[names.count - 1].insert(key).inserted else {
              throw MeaningChallengeDraftError(reason: "duplicate field: " + key)
            }
            if key == "version" {
              let begin = skipSpace(colon + 1)
              var end = begin
              while end < bytes.count && ![9, 10, 13, 32, 44, 93, 125].contains(bytes[end]) { end += 1 }
              guard integerToken(String(decoding: bytes[begin..<end], as: UTF8.self)) else {
                throw MeaningChallengeDraftError(reason: "invalid field type")
              }
            }
          }
        }
      } else if byte == 34 { quoted = true; comma = false; start = index }
      else if byte != 32 && byte != 9 && byte != 10 && byte != 13 {
        guard !(comma && (byte == 93 || byte == 125)) else {
          throw MeaningChallengeDraftError(reason: "invalid JSON object")
        }
        if byte == 123 { names.append([]) }
        else if byte == 125 && !names.isEmpty { names.removeLast() }
        comma = byte == 44
      }
    }
    let data = Data(response.utf8)
    let object: [String: Any]
    do {
      guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw MeaningChallengeDraftError(reason: "expected JSON object")
      }
      object = value
    } catch { throw MeaningChallengeDraftError(reason: "invalid JSON object") }
    let fields: Set<String> = ["version", "topic", "construction", "circumstances",
      "conditions", "misunderstanding", "samples"]
    let keys = Set(object.keys)
    guard keys.subtracting(fields).isEmpty else {
      throw MeaningChallengeDraftError(reason: "unknown field: " + keys.subtracting(fields).sorted().joined(separator: ","))
    }
    guard fields.subtracting(keys).isEmpty else {
      throw MeaningChallengeDraftError(reason: "missing field: " + fields.subtracting(keys).sorted().joined(separator: ","))
    }
    let form: Form
    do { form = try JSONDecoder().decode(Form.self, from: data) }
    catch { throw MeaningChallengeDraftError(reason: "invalid field type") }
    guard form.version == 1 else { throw MeaningChallengeDraftError(reason: "unsupported version") }
    guard form.conditions.count == 2 else { throw MeaningChallengeDraftError(reason: "expected exactly 2 conditions") }
    guard form.samples.count == 3 else { throw MeaningChallengeDraftError(reason: "expected exactly 3 samples") }
    for text in [form.topic, form.construction, form.circumstances, form.misunderstanding] + form.conditions + form.samples {
      guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw MeaningChallengeDraftError(reason: "blank text")
      }
    }
    try source.recheck(in: store)
    return Self(form, source)
  }
}
