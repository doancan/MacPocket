import Foundation

/// Whether a private key and the `.pub` beside it belong together.
public enum KeyPairStatus: Equatable, Sendable {
    /// `ssh-keygen -y` derived exactly the public key in the `.pub` file.
    case matches
    case mismatch
    /// The key has a passphrase, so the pair cannot be checked without it (adding it to the agent asks for it).
    case needsPassphrase
    case noPublicKey
    /// ssh-keygen's first stderr line (English, untranslated by design), or a read error.
    case failed(String)
}

public struct HostCheck: Equatable, Sendable {
    public let alias: String
    public let outcome: ValidationOutcome

    public init(alias: String, outcome: ValidationOutcome) {
        self.alias = alias
        self.outcome = outcome
    }
}

/// Checks what a restore put in place: each key pair with `ssh-keygen -y`, and each host with `ssh -G`.
/// Read-only: it never writes, and private key material only flows from ssh-keygen's stdout into a comparison.
public struct RestoreVerifier: Sendable {
    private let runner: any ProcessRunning
    private let sshKeygen: URL
    private let validator: ConfigValidator

    public init(runner: any ProcessRunning = ProcessRunner(), sshKeygen: URL = URL(filePath: "/usr/bin/ssh-keygen"),
                validator: ConfigValidator? = nil) {
        self.runner = runner
        self.sshKeygen = sshKeygen
        self.validator = validator ?? ConfigValidator(runner: runner)
    }

    public func checkKeyPair(privateKey: URL) async -> KeyPairStatus {
        let publicURL = URL(filePath: privateKey.path + ".pub")
        guard let publicData = try? RegularFile.read(publicURL, limit: 64 << 10) else { return .noPublicKey }
        guard let expected = PublicKeyInfo(text: String(decoding: publicData, as: UTF8.self)) else {
            return .failed(publicURL.lastPathComponent)
        }
        let head: Data
        do { head = try KeyFileInspector.readHead(of: privateKey) } catch { return .failed(error.localizedDescription) }
        if KeyFileInspector.encryption(ofPrivateKeyHead: head) == .encrypted { return .needsPassphrase }
        let result: ProcessResult
        do {
            // An empty -P never prompts: a key that does need a passphrase fails instead of waiting for input.
            result = try await runner.run(sshKeygen, arguments: ["-y", "-P", "", "-f", privateKey.path],
                                          environment: [:], timeout: .seconds(10))
        } catch {
            return .failed(error.localizedDescription)
        }
        if result.timedOut { return .failed("timeout") }
        guard result.exitCode == 0 else {
            if result.stderr.contains("passphrase") { return .needsPassphrase }
            return .failed(ConnectionClassifier.firstLine(result.stderr))
        }
        guard let derived = PublicKeyInfo(text: result.stdout) else { return .failed(ConnectionClassifier.firstLine(result.stdout)) }
        // The comment is not part of the key: only type and key data must match.
        return derived.type == expected.type && derived.base64 == expected.base64 ? .matches : .mismatch
    }

    /// Validates `configText` once per alias (`ssh -G`), one after another.
    public func checkHosts(_ aliases: [String], configText: String) async -> [HostCheck] {
        var checks: [HostCheck] = []
        for alias in aliases {
            if Task.isCancelled { break }
            let outcome: ValidationOutcome
            do { outcome = try await validator.validate(configText, probeAlias: alias) } catch {
                outcome = .validatorUnavailable(String(describing: error))
            }
            checks.append(HostCheck(alias: alias, outcome: outcome))
        }
        return checks
    }
}
