import Foundation

public enum AppLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case zhHans
    case en

    public var id: String { rawValue }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> ResolvedLanguage {
        switch self {
        case .zhHans:
            return .zhHans
        case .en:
            return .en
        case .system:
            if let first = preferredLanguages.first?.lowercased(), first.hasPrefix("zh") {
                return .zhHans
            }
            return .en
        }
    }

    public func displayName(in lang: ResolvedLanguage) -> String {
        switch self {
        case .system:
            return lang == .zhHans ? "跟随系统" : "System Default"
        case .zhHans:
            return "简体中文"
        case .en:
            return "English"
        }
    }
}

public enum ResolvedLanguage: Sendable, Equatable {
    case zhHans
    case en
}

public enum L10n {
    public static func t(_ zh: String, _ en: String, lang: ResolvedLanguage) -> String {
        lang == .zhHans ? zh : en
    }

    public static func menuBarModeName(_ mode: MenuBarDisplayMode, lang: ResolvedLanguage) -> String {
        switch mode {
        case .smartFocus: return t("聚焦", "Focus", lang: lang)
        case .iconOnly: return t("图标", "Icon", lang: lang)
        case .compactMulti: return t("并排", "Multi", lang: lang)
        }
    }

    public static func menuBarModeDetailedName(_ mode: MenuBarDisplayMode, lang: ResolvedLanguage) -> String {
        switch mode {
        case .smartFocus:
            return t("智能聚焦（默认：图标 + 最紧缺项）", "Smart Focus (Default: Icon + Tightest Quota)", lang: lang)
        case .iconOnly:
            return t("极简纯图标", "Icon Only", lang: lang)
        case .compactMulti:
            return t("多指标紧凑并排", "Compact Multi-Provider", lang: lang)
        }
    }

    public static func remainingLabel(_ percentText: String, lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "剩余 \(percentText)" : "\(percentText) left"
    }

    public static func expandSecondaryPools(_ count: Int, lang: ResolvedLanguage) -> String {
        lang == .zhHans ? "展开其余 \(count) 个模型池" : "Show \(count) more pool(s)"
    }

    public static func collapseSecondaryPools(lang: ResolvedLanguage) -> String {
        t("收起次要模型池", "Hide secondary pools", lang: lang)
    }

    public static func refreshIntervalLabel(_ seconds: Int, lang: ResolvedLanguage) -> String {
        switch seconds {
        case 60: return t("1 分钟", "1 minute", lang: lang)
        case 180: return t("3 分钟（默认）", "3 minutes (Default)", lang: lang)
        case 300: return t("5 分钟", "5 minutes", lang: lang)
        case 900: return t("15 分钟", "15 minutes", lang: lang)
        default: return lang == .zhHans ? "\(seconds) 秒" : "\(seconds)s"
        }
    }
}
