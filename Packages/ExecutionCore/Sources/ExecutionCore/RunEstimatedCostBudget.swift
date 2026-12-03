import Foundation

/// 配置金额与计算结果有不同的精度边界；不借用Double或显示舍入值验证事实。
public enum ExactCostAmount {
    private struct Components: Equatable { let digits: String; let exponent: Int }
    private static func components(_ text: String) -> Components? {
        guard !text.isEmpty, text.utf8.count <= 384 else { return nil }
        let scientific = text.lowercased().split(separator: "e", omittingEmptySubsequences: false)
        guard (1...2).contains(scientific.count) else { return nil }
        var exponent = 0
        if scientific.count == 2 {
            var tail = scientific[1]
            if tail.first == "+" || tail.first == "-" { tail = tail.dropFirst() }
            guard (1...3).contains(tail.utf8.count), tail.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = Int(scientific[1]), (-256...256).contains(value) else { return nil }
            exponent = value
        }
        let parts = scientific[0].split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        var digits = parts.joined()
        guard digits.utf8.count <= 256 else { return nil }
        if parts.count == 2 { exponent -= parts[1].utf8.count }
        digits = String(digits.drop(while: { $0 == "0" }))
        if digits.isEmpty { return .init(digits: "0", exponent: 0) }
        while digits.last == "0" { digits.removeLast(); exponent += 1 }
        guard digits.utf8.count <= 38, (-256...256).contains(exponent) else { return nil }
        return .init(digits: digits, exponent: exponent)
    }
    public static func computed(_ text: String) -> Decimal? {
        guard let expected = components(text), let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
              !value.isNaN, value >= 0, components(string(value)) == expected else { return nil }
        return value
    }
    /// 用户阈值沿用单价输入的18位有效数字／小数位，且必须大于零。
    public static func threshold(_ text: String) -> Decimal? {
        guard text.utf8.count <= 37 else { return nil }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let integer = parts.first, !integer.isEmpty, integer.utf8.count <= 18,
              integer == "0" || integer.first != "0",
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              parts.count == 1 || parts[1].utf8.count <= 18 else { return nil }
        var canonical = text
        if parts.count == 2 {
            while canonical.last == "0" { canonical.removeLast() }
            if canonical.last == "." { canonical.removeLast() }
        }
        guard canonical.utf8.filter({ $0 != 46 }).drop(while: { $0 == 48 }).count <= 18,
              let value = computed(text), value > 0 else { return nil }
        return value
    }
    public static func string(_ value: Decimal) -> String { NSDecimalNumber(decimal: value).stringValue }
}

public struct EstimatedCostLimit: Codable, Equatable, Sendable {
    public let currency: String
    public let maximumAmount: String
    public init(currency: String, maximumAmount: String) { self.currency = currency; self.maximumAmount = maximumAmount }
    public var amount: Decimal? { ExactCostAmount.threshold(maximumAmount) }
    public var isValid: Bool { currency.utf8.count == 3 && currency.utf8.allSatisfy { (65...90).contains($0) } && amount != nil }
    private enum CodingKeys: String, CodingKey { case currency, maximumAmount }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currency = try c.decode(String.self, forKey: .currency); maximumAmount = try c.decode(String.self, forKey: .maximumAmount)
        guard isValid else { throw CocoaError(.coderReadCorrupt) }
    }
    public func encode(to encoder: any Encoder) throws {
        guard isValid else { throw CocoaError(.coderInvalidValue) }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(currency, forKey: .currency); try c.encode(maximumAmount, forKey: .maximumAmount)
    }
}

/// 只持有已知费用数字、冻结依据摘要和阈值，不保存正文、凭据或继续执行的授权。
public struct RunEstimatedCostBudget: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case awaitingUsage, verified, thresholdReached, usageUnavailable }
    public static let currentPolicyVersion = 1
    public let policyVersion: Int
    public let limit: EstimatedCostLimit
    public let rateFingerprint: String
    public let knownAmount: String?
    public let completedTurns: Int
    public let status: Status
    public init(limit: EstimatedCostLimit, rateFingerprint: String, knownAmount: String? = "0", completedTurns: Int = 0, status: Status = .awaitingUsage) {
        policyVersion = Self.currentPolicyVersion; self.limit = limit; self.rateFingerprint = rateFingerprint
        self.knownAmount = knownAmount; self.completedTurns = completedTurns; self.status = status
    }
    public var isValid: Bool {
        guard policyVersion == Self.currentPolicyVersion, limit.isValid, (0...16).contains(completedTurns),
              rateFingerprint.utf8.count == 64, rateFingerprint.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              knownAmount.map({ ExactCostAmount.computed($0) != nil }) ?? true else { return false }
        if status == .usageUnavailable { return true }
        guard let text = knownAmount, let known = ExactCostAmount.computed(text), let maximum = limit.amount else { return false }
        if status == .awaitingUsage { return true }
        guard completedTurns > 0 else { return false }
        return status == .thresholdReached ? known >= maximum : known < maximum
    }
    public var redactingUsage: Self { .init(limit: limit, rateFingerprint: rateFingerprint, knownAmount: nil, status: .usageUnavailable) }
    public var markingUsageUnavailable: Self { .init(limit: limit, rateFingerprint: rateFingerprint, knownAmount: knownAmount, completedTurns: completedTurns, status: .usageUnavailable) }
    private enum CodingKeys: String, CodingKey { case policyVersion, limit, rateFingerprint, knownAmount, completedTurns, status }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard c.contains(.knownAmount) else { throw CocoaError(.coderReadCorrupt) }
        policyVersion = try c.decode(Int.self, forKey: .policyVersion); limit = try c.decode(EstimatedCostLimit.self, forKey: .limit)
        rateFingerprint = try c.decode(String.self, forKey: .rateFingerprint); knownAmount = try c.decodeIfPresent(String.self, forKey: .knownAmount)
        completedTurns = try c.decode(Int.self, forKey: .completedTurns); status = try c.decode(Status.self, forKey: .status)
        guard isValid else { throw CocoaError(.coderReadCorrupt) }
    }
    public func encode(to encoder: any Encoder) throws {
        guard isValid else { throw CocoaError(.coderInvalidValue) }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(policyVersion, forKey: .policyVersion); try c.encode(limit, forKey: .limit)
        try c.encode(rateFingerprint, forKey: .rateFingerprint); try c.encode(knownAmount, forKey: .knownAmount)
        try c.encode(completedTurns, forKey: .completedTurns); try c.encode(status, forKey: .status)
    }
}
