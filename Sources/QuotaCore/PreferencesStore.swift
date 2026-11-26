import Foundation
import Combine
import WidgetKit

public enum QuotaDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case remaining = "remaining"
    case used = "used"
    case both = "both"

    public var id: String { rawValue }

    public var title: String {
        L10n.displayModeTitle(self, .es)
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        L10n.displayModeTitle(self, lang)
    }

    public func format(metric: QuotaMetric, compact: Bool = false, language: AppLanguage = .es) -> String {
        let avail = L10n.availShort(language)
        switch self {
        case .remaining:
            return String(format: "%.0f%% %@", metric.remainingPercent, avail)
        case .used:
            let used = L10n.usedShort(language, compact: false)
            return String(format: "%.0f%% %@", metric.usedPercent, used)
        case .both:
            if compact {
                let uShort = L10n.usedShort(language, compact: true)
                return String(format: "%.0f%% %@ (%.0f%% %@)", metric.remainingPercent, avail, metric.usedPercent, uShort)
            }
            let used = L10n.usedShort(language, compact: false)
            return String(format: "%.0f%% %@ · %.0f%% %@", metric.remainingPercent, avail, metric.usedPercent, used)
        }
    }

    public func formatMenuBarPercent(remainingPercent: Double) -> String {
        let clampedRemaining = min(max(remainingPercent, 0.0), 100.0)
        let used = max(0.0, 100.0 - clampedRemaining)
        switch self {
        case .remaining:
            return String(format: "%.0f%%", clampedRemaining)
        case .used:
            return String(format: "%.0f%%u", used)
        case .both:
            return String(format: "%.0f%% (%.0f%%u)", clampedRemaining, used)
        }
    }
}

public enum SummaryWindowMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Muestra únicamente la cuota principal de 7 días (o la de 5h si el pool no tiene semanal).
    case weeklyOnly = "weeklyOnly"
    /// Muestra únicamente la ventana de 5 horas.
    case burstOnly = "burstOnly"
    /// Muestra las ventanas de 5 horas y 7 días, en ese orden.
    case weeklyAndBurst = "weeklyAndBurst"

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        L10n.summaryWindowModeTitle(self, lang)
    }
}

/// Estilo de visualización del resumen de 5h y 7d.
public enum DualWindowLayoutStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Mini cápsulas (Pills) por IA: [ ❋ 79% 5h · 34% 7d ].
    case capsulePills = "capsulePills"
    /// Dos líneas apiladas por cada pool (arriba 79% 5h, abajo 34% 7d).
    case stackedTwoLines = "stackedTwoLines"

    public var id: String { rawValue }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        L10n.dualWindowLayoutStyleTitle(self, lang)
    }
}

/// Componentes estructurados del resumen de un pool para renderizarlo en 1 línea, 2 pisos o cápsula.
public struct ProviderSummaryTokens: Equatable, Sendable {
    public let provider: AIProviderKind
    public let poolId: String
    /// Etiqueta corta del pool; solo presente cuando el proveedor muestra más de un pool.
    public let tag: String?
    public let weekly7dText: String?
    public let weekly7dRemaining: Double?
    public let weekly7dResetText: String?
    public let burst5hText: String?
    public let burst5hRemaining: Double?
    public let burst5hIsShared: Bool
    public let burst5hDetail: String?
    public let singleText: String
    public let statusRemainingPercent: Double

    public init(
        provider: AIProviderKind,
        poolId: String,
        tag: String?,
        weekly7dText: String?,
        weekly7dRemaining: Double?,
        weekly7dResetText: String? = nil,
        burst5hText: String?,
        burst5hRemaining: Double?,
        burst5hIsShared: Bool,
        burst5hDetail: String?,
        singleText: String,
        statusRemainingPercent: Double
    ) {
        self.provider = provider
        self.poolId = poolId
        self.tag = tag
        self.weekly7dText = weekly7dText
        self.weekly7dRemaining = weekly7dRemaining
        self.weekly7dResetText = weekly7dResetText
        self.burst5hText = burst5hText
        self.burst5hRemaining = burst5hRemaining
        self.burst5hIsShared = burst5hIsShared
        self.burst5hDetail = burst5hDetail
        self.singleText = singleText
        self.statusRemainingPercent = statusRemainingPercent
    }

    public var isDualWindow: Bool {
        burst5hText != nil && weekly7dText != nil
    }

    public var taggedText: String {
        [tag, singleText].compactMap { $0 }.joined(separator: " ")
    }
}

public enum MenuBarDisplayStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case logosAndPercentages = "logosAndPercentages"
    case compactInitials = "compactInitials"
    case fullNames = "fullNames"
    case highestOnly = "highestOnly"
    case iconOnly = "iconOnly"

    public var id: String { rawValue }

    public var title: String {
        L10n.menuBarStyleTitle(self, .es)
    }

    public func localizedTitle(_ lang: AppLanguage) -> String {
        L10n.menuBarStyleTitle(self, lang)
    }
}

public struct QuotaPreferencesData: Codable, Equatable, Sendable {
    public var visibleProviders: [AIProviderKind]
    public var menuBarProviders: [AIProviderKind]
    public var menuBarStyle: MenuBarDisplayStyle
    public var quotaDisplayMode: QuotaDisplayMode
    public var summaryWindowMode: SummaryWindowMode
    public var dualWindowLayoutStyle: DualWindowLayoutStyle
    /// Ids de los pools (ver `ModelCatalog`) que cada proveedor muestra en la barra superior.
    public var menuBarPoolsByProvider: [String: [String]]
    public var showWeeklyResetBelowThreshold: Bool
    public var weeklyResetThresholdPercent: Int
    public var language: AppLanguage
    public var launchAtLogin: Bool

    public init(
        visibleProviders: [AIProviderKind] = AIProviderKind.allCases,
        menuBarProviders: [AIProviderKind] = AIProviderKind.allCases,
        menuBarStyle: MenuBarDisplayStyle = .logosAndPercentages,
        quotaDisplayMode: QuotaDisplayMode = .remaining,
        summaryWindowMode: SummaryWindowMode = .weeklyOnly,
        dualWindowLayoutStyle: DualWindowLayoutStyle = .capsulePills,
        menuBarPoolsByProvider: [String: [String]] = [:],
        showWeeklyResetBelowThreshold: Bool = true,
        weeklyResetThresholdPercent: Int = 10,
        language: AppLanguage = .es,
        launchAtLogin: Bool = false
    ) {
        self.visibleProviders = visibleProviders
        self.menuBarProviders = menuBarProviders
        self.menuBarStyle = menuBarStyle
        self.quotaDisplayMode = quotaDisplayMode
        self.summaryWindowMode = summaryWindowMode
        self.dualWindowLayoutStyle = dualWindowLayoutStyle
        self.menuBarPoolsByProvider = menuBarPoolsByProvider
        self.showWeeklyResetBelowThreshold = showWeeklyResetBelowThreshold
        self.weeklyResetThresholdPercent = min(max(weeklyResetThresholdPercent, 1), 100)
        self.language = language
        self.launchAtLogin = launchAtLogin
    }

    enum CodingKeys: String, CodingKey {
        case visibleProviders, menuBarProviders, menuBarStyle, quotaDisplayMode
        case summaryWindowMode, dualWindowLayoutStyle, menuBarPoolsByProvider
        case showWeeklyResetBelowThreshold, weeklyResetThresholdPercent
        case language, launchAtLogin
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case preferredPoolByProvider
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.visibleProviders = try container.decodeIfPresent([AIProviderKind].self, forKey: .visibleProviders) ?? AIProviderKind.allCases
        self.menuBarProviders = try container.decodeIfPresent([AIProviderKind].self, forKey: .menuBarProviders) ?? AIProviderKind.allCases

        let rawMenuBarStyle = try container.decodeIfPresent(String.self, forKey: .menuBarStyle) ?? ""
        let migratedMenuBarStyle = rawMenuBarStyle == "lowestOnly" ? "highestOnly" : rawMenuBarStyle
        self.menuBarStyle = MenuBarDisplayStyle(rawValue: migratedMenuBarStyle) ?? .logosAndPercentages

        self.quotaDisplayMode = try container.decodeIfPresent(QuotaDisplayMode.self, forKey: .quotaDisplayMode) ?? .remaining
        // Valores guardados por versiones anteriores, cuando la ventana de 5h era la principal.
        let legacyValues = [
            "fiveHourOnly": "weeklyOnly",
            "fiveHourAndSevenDay": "weeklyAndBurst",
            "parentheses7d": "capsulePills",
            "parentheses5h": "capsulePills",
            "subscripts": "capsulePills",
            "inlineDot": "capsulePills"
        ]
        let rawMode = try container.decodeIfPresent(String.self, forKey: .summaryWindowMode) ?? ""
        self.summaryWindowMode = SummaryWindowMode(rawValue: legacyValues[rawMode] ?? rawMode) ?? .weeklyOnly
        let rawStyle = try container.decodeIfPresent(String.self, forKey: .dualWindowLayoutStyle) ?? ""
        self.dualWindowLayoutStyle = DualWindowLayoutStyle(rawValue: legacyValues[rawStyle] ?? rawStyle) ?? .capsulePills

        if let saved = try container.decodeIfPresent([String: [String]].self, forKey: .menuBarPoolsByProvider) {
            self.menuBarPoolsByProvider = saved
        } else {
            let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
                .decodeIfPresent([String: QuotaPoolCategory].self, forKey: .preferredPoolByProvider) ?? [:]
            self.menuBarPoolsByProvider = legacy.reduce(into: [:]) { result, item in
                let match = ModelCatalog.pools.first { $0.provider.rawValue == item.key && $0.category == item.value }
                if let match { result[item.key] = [match.id] }
            }
        }
        self.showWeeklyResetBelowThreshold = try container.decodeIfPresent(Bool.self, forKey: .showWeeklyResetBelowThreshold) ?? true
        let decodedThreshold = try container.decodeIfPresent(Int.self, forKey: .weeklyResetThresholdPercent) ?? 10
        self.weeklyResetThresholdPercent = min(max(decodedThreshold, 1), 100)
        self.language = try container.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .es
        self.launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
    }

    public func weeklyResetText(for metric: QuotaMetric?) -> String? {
        guard showWeeklyResetBelowThreshold,
              let metric,
              metric.windowKind == .weekly7d,
              metric.remainingPercent < Double(weeklyResetThresholdPercent),
              let formatted = metric.formattedCompactResetDate() else {
            return nil
        }
        return formatted
    }

    /// Ids de los pools elegidos para la barra superior (por defecto, el Pool General del catálogo).
    public func menuBarPoolIds(for provider: AIProviderKind) -> [String] {
        let saved = menuBarPoolsByProvider[provider.rawValue] ?? []
        if !saved.isEmpty {
            return saved
        }
        return Array(ModelCatalog.pools(for: provider).map(\.id).prefix(1))
    }

    /// Pools del snapshot que se muestran en la barra superior (si ninguno de los elegidos existe, el primero disponible).
    public func menuBarPools(for snapshot: ProviderQuotaSnapshot) -> [QuotaPoolGroup] {
        let allPools = snapshot.pools
        let saved = menuBarPoolsByProvider[snapshot.provider.rawValue] ?? []
        let selected = allPools.filter { saved.contains($0.id) }
        return selected.isEmpty ? Array(allPools.prefix(1)) : selected
    }

    /// Devuelve un resumen estructurado por cada pool elegido del proveedor (5h antes de 7d cuando se muestran ambas).
    public func summaryTokens(for snapshot: ProviderQuotaSnapshot, compactMenuBar: Bool = true) -> [ProviderSummaryTokens] {
        guard snapshot.authState == .authenticated else { return [] }
        let pools = menuBarPools(for: snapshot)
        return pools.compactMap { pool in
            guard let primary = pool.primaryMetric else { return nil }
            let tag = pools.count > 1 ? (pool.menuBarTag ?? ModelCatalog.pool(id: pool.id)?.menuBarTag) : nil
            let burst = pool.effective5hMetric
            let weekly = pool.weekly7dMetric
            let weeklyReset = weeklyResetText(for: weekly)
            let isShared = pool.sharingArchitecture == .shared5hAndScopedWeekly
            let burstDetail: String? = isShared ? L10n.shared5hNote(language)
                : (pool.sharingArchitecture == .independentWeeklyOnly ? L10n.unlimited5h(language) : nil)

            switch summaryWindowMode {
            case .weeklyAndBurst:
                let wStr = weekly.map { quotaDisplayMode.formatMenuBarPercent(remainingPercent: $0.remainingPercent) } ?? "—"
                let bStr = burst.map { quotaDisplayMode.formatMenuBarPercent(remainingPercent: $0.remainingPercent) }
                    ?? (pool.sharingArchitecture == .independentWeeklyOnly ? "∞" : "—")
                let link = isShared ? "↗" : ""
                let resetSuffix = weeklyReset.map { " (\($0))" } ?? ""
                let formatted = "\(bStr) 5h\(link) · \(wStr) 7d\(resetSuffix)"
                return ProviderSummaryTokens(
                    provider: snapshot.provider,
                    poolId: pool.id,
                    tag: tag,
                    weekly7dText: wStr,
                    weekly7dRemaining: weekly?.remainingPercent,
                    weekly7dResetText: weeklyReset,
                    burst5hText: bStr,
                    burst5hRemaining: burst?.remainingPercent,
                    burst5hIsShared: isShared,
                    burst5hDetail: burstDetail,
                    singleText: formatted,
                    statusRemainingPercent: [weekly?.remainingPercent, burst?.remainingPercent].compactMap { $0 }.min() ?? primary.remainingPercent
                )

            case .burstOnly:
                if let burst {
                    let baseText = compactMenuBar
                        ? quotaDisplayMode.formatMenuBarPercent(remainingPercent: burst.remainingPercent)
                        : quotaDisplayMode.format(metric: burst, compact: true, language: language)
                    let text = isShared ? "\(baseText)↗" : baseText
                    let percent = quotaDisplayMode.formatMenuBarPercent(remainingPercent: burst.remainingPercent)
                    return ProviderSummaryTokens(
                        provider: snapshot.provider,
                        poolId: pool.id,
                        tag: tag,
                        weekly7dText: nil,
                        weekly7dRemaining: nil,
                        weekly7dResetText: nil,
                        burst5hText: percent,
                        burst5hRemaining: burst.remainingPercent,
                        burst5hIsShared: isShared,
                        burst5hDetail: burstDetail,
                        singleText: text,
                        statusRemainingPercent: burst.remainingPercent
                    )
                }
                let fallbackStr = pool.sharingArchitecture == .independentWeeklyOnly ? "∞" : "—"
                return ProviderSummaryTokens(
                    provider: snapshot.provider,
                    poolId: pool.id,
                    tag: tag,
                    weekly7dText: nil,
                    weekly7dRemaining: nil,
                    weekly7dResetText: nil,
                    burst5hText: fallbackStr,
                    burst5hRemaining: nil,
                    burst5hIsShared: isShared,
                    burst5hDetail: burstDetail,
                    singleText: fallbackStr,
                    statusRemainingPercent: primary.remainingPercent
                )

            case .weeklyOnly:
                let isWeekly = primary.windowKind == .weekly7d
                let activeReset = isWeekly ? weeklyReset : nil
                let resetSuffix = activeReset.map { " (\($0))" } ?? ""
                let baseText = compactMenuBar
                    ? quotaDisplayMode.formatMenuBarPercent(remainingPercent: primary.remainingPercent)
                    : quotaDisplayMode.format(metric: primary, compact: true, language: language)
                let text = baseText + resetSuffix
                let percent = quotaDisplayMode.formatMenuBarPercent(remainingPercent: primary.remainingPercent)
                return ProviderSummaryTokens(
                    provider: snapshot.provider,
                    poolId: pool.id,
                    tag: tag,
                    weekly7dText: isWeekly ? percent : nil,
                    weekly7dRemaining: isWeekly ? primary.remainingPercent : nil,
                    weekly7dResetText: activeReset,
                    burst5hText: isWeekly ? nil : percent,
                    burst5hRemaining: isWeekly ? nil : primary.remainingPercent,
                    burst5hIsShared: isShared,
                    burst5hDetail: burstDetail,
                    singleText: text,
                    statusRemainingPercent: primary.remainingPercent
                )
            }
        }
    }

    /// Texto resumen de un proveedor con todos sus pools elegidos, más el menor porcentaje disponible entre ellos.
    public func formatProviderSummary(
        snapshot: ProviderQuotaSnapshot,
        compactMenuBar: Bool
    ) -> (text: String, statusRemainingPercent: Double)? {
        let tokens = summaryTokens(for: snapshot, compactMenuBar: compactMenuBar)
        guard let lowest = tokens.map(\.statusRemainingPercent).min() else { return nil }
        return (tokens.map(\.taggedText).joined(separator: " "), lowest)
    }
}

@MainActor
public final class PreferencesStore: ObservableObject {
    public static let shared = PreferencesStore()

    @Published public var data: QuotaPreferencesData {
        didSet {
            save()
        }
    }

    private nonisolated static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("AIQuota", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("preferences.json")
    }

    private nonisolated static var widgetContainerFileURL: URL {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let dir = home.appendingPathComponent(
            "Library/Containers/com.lhbelfanti.AIQuota.WidgetExtension/Data/Library/Application Support/AIQuota",
            isDirectory: true
        )
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("preferences.json")
    }

    public init() {
        var loaded = Self.loadFromDisk() ?? QuotaPreferencesData()
        loaded.launchAtLogin = LaunchAtLoginManager.isEnabled()
        self.data = loaded
        self.save()
    }

    public nonisolated static func loadFromDisk() -> QuotaPreferencesData? {
        if let raw = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(QuotaPreferencesData.self, from: raw) {
            return decoded
        }
        if let raw = try? Data(contentsOf: widgetContainerFileURL),
           let decoded = try? JSONDecoder().decode(QuotaPreferencesData.self, from: raw) {
            return decoded
        }
        return nil
    }

    public func isProviderVisible(_ kind: AIProviderKind) -> Bool {
        data.visibleProviders.contains(kind)
    }

    public func setProviderVisible(_ kind: AIProviderKind, visible: Bool) {
        var list = data.visibleProviders
        if visible {
            if !list.contains(kind) {
                list.append(kind)
            }
        } else if list.count > 1 {
            list.removeAll { $0 == kind }
        }
        data.visibleProviders = AIProviderKind.allCases.filter { list.contains($0) }
    }

    public func isMenuBarProviderEnabled(_ kind: AIProviderKind) -> Bool {
        data.menuBarProviders.contains(kind)
    }

    public func setMenuBarProviderEnabled(_ kind: AIProviderKind, enabled: Bool) {
        var list = data.menuBarProviders
        if enabled {
            if !list.contains(kind) {
                list.append(kind)
            }
        } else {
            list.removeAll { $0 == kind }
        }
        data.menuBarProviders = AIProviderKind.allCases.filter { list.contains($0) }
    }

    public func isMenuBarPoolSelected(_ poolId: String, for provider: AIProviderKind) -> Bool {
        data.menuBarPoolIds(for: provider).contains(poolId)
    }

    public func setMenuBarPool(_ poolId: String, for provider: AIProviderKind, selected: Bool, validPoolIds: [String]? = nil) {
        var ids = data.menuBarPoolIds(for: provider)
        if let validPoolIds {
            let filtered = validPoolIds.filter(ids.contains)
            ids = filtered.isEmpty ? Array(validPoolIds.prefix(1)) : filtered
        }
        if selected {
            if !ids.contains(poolId) {
                ids.append(poolId)
            }
        } else if ids.count > 1 {
            ids.removeAll { $0 == poolId }
        }
        data.menuBarPoolsByProvider[provider.rawValue] = ids
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        LaunchAtLoginManager.setEnabled(enabled)
        data.launchAtLogin = LaunchAtLoginManager.isEnabled()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let encoded = try? encoder.encode(data) {
            try? encoded.write(to: Self.fileURL, options: .atomic)
            let widgetURL = Self.widgetContainerFileURL
            if widgetURL.path != Self.fileURL.path {
                try? encoded.write(to: widgetURL, options: .atomic)
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

public enum LaunchAtLoginManager {
    public static let agentLabel = "com.lhbelfanti.AIQuota"

    public static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(agentLabel).plist")
    }

    public static func isEnabled() -> Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    public static func setEnabled(_ enabled: Bool) {
        let fm = FileManager.default
        if enabled {
            let launchAgentsDir = plistURL.deletingLastPathComponent()
            try? fm.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)

            let executablePath = resolveAppExecutablePath()
            let plistDict: [String: Any] = [
                "Label": agentLabel,
                "ProgramArguments": [executablePath],
                "RunAtLoad": true,
                "KeepAlive": false,
                "ProcessType": "Interactive"
            ]
            if let data = try? PropertyListSerialization.data(
                fromPropertyList: plistDict,
                format: .xml,
                options: 0
            ) {
                try? data.write(to: plistURL, options: .atomic)
            }
        } else {
            try? fm.removeItem(at: plistURL)
        }
    }

    private static func resolveAppExecutablePath() -> String {
        let bundlePath = Bundle.main.bundlePath
        if bundlePath.hasSuffix(".app"),
           let execPath = Bundle.main.executablePath {
            return execPath
        }
        return CommandLine.arguments.first ?? "/Applications/AIQuota.app/Contents/MacOS/AIQuotaApp"
    }
}
