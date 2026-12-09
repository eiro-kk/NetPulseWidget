import Foundation

/// User-selectable app language preference.
/// Default `.system` maps Simplified Chinese -> `.zhHans`, and English / all other languages -> `.en`.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case zhHans = "zh-Hans"
    case en = "en"

    var id: String { rawValue }

    func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        switch self {
        case .system:
            return ResolvedLanguage.detectSystem(preferredLanguages: preferredLanguages)
        case .zhHans:
            return .zhHans
        case .en:
            return .en
        }
    }

    func menuTitle(in l10n: L10n) -> String {
        switch self {
        case .system:
            let sysLabel = ResolvedLanguage.detectSystem() == .zhHans ? "简体中文" : "English"
            return l10n.t("跟随系统（当前：\(sysLabel)）", "Follow System (\(sysLabel))")
        case .zhHans:
            return "简体中文"
        case .en:
            return "English"
        }
    }

    func segmentTitle(in l10n: L10n) -> String {
        switch self {
        case .system: return l10n.t("跟随系统", "System")
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

enum ResolvedLanguage: String, Equatable {
    case zhHans = "zh-Hans"
    case en = "en"

    /// Simplified Chinese (`zh-Hans*`, `zh-CN`, `zh_CN`, bare `zh`) -> `.zhHans`;
    /// English and all other languages (including zh-Hant, ja, ko, de, fr, etc.) -> `.en`.
    static func detectSystem(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        guard let first = preferredLanguages.first?.lowercased() else {
            return .en
        }
        if first.hasPrefix("zh-hans") || first == "zh" || first == "zh-cn" || first == "zh_cn" {
            return .zhHans
        }
        return .en
    }
}

struct L10n {
    let lang: ResolvedLanguage

    var isZh: Bool { lang == .zhHans }

    func t(_ zh: String, _ en: String) -> String {
        isZh ? zh : en
    }
}
