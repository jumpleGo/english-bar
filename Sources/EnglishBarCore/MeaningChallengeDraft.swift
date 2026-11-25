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

  public static func parse(_ response: String, source: SourceCopy, in store: Store) throws -> Self {
    // Лишняя запятая проверяется вне строк.
    var quoted = false, escaped = false, comma = false
    for byte in response.utf8 {
      if quoted {
        if escaped { escaped = false }
        else if byte == 92 { escaped = true }
        else if byte == 34 { quoted = false }
      } else if byte == 34 { quoted = true; comma = false }
      else if byte != 32 && byte != 9 && byte != 10 && byte != 13 {
        guard !(comma && (byte == 93 || byte == 125)) else {
          throw MeaningChallengeDraftError(reason: "invalid JSON object")
        }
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
