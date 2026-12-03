import Foundation
import CryptoKit

/// 瞬时原图不实现Codable，不进入通用消息、配置、回执或导出。
/// 平台适配器还必须完整解码核验文件；这里限制纯内核的输入形态与预算。
public struct AIImageInput: Sendable, Equatable {
    public enum Format: String, Sendable { case png, jpeg
        public var mimeType: String { self == .png ? "image/png" : "image/jpeg" }
    }
    public static let maximumBytes = 4 * 1_048_576
    public static let maximumPixels = 32_000_000
    public let data: Data
    public let format: Format
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let fingerprint: String

    public init(data: Data, format: Format, pixelWidth: Int, pixelHeight: Int) throws {
        guard !data.isEmpty, data.count <= Self.maximumBytes,
              pixelWidth > 0, pixelHeight > 0,
              pixelWidth <= Self.maximumPixels, pixelHeight <= Self.maximumPixels / pixelWidth else {
            throw AIImageInputError.limitExceeded
        }
        let dimensions = try Self.dimensions(data, format: format)
        guard dimensions.0 == pixelWidth, dimensions.1 == pixelHeight else { throw AIImageInputError.invalidImage }
        self.data = data; self.format = format; self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight
        fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 不推断文件扩展名或调用方声明；有界扫描PNG IHDR／JPEG SOF。
    private static func dimensions(_ data: Data, format: Format) throws -> (Int, Int) {
        let bytes = [UInt8](data.prefix(maximumBytes))
        if format == .png {
            guard bytes.count >= 45, bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
                  Array(bytes[8..<16]) == [0, 0, 0, 13, 73, 72, 68, 82],
                  data.suffix(12) == Data([0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]) else {
                throw AIImageInputError.invalidImage
            }
            func int32(_ start: Int) -> Int { (start..<start + 4).reduce(0) { ($0 << 8) | Int(bytes[$1]) } }
            var offset = 8, chunks = 0, hasData = false, dataEnded = false, ended = false
            while offset < bytes.count {
                guard bytes.count - offset >= 12, chunks < 4_096 else { throw AIImageInputError.invalidImage }
                let length = int32(offset)
                guard length <= bytes.count - offset - 12 else { throw AIImageInputError.invalidImage }
                let type = Array(bytes[offset + 4..<offset + 8]), end = offset + length + 12
                var crc: UInt32 = 0xFFFF_FFFF
                for byte in bytes[offset + 4..<end - 4] { crc = (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 255)] }
                guard crc ^ 0xFFFF_FFFF == UInt32(int32(end - 4)),
                      type.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) else { throw AIImageInputError.invalidImage }
                let name = String(decoding: type, as: UTF8.self)
                if type[0] & 32 == 0, !["IHDR", "PLTE", "IDAT", "IEND"].contains(name) { throw AIImageInputError.invalidImage }
                if name == "IHDR", chunks != 0 || length != 13 { throw AIImageInputError.invalidImage }
                if name == "IDAT" {
                    guard !dataEnded else { throw AIImageInputError.invalidImage }
                    hasData = true
                } else if hasData { dataEnded = true }
                if name == "IEND" {
                    guard length == 0, hasData, end == bytes.count else { throw AIImageInputError.invalidImage }
                    ended = true
                }
                chunks += 1; offset = end
            }
            guard ended else { throw AIImageInputError.invalidImage }
            return (int32(16), int32(20))
        }
        guard bytes.count >= 4, bytes[0] == 255, bytes[1] == 216,
              bytes[bytes.count - 2] == 255, bytes[bytes.count - 1] == 217 else { throw AIImageInputError.invalidImage }
        var offset = 2
        while offset + 3 < bytes.count {
            guard bytes[offset] == 255 else { throw AIImageInputError.invalidImage }
            while offset < bytes.count, bytes[offset] == 255 { offset += 1 }
            guard offset < bytes.count else { throw AIImageInputError.invalidImage }
            let marker = bytes[offset]; offset += 1
            guard marker != 218, marker != 217, offset + 1 < bytes.count else { throw AIImageInputError.invalidImage }
            let length = (Int(bytes[offset]) << 8) | Int(bytes[offset + 1])
            guard length >= 2, length <= bytes.count - offset else { throw AIImageInputError.invalidImage }
            if [192, 193, 194, 195, 197, 198, 199, 201, 202, 203, 205, 206, 207].contains(marker) {
                guard length >= 8 else { throw AIImageInputError.invalidImage }
                return ((Int(bytes[offset + 5]) << 8) | Int(bytes[offset + 6]),
                        (Int(bytes[offset + 3]) << 8) | Int(bytes[offset + 4]))
            }
            offset += length
        }
        throw AIImageInputError.invalidImage
    }
    private static let crcTable: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = (value >> 1) ^ (value & 1 == 0 ? 0 : 0xEDB8_8320) }
        return value
    }
}

public enum AIImageInputError: Error, Equatable, Sendable {
    case invalidImage, limitExceeded, unsupportedModel, invalidAttachment
}

public struct AIImageAttachment: Sendable, Equatable {
    public let messageIndex: Int
    public let image: AIImageInput
    public init(messageIndex: Int, image: AIImageInput) { self.messageIndex = messageIndex; self.image = image }
}

/// 用户声明只适用于准确的服务、模型和协议；/models出现某个ID不产生声明。
public struct AIImageCapabilityDeclaration: Codable, Sendable, Equatable {
    public let serviceFingerprint: String
    public let model: String
    public let requestProtocol: AIRequestProtocol
    public init(endpoint: URL, model: String, requestProtocol: AIRequestProtocol) {
        serviceFingerprint = AIServiceIdentity.fingerprint(endpoint)
        self.model = model; self.requestProtocol = requestProtocol
    }
    public func validate() throws {
        guard AIServiceIdentity.isFingerprint(serviceFingerprint), !model.isEmpty, model.utf8.count <= 256,
              !model.contains(where: { $0.isNewline || $0 == "\0" }) else { throw AIProviderError.invalidConfiguration }
    }
    public func matches(_ configuration: AIProviderConfiguration) -> Bool {
        serviceFingerprint == AIServiceIdentity.fingerprint(configuration.serviceIdentityEndpoint)
            && model.utf8.elementsEqual(configuration.model.utf8) && requestProtocol == configuration.requestProtocol
    }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.serviceFingerprint == rhs.serviceFingerprint && lhs.model.utf8.elementsEqual(rhs.model.utf8)
            && lhs.requestProtocol == rhs.requestProtocol
    }
}

public enum AIImageCapabilityEvidence: Sendable, Equatable { case unknown, officialCatalog, userDeclaration }

public enum AIImageInputPolicy {
    public static let catalogVersion = "openai-images-2026-12-03.1"
    // 逐项核对官方模型页面的image输入与Chat／Responses端点，不能用前缀匹配未来型号。
    public static let verifiedModels: Set<String> = ["gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra", "gpt-6-luna", "gpt-4.1-mini"]
    public static let maximumEncodedImageBytes = ((AIImageInput.maximumBytes + 2) / 3) * 4 + 64
    public static let maximumTextWireBytes = 2_097_152
    public static func evidence(for configuration: AIProviderConfiguration) -> AIImageCapabilityEvidence {
        guard configuration.imageInputEnabled else { return .unknown }
        if AIModelCatalog.isOfficial(configuration.endpoint), verifiedModels.contains(configuration.model) { return .officialCatalog }
        if configuration.imageCapabilityDeclaration?.matches(configuration) == true { return .userDeclaration }
        return .unknown
    }
    /// App必须在读取凭据前调用；wire adapter在创建HTTP前再次调用。
    public static func validate(_ request: AIRequest, configuration: AIProviderConfiguration) throws {
        guard let attachment = request.image else { return }
        guard request.messages.indices.contains(attachment.messageIndex),
              request.messages[attachment.messageIndex].role == "user",
              request.messages[attachment.messageIndex].toolCalls == nil,
              request.messages[attachment.messageIndex].toolCallID == nil else { throw AIImageInputError.invalidAttachment }
        guard evidence(for: configuration) != .unknown else { throw AIImageInputError.unsupportedModel }
    }
    static func imagePart(_ image: AIImageInput, protocol kind: AIRequestProtocol) -> JSONValue {
        let uri = "data:" + image.format.mimeType + ";base64," + image.data.base64EncodedString()
        if kind == .responses { return .object(["type": .string("input_image"), "image_url": .string(uri)]) }
        return .object(["type": .string("image_url"), "image_url": .object(["url": .string(uri)])])
    }
}
