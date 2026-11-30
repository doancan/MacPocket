import Foundation

/// Who may call the privileged helper, written as a code-signing requirement for its XPC listener.
///
/// A signed helper only accepts a MacPocket signed by the same Apple team, so another app cannot claim the
/// bundle identifier. Any local process can sign itself with an identifier, so trusting the identifier alone
/// is allowed only for the development build ("MacPocket Dev", ad-hoc signed and never distributed). The
/// release helper without a team gets no requirement at all and must not serve anyone (ADR 0007).
public enum HelperClientRequirement {
    /// An Apple team identifier: ten upper-case letters and digits. Anything else is not trusted as a team, so
    /// a value read from a signature can never change the shape of the requirement.
    static func isTeamIdentifier(_ value: String) -> Bool {
        value.count == 10 && value.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
    }

    /// - Parameters:
    ///   - identifier: the bundle identifier of the app allowed to connect.
    ///   - team: the Apple team of the helper's own signature, nil when it has none.
    ///   - isDevelopment: true for the development build.
    /// - Returns: the requirement, or nil when the helper has no team and is not the development build.
    public static func requirement(identifier: String, team: String?, isDevelopment: Bool) -> String? {
        let identifierRequirement = "identifier \"\(identifier)\""
        if let team, isTeamIdentifier(team) {
            return "anchor apple generic and \(identifierRequirement) and certificate leaf[subject.OU] = \"\(team)\""
        }
        return isDevelopment ? identifierRequirement : nil
    }
}
