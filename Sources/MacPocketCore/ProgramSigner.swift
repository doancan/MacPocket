import Foundation
import Security

/// Who signed a program a startup item runs: the first question when reviewing what starts by itself.
public enum ProgramSigner: Sendable, Equatable {
    /// Part of macOS.
    case apple
    /// Distributed through the Mac App Store.
    case appStore
    /// Signed with a Developer ID; the team's name when the certificate gives one.
    case developerID(team: String?)
    /// Signed with another certificate, for example a development one.
    case otherCertificate(team: String?)
    /// Signed without an identity: anyone can produce such a signature.
    case adHoc
    case unsigned
    /// The signature does not match the program any more.
    case invalid
    /// A script run by an interpreter: scripts carry no code signature.
    case script
    /// The program could not be read, or is not a path.
    case unknown

    /// Signatures that say nothing about who made the program.
    public var isAnonymous: Bool {
        switch self {
        case .adHoc, .unsigned, .invalid, .script: true
        case .apple, .appStore, .developerID, .otherCertificate, .unknown: false
        }
    }

    public var title: String {
        switch self {
        case .apple: String(localized: "Apple")
        case .appStore: String(localized: "App Store")
        case .developerID(let team): team.map { String(localized: "Developer ID · \($0)") } ?? String(localized: "Developer ID")
        case .otherCertificate(let team): team.map { String(localized: "İmzalı · \($0)") } ?? String(localized: "İmzalı")
        case .adHoc: String(localized: "Kimliksiz imza")
        case .unsigned: String(localized: "İmzasız")
        case .invalid: String(localized: "İmza geçersiz")
        case .script: String(localized: "Komut dosyası · imzasız")
        case .unknown: String(localized: "İmza okunamadı")
        }
    }
}

public enum ProgramSignatureReader {
    private static let appleRequirement = "anchor apple"
    private static let appStoreRequirement = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists"
    private static let developerIDRequirement = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
    /// The signature's own seal is checked; the executable's pages and the bundle's resources are not hashed, so a
    /// page of startup items reads in milliseconds.
    private static let flags = SecCSFlags(rawValue: kSecCSDoNotValidateExecutable | kSecCSDoNotValidateResources)

    public static func read(path: String) -> ProgramSigner {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else { return .unknown }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let values = information as? [String: Any] else { return .unknown }
        guard values[kSecCodeInfoIdentifier as String] != nil else { return .unsigned }
        let signatureFlags = (values[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        if signatureFlags & SecCodeSignatureFlags.adhoc.rawValue != 0 { return .adHoc }
        guard SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else { return .invalid }
        if satisfies(code, appleRequirement) { return .apple }
        if satisfies(code, appStoreRequirement) { return .appStore }
        let team = teamName(values)
        return satisfies(code, developerIDRequirement) ? .developerID(team: team) : .otherCertificate(team: team)
    }

    private static func satisfies(_ code: SecStaticCode, _ text: String) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// "Developer ID Application: Example Ltd (AB12CD34EF)" → "Example Ltd"; the team ID when there is no name.
    static func teamName(_ values: [String: Any]) -> String? {
        let certificates = values[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
        if let leaf = certificates.first, let summary = SecCertificateCopySubjectSummary(leaf) as String? {
            return organization(fromCertificateSummary: summary) ?? (values[kSecCodeInfoTeamIdentifier as String] as? String)
        }
        return values[kSecCodeInfoTeamIdentifier as String] as? String
    }

    static func organization(fromCertificateSummary summary: String) -> String? {
        guard let colon = summary.firstIndex(of: ":") else { return nil }
        var name = summary[summary.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if name.hasSuffix(")"), let open = name.lastIndex(of: "(") {
            name = name[..<open].trimmingCharacters(in: .whitespaces)
        }
        return name.isEmpty ? nil : name
    }
}
