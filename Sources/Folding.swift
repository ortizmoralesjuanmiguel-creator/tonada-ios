import Foundation

extension String {
    /// Texto sin tildes ni mayúsculas, para buscar y comparar.
    var folded: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }
}
