import Foundation

/// Client für die offizielle Govee-Cloud-API (openapi.api.govee.com).
struct GoveeClient: LightBackend {
    let apiKey: String
    var session: URLSession = .govee
    var retryDelay: Duration = .seconds(1)

    private static let base: URL = {
        #if DEBUG
        // Für Tests gegen einen nachgestellten Govee-Server auf dem Mac.
        if let local = ProcessInfo.processInfo.environment["LUMI_API_BASE"].flatMap(URL.init(string:)) { return local }
        #endif
        return URL(string: "https://openapi.api.govee.com/router/api/v1/")!
    }()

    func bulbs() async throws -> [Bulb] {
        let data = try await request("user/devices", method: "GET", body: nil)
        guard let list = try? JSONDecoder().decode(DeviceList.self, from: data) else {
            throw LightError.server("Geräteliste nicht lesbar")
        }
        return list.data.compactMap(\.value).compactMap(\.bulb)
    }

    func state(of bulb: Bulb) async throws -> BulbState {
        let data = try await request("device/state", method: "POST", body: payload(for: bulb, capability: nil))
        guard let response = try? JSONDecoder().decode(StateResponse.self, from: data) else {
            throw LightError.server("Zustand nicht lesbar")
        }
        return response.payload.state
    }

    func effects(of bulb: Bulb) async throws -> [LightEffect] {
        let data = try await request("device/scenes", method: "POST", body: payload(for: bulb, capability: nil))
        guard let response = try? JSONDecoder().decode(EffectResponse.self, from: data) else { return [] }
        return response.payload.capabilities
            .compactMap(\.value)
            .filter { $0.instance == "lightScene" }
            .flatMap { $0.parameters.options.compactMap(\.value) }
            .map { LightEffect(name: $0.name, paramID: $0.value.paramId, id: $0.value.id) }
    }

    func send(_ command: BulbCommand, to bulb: Bulb) async throws {
        _ = try await perform(retrying: controlRequest(command, to: bulb))
    }

    func controlRequest(_ command: BulbCommand, to bulb: Bulb) throws -> URLRequest {
        let capability: [String: Any] = switch command {
        case .power(let on):
            ["type": "devices.capabilities.on_off", "instance": "powerSwitch", "value": on ? 1 : 0]
        case .brightness(let value):
            ["type": "devices.capabilities.range", "instance": "brightness", "value": value]
        case .rgb(let value):
            ["type": "devices.capabilities.color_setting", "instance": "colorRgb", "value": value]
        case .kelvin(let value):
            ["type": "devices.capabilities.color_setting", "instance": "colorTemperatureK", "value": value]
        case .effect(let effect):
            ["type": "devices.capabilities.dynamic_scene", "instance": "lightScene",
             "value": ["paramId": effect.paramID, "id": effect.id]]
        case .segments(let indices, let rgb):
            ["type": "devices.capabilities.segment_color_setting", "instance": "segmentedColorRgb",
             "value": ["segment": indices, "rgb": rgb]]
        }
        return try makeRequest("device/control", method: "POST", body: payload(for: bulb, capability: capability))
    }

    /// Für den Testkanal: eine Fähigkeit roh, so wie Govee sie beschreibt.
    func sendRaw(_ capability: [String: Any], to bulb: Bulb) async throws {
        _ = try await perform(retrying: makeRequest("device/control", method: "POST", body: payload(for: bulb, capability: capability)))
    }

    private func payload(for bulb: Bulb, capability: [String: Any]?) -> [String: Any] {
        var payload: [String: Any] = ["sku": bulb.sku, "device": bulb.id]
        payload["capability"] = capability
        return ["requestId": UUID().uuidString, "payload": payload]
    }

    private func request(_ path: String, method: String, body: [String: Any]?) async throws -> Data {
        try await perform(retrying: makeRequest(path, method: method, body: body))
    }

    private func makeRequest(_ path: String, method: String, body: [String: Any]?) throws -> URLRequest {
        var request = URLRequest(url: Self.base.appending(path: path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "Govee-API-Key")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        return request
    }

    private func perform(retrying request: URLRequest) async throws -> Data {
        do {
            return try await perform(request)
        } catch LightError.rateLimited {
            // Govee begrenzt pro Sekunde, ein zweiter Versuch reicht meistens.
            try await Task.sleep(for: retryDelay)
            return try await perform(request)
        }
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        let started = Date.now
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code != .cancelled {
            GoveeLog.record(request, status: nil, response: nil, error: error.localizedDescription, since: started)
            throw LightError.noConnection
        }
        let envelope = try? JSONDecoder().decode(Envelope.self, from: data)
        let http = (response as? HTTPURLResponse)?.statusCode ?? 0
        GoveeLog.record(request, status: http, response: data, since: started)
        // Govee meldet Fehler teils mit HTTP 200 und einem eigenen Code im Inhalt.
        let status = http == 200 ? (envelope?.code ?? 200) : http
        switch status {
        case 200: return data
        case 401, 403: throw LightError.invalidKey
        case 429: throw LightError.rateLimited
        default:
            let message = envelope?.msg ?? envelope?.message ?? "Code \(status)"
            if message.localizedCaseInsensitiveContains("offline") { throw LightError.offline([]) }
            throw LightError.server(message)
        }
    }
}

extension URLSession {
    static let govee: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        return URLSession(configuration: configuration)
    }()
}

// MARK: - Antwortformate

private struct Envelope: Decodable {
    var code: Int?
    var msg: String?
    var message: String?
}

/// Ein unbekanntes Gerät in der Liste soll nicht die ganze Antwort unlesbar machen.
private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

private struct DeviceList: Decodable {
    var data: [Lossy<RemoteDevice>]
}

private struct StateResponse: Decodable {
    var payload: RemoteDevice
}

private struct EffectResponse: Decodable {
    struct Payload: Decodable { var capabilities: [Lossy<EffectCapability>] }
    struct EffectCapability: Decodable { var instance: String; var parameters: Parameters }
    struct Parameters: Decodable { var options: [Lossy<Option>] }
    struct Option: Decodable { var name: String; var value: Value }
    struct Value: Decodable { var paramId: Int; var id: Int }
    var payload: Payload
}

private struct RemoteDevice: Decodable {
    var sku: String
    var device: String
    var deviceName: String?
    var type: String?
    var capabilities: [Lossy<Capability>]?

    private func capability(_ instance: String) -> Capability? {
        capabilities?.compactMap(\.value).first { $0.instance == instance }
    }

    /// `nil` für alles, was kein Licht ist (Steckdosen, Sensoren) und für Gruppen aus der Govee-App,
    /// deren Birnen ohnehin einzeln in der Liste stehen.
    var bulb: Bulb? {
        let brightness = capability("brightness")
        let color = capability("colorRgb")
        guard capability("powerSwitch") != nil, !sku.hasSuffix("Group") else { return nil }
        guard type == "devices.types.light" || (type == nil && (brightness ?? color) != nil) else { return nil }
        let range = capability("colorTemperatureK")?.parameters?.range
        // „segment“ zählt von 0 bis zum letzten Abschnitt.
        let segmentRange = capability("segmentedColorRgb")?.parameters?.fields?.compactMap(\.value)
            .first { $0.fieldName == "segment" }?.elementRange
        let fallback = "\(sku) \(device.suffix(5))"
        return Bulb(
            id: device,
            sku: sku,
            name: deviceName.flatMap { $0.isEmpty ? nil : $0 } ?? fallback,
            supportsBrightness: brightness != nil,
            supportsColor: color != nil,
            kelvinMin: range?.min,
            kelvinMax: range?.max,
            segments: segmentRange.map { $0.max - $0.min + 1 }.flatMap { $0 > 1 ? $0 : nil }
        )
    }

    var state: BulbState {
        func int(_ instance: String) -> Int? { capability(instance)?.state?.value?.int }
        let kelvin = int("colorTemperatureK").flatMap { $0 > 0 ? $0 : nil }
        return BulbState(
            isOn: int("powerSwitch").map { $0 == 1 },
            brightness: int("brightness"),
            rgb: kelvin == nil ? int("colorRgb") : nil,
            kelvin: kelvin,
            isOnline: int("online").map { $0 == 1 },
            updatedAt: .now
        )
    }
}

private struct Capability: Decodable {
    struct Parameters: Decodable { var range: ValueRange?; var fields: [Lossy<Field>]? }
    struct Field: Decodable { var fieldName: String; var elementRange: ValueRange? }
    struct ValueRange: Decodable { var min: Int; var max: Int }
    struct State: Decodable { var value: Scalar? }

    var instance: String
    var parameters: Parameters?
    var state: State?
}

/// Govee liefert je nach Fähigkeit Zahl, Bool, leeren Text oder ein Objekt.
private struct Scalar: Decodable {
    var int: Int?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let bool = try? container.decode(Bool.self) {
            int = bool ? 1 : 0
        } else if let number = try? container.decode(Double.self) {
            int = Int(number)
        } else if let text = try? container.decode(String.self) {
            int = Int(text)
        }
    }
}
