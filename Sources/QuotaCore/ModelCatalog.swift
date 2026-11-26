import Foundation

/// Definición de un Pool de cuota: qué modelos agrupa y cómo se lo reconoce en las respuestas de cada API.
public struct PoolDefinition: Identifiable, Equatable, Sendable {
    public let id: String
    public let provider: AIProviderKind
    public let category: QuotaPoolCategory
    public let sharingArchitecture: PoolSharingArchitecture
    /// Nombre corto para etiquetas y opciones de configuración.
    public let shortName: String
    /// Modelos que consumen de este pool (se muestran como subtítulo).
    public let models: [String]
    public let scopeDescription: String?
    /// Etiqueta en la barra superior cuando se muestra más de un pool del mismo proveedor (nil = sin etiqueta).
    public let menuBarTag: String?
    /// Textos que identifican al pool en ids, labels o nombres de grupo devueltos por la API.
    public let matchKeywords: [String]
    /// Claves de modelo de la API cuya cuota representa al pool, en orden de preferencia.
    public let apiModelKeys: [String]

    public init(
        id: String,
        provider: AIProviderKind,
        category: QuotaPoolCategory,
        shortName: String,
        models: [String],
        scopeDescription: String? = nil,
        sharingArchitecture: PoolSharingArchitecture = .standardDual,
        menuBarTag: String? = nil,
        matchKeywords: [String] = [],
        apiModelKeys: [String] = []
    ) {
        self.id = id
        self.provider = provider
        self.category = category
        self.sharingArchitecture = sharingArchitecture
        self.shortName = shortName
        self.models = models
        self.scopeDescription = scopeDescription
        self.menuBarTag = menuBarTag
        self.matchKeywords = matchKeywords
        self.apiModelKeys = apiModelKeys
    }

    public var subtitle: String { scopeDescription ?? models.joined(separator: " · ") }

    public func matches(_ text: String) -> Bool {
        let lower = text.lowercased()
        return matchKeywords.contains { lower.contains($0) }
    }

    public func metric(
        id: String,
        window: QuotaWindowKind,
        usedPercent: Double,
        resetsAt: Date? = nil,
        detail: String? = nil,
        weeklyAllowancePercentOfGeneral: Double? = nil,
        weeklyUsedPercentOfGeneral: Double? = nil
    ) -> QuotaMetric {
        let suffix: String
        switch window {
        case .burst5h: suffix = " (5h)"
        case .weekly7d: suffix = " (7d)"
        case .custom: suffix = ""
        }
        return QuotaMetric(
            id: id,
            label: shortName + suffix,
            usedPercent: usedPercent,
            resetsAt: resetsAt,
            detail: detail,
            poolId: self.id,
            poolTitle: L10n.poolCategoryTitle(category, .es),
            poolSubtitle: subtitle,
            poolCategory: category,
            windowKind: window,
            menuBarTag: self.menuBarTag,
            weeklyAllowancePercentOfGeneral: weeklyAllowancePercentOfGeneral,
            weeklyUsedPercentOfGeneral: weeklyUsedPercentOfGeneral
        )
    }
}

/// Única fuente de verdad de pools y modelos. Si un proveedor cambia sus modelos, se edita solo esta lista.
public enum ModelCatalog {
    public static let pools: [PoolDefinition] = [
        // Claude
        PoolDefinition(
            id: "claude-general",
            provider: .claude,
            category: .core,
            shortName: "Sonnet · Haiku · Opus",
            models: ["Claude Sonnet", "Claude Haiku", "Claude Opus (base)"]
        ),
        PoolDefinition(
            id: "claude-fable",
            provider: .claude,
            category: .dedicated,
            shortName: "Fable",
            models: ["Claude Fable"],
            sharingArchitecture: .shared5hAndScopedWeekly,
            menuBarTag: "F"
        ),

        // Codex
        PoolDefinition(
            id: "codex-general",
            provider: .codex,
            category: .core,
            shortName: "Codex",
            models: [],
            scopeDescription: "Shared usage across Codex models"
        ),
        PoolDefinition(
            id: "codex-review",
            provider: .codex,
            category: .dedicated,
            shortName: "Code Review",
            models: [],
            scopeDescription: "GitHub pull request reviews",
            sharingArchitecture: .independentWeeklyOnly,
            menuBarTag: "CR",
            matchKeywords: ["codex-review"]
        ),

        // Gemini / Antigravity (fallback cuando aún no hay snapshot autenticado; en vivo se adapta desde la API)
        PoolDefinition(
            id: "agy-gemini",
            provider: .gemini,
            category: .core,
            shortName: "Gemini Models",
            models: ["Gemini 4 Neon", "Gemini 4 Carbon", "Gemini 4 Argon", "Gemini 4 Hydrogen", "Gemini 3.8 Flash"]
        ),
        PoolDefinition(
            id: "agy-3p",
            provider: .gemini,
            category: .partner,
            shortName: "Claude 5.5 · GPT-OSS 120B",
            models: ["Claude Opus 5.5", "Claude Sonnet 5.5", "GPT-OSS 120B"],
            menuBarTag: "3P"
        )
    ]

    public static func pools(for provider: AIProviderKind) -> [PoolDefinition] {
        pools.filter { $0.provider == provider }
    }

    public static func selectablePools(for snapshot: ProviderQuotaSnapshot) -> [PoolDefinition] {
        if snapshot.provider == .codex {
            let definitions = pools(for: .codex)
            let reportedIds = Set(snapshot.metrics.map(\.poolId))
            return definitions.filter { $0.category == .core || reportedIds.contains($0.id) }
        }

        let reportedPools = snapshot.pools
        if snapshot.authState == .authenticated && !reportedPools.isEmpty {
            return reportedPools.map { group in
                let catalogPool = pool(id: group.id)
                let shortName: String
                if snapshot.provider == .gemini {
                    let metricLabel = (group.weekly7dMetric ?? group.burst5hMetric ?? group.otherMetrics.first)?.label ?? ""
                    let cleanLabel = metricLabel
                        .replacingOccurrences(of: " (5h)", with: "")
                        .replacingOccurrences(of: " (7d)", with: "")
                    shortName = cleanLabel.isEmpty ? (catalogPool?.shortName ?? group.title) : cleanLabel
                } else {
                    shortName = catalogPool?.shortName ?? group.subtitle ?? group.title
                }
                return PoolDefinition(
                    id: group.id,
                    provider: snapshot.provider,
                    category: group.category,
                    shortName: shortName,
                    models: catalogPool?.models ?? [],
                    scopeDescription: group.subtitle ?? catalogPool?.scopeDescription,
                    sharingArchitecture: group.sharingArchitecture,
                    menuBarTag: group.menuBarTag ?? catalogPool?.menuBarTag
                )
            }
        }
        return pools(for: snapshot.provider)
    }

    public static func pool(id: String) -> PoolDefinition? {
        pools.first { $0.id == id }
    }

    /// Claude informa límites por modelo de forma dinámica: si el modelo no está en el catálogo se arma un pool exclusivo genérico.
    public static func claudeScopedPool(named modelName: String) -> PoolDefinition {
        let id = "claude-\(modelName.lowercased())"
        return pool(id: id) ?? PoolDefinition(
            id: id,
            provider: .claude,
            category: .dedicated,
            shortName: modelName,
            models: ["Claude \(modelName)"],
            sharingArchitecture: .shared5hAndScopedWeekly,
            menuBarTag: String(modelName.prefix(1))
        )
    }
}
