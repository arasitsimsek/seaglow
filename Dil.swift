import Foundation

/// Interface language: Turkish on a Turkish Mac, English everywhere else.
enum Dil {
    static var turkce: Bool = Locale.preferredLanguages.first?.hasPrefix("tr") ?? false
    static var yerel: Locale { Locale(identifier: turkce ? "tr_TR" : "en_US") }
}

func L(_ tr: String, _ en: String) -> String { Dil.turkce ? tr : en }

/// Percent format: %80 in Turkish, 80% in English.
func Y(_ n: Int) -> String { Y("\(n)") }
func Y(_ s: String) -> String { Dil.turkce ? "%" + s : s + "%" }
