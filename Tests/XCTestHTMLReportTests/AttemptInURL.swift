//
//  AttemptInURL.swift
//
//  Whether the URL of a run has the number of the attempt.
//

/// Xcode 27.3 and later write it (#684). A merged bundle can have both kinds.
enum AttemptInURL: CaseIterable {
    case never, always, inSome

    /// `query`, such as `?args=1`, with the number where this kind has it.
    ///
    /// - Parameter position: That of the run in its list.
    func adding(_ attempt: Int, to query: String, at position: Int) -> String {
        guard self == .always || (self == .inSome && position.isMultiple(of: 2)) else {
            return query
        }
        return query + (query.isEmpty ? "?" : "&") + "i=\(attempt)"
    }
}
