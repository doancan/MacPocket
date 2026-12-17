import Darwin
import Foundation

/// The Mac's public IP address as one well-known service sees it. Asked only when the person turns on
/// Stats Bar › Network › "Genel IP adresini göster" (then while the Network popover or Ağ Yönetimi › Genel Durum is
/// on screen), or presses Göster on Genel Durum; listed in docs/architecture/security-and-privacy.md.
public enum PublicIPLookup {
    public static let endpoint = URL(string: "https://api.ipify.org?format=json")!
    /// The answer is a few dozen bytes; anything much larger is not it.
    static let maximumResponseBytes = 1_024
    static let timeout: TimeInterval = 8

    public enum LookupError: Error, Equatable, Sendable {
        case unavailable, invalidResponse
    }

    /// Ephemeral and without a cache or cookies: nothing about the request or its answer is kept on disk.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    public static func fetch() async throws -> String {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.setValue("MacPocket", forHTTPHeaderField: "User-Agent")
        let data: Data, response: URLResponse
        do { (data, response) = try await BoundedDownload.data(for: request, session: session, limit: maximumResponseBytes) }
        catch is BoundedDownload.TooLarge { throw LookupError.invalidResponse }
        catch { if Task.isCancelled { throw CancellationError() }; throw LookupError.unavailable }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw LookupError.unavailable }
        guard let address = address(from: data) else { throw LookupError.invalidResponse }
        return address
    }

    /// The address in the service's `{"ip": "…"}` answer, when it is a valid IPv4 or IPv6 address.
    public static func address(from data: Data) -> String? {
        guard data.count <= maximumResponseBytes,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let text = (object["ip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              isIPAddress(text) else { return nil }
        return text
    }

    static func isIPAddress(_ text: String) -> Bool {
        var v4 = in_addr(), v6 = in6_addr()
        return inet_pton(AF_INET, text, &v4) == 1 || inet_pton(AF_INET6, text, &v6) == 1
    }
}

/// When to ask again. An answer holds for `lifetime` on the same network and is dropped as soon as the network
/// changes (another interface, local address or VPN); a failed attempt waits `retryDelay` before the next one.
public struct PublicIPState: Equatable, Sendable {
    public enum Result: Equatable, Sendable {
        case address(String)
        case failed
    }

    public static let lifetime: TimeInterval = 600
    public static let retryDelay: TimeInterval = 60

    public private(set) var result: Result?
    public private(set) var checkedAt: Date?
    public private(set) var network: String?

    public init() {}

    /// The answer for `network`; nothing from another one.
    public func result(on network: String) -> Result? { self.network == network ? result : nil }

    public func isDue(on network: String, now: Date) -> Bool {
        guard let result, let checkedAt, self.network == network, now >= checkedAt else { return true }
        let age = now.timeIntervalSince(checkedAt)
        switch result {
        case .address: return age >= Self.lifetime
        case .failed: return age >= Self.retryDelay
        }
    }

    public mutating func record(_ result: Result, on network: String, at date: Date) {
        self.result = result
        self.network = network
        checkedAt = date
    }

    /// What identifies "the same network" for the cache.
    public static func networkKey(interface: String?, localIPv4: String?, vpnActive: Bool?) -> String {
        "\(interface ?? "-")|\(localIPv4 ?? "-")|\(vpnActive == true ? "vpn" : "direct")"
    }

    /// The network a system sample was taken on, offline included.
    public static func networkKey(of snapshot: SystemSnapshot?) -> String {
        networkKey(interface: snapshot?.network?.primaryInterface, localIPv4: snapshot?.network?.localIPv4,
                   vpnActive: snapshot?.connectivity?.vpnActive)
    }

    /// The network to ask the public address for; nil while offline, when there is nothing to ask.
    public static func askableNetwork(of snapshot: SystemSnapshot?) -> String? {
        guard let snapshot, snapshot.connectivity?.online != false, snapshot.network?.primaryInterface != nil else { return nil }
        return networkKey(of: snapshot)
    }
}
