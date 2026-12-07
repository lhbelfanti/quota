import Foundation

public struct GeminiProviderClient: Sendable {
    // Optional OAuth client configuration via environment variables (or read dynamically from local `agy` / `gemini` CLI installations)
    public static var oauthClientID: String? {
        ProcessInfo.processInfo.environment["AIQUOTA_GOOGLE_CLIENT_ID"]
    }
    public static var oauthClientSecret: String? {
        ProcessInfo.processInfo.environment["AIQUOTA_GOOGLE_CLIENT_SECRET"]
    }
    public static let oauthScopes = [
        "https://www.googleapis.com/auth/cloud-platform",
        "https://www.googleapis.com/auth/userinfo.email",
        "https://www.googleapis.com/auth/userinfo.profile"
    ]

    public static let antigravityUserAgent = "antigravity/cli/1.5.8 (aidev_client; os_type=darwin; arch=amd64; cl=1020628950; auth_method=consumer)"
    public static let antigravityBaseURL = "https://daily-cloudcode-pa.googleapis.com/v1internal"
    public static let defaultAntigravityProject = "aicode-consumers"

    public init() {}

    public struct StoredOAuthCreds: Codable, Sendable {
        public var access_token: String?
        public var refresh_token: String?
        public var token_type: String?
        public var scope: String?
        public var expiry_date: Double?
        public var email: String?

        public init(
            access_token: String? = nil,
            refresh_token: String? = nil,
            token_type: String? = nil,
            scope: String? = nil,
            expiry_date: Double? = nil,
            email: String? = nil
        ) {
            self.access_token = access_token
            self.refresh_token = refresh_token
            self.token_type = token_type
            self.scope = scope
            self.expiry_date = expiry_date
            self.email = email
        }
    }

    private struct AntigravityKeyringPayload: Codable {
        struct TokenData: Codable {
            let access_token: String?
            let refresh_token: String?
            let token_type: String?
            let expiry: String?
        }
        let auth_method: String?
        let id_token_email: String?
        let token: TokenData?
    }

    private struct KeychainMCPWrapper: Codable {
        struct TokenObj: Codable {
            let accessToken: String?
            let refreshToken: String?
            let tokenType: String?
            let scope: String?
            let expiresAt: Double?
        }
        let serverName: String?
        let token: TokenObj?
    }

    private struct GoogleAccountsFile: Codable {
        var active: String?
        var old: [String]?
    }

    public struct LoadCodeAssistResponse: Decodable, Sendable {
        public struct Tier: Decodable, Sendable {
            public struct Credit: Decodable, Sendable {
                public let creditType: String?
                public let creditAmount: String?
            }
            public let id: String?
            public let name: String?
            public let availableCredits: [Credit]?
        }
        public let currentTier: Tier?
        public let paidTier: Tier?
        public let cloudaicompanionProject: String?
    }

    public struct FetchAvailableModelsResponse: Decodable, Sendable {
        public struct ModelEntry: Decodable, Sendable {
            public struct QuotaInfo: Decodable, Sendable {
                public let remainingFraction: Double?
                public let resetTime: String?
            }
            public let displayName: String?
            public let quotaInfo: QuotaInfo?
            public let recommended: Bool?
            public let modelProvider: String?
        }
        public let models: [String: ModelEntry]?
    }

    public struct RetrieveUserQuotaResponse: Decodable, Sendable {
        public struct BucketInfo: Decodable, Sendable {
            public let remainingAmount: String?
            public let remainingFraction: Double?
            public let resetTime: String?
            public let tokenType: String?
            public let modelId: String?
        }
        public let buckets: [BucketInfo]?
    }

    public struct RetrieveUserQuotaSummaryResponse: Decodable, Sendable {
        public struct QuotaGroup: Decodable, Sendable {
            public struct SummaryBucket: Decodable, Sendable {
                public let bucketId: String?
                public let displayName: String?
                public let window: String?
                public let resetTime: String?
                public let description: String?
                public let remainingFraction: Double?

                public init(
                    bucketId: String? = nil,
                    displayName: String? = nil,
                    window: String? = nil,
                    resetTime: String? = nil,
                    description: String? = nil,
                    remainingFraction: Double? = nil
                ) {
                    self.bucketId = bucketId
                    self.displayName = displayName
                    self.window = window
                    self.resetTime = resetTime
                    self.description = description
                    self.remainingFraction = remainingFraction
                }
            }
            public let buckets: [SummaryBucket]?
            public let displayName: String?
            public let description: String?

            public init(
                buckets: [SummaryBucket]? = nil,
                displayName: String? = nil,
                description: String? = nil
            ) {
                self.buckets = buckets
                self.displayName = displayName
                self.description = description
            }
        }
        public let groups: [QuotaGroup]?
        public let description: String?

        public init(groups: [QuotaGroup]? = nil, description: String? = nil) {
            self.groups = groups
            self.description = description
        }
    }

    public func fetchSnapshot() async -> ProviderQuotaSnapshot {
        let fallbackEmail = readAccountEmail()
        guard var creds = readCredentials(),
              let rawToken = creds.access_token,
              !rawToken.isEmpty else {
            return ProviderQuotaSnapshot(
                provider: .gemini,
                authState: .unauthenticated,
                accountLabel: fallbackEmail
            )
        }

        let email = creds.email ?? fallbackEmail

        do {
            // Refresh token if expired or expiring within 60s
            let activeToken: String
            if let expiry = creds.expiry_date,
               Date().timeIntervalSince1970 * 1000 >= (expiry - 60_000),
               let refreshToken = creds.refresh_token {
                if let refreshed = try? await refreshAccessToken(refreshToken: refreshToken),
                   let newToken = refreshed.access_token {
                    creds.access_token = newToken
                    if let exp = refreshed.expiry_date {
                        creds.expiry_date = exp
                    }
                    activeToken = newToken
                } else {
                    activeToken = rawToken
                }
            } else {
                activeToken = rawToken
            }

            let resolvedEmail: String?
            if let email, !email.isEmpty {
                resolvedEmail = email
            } else {
                resolvedEmail = try? await Self.fetchUserEmail(accessToken: activeToken)
                if let resolvedEmail {
                    Self.saveAccountEmail(resolvedEmail)
                }
            }

            async let codeAssistTask = try? loadCodeAssist(accessToken: activeToken)
            async let summaryTask = try? retrieveUserQuotaSummary(
                accessToken: activeToken
            )
            async let modelsTask = fetchAvailableModels(
                accessToken: activeToken
            )

            let codeAssist = await codeAssistTask
            let quotaSummary = await summaryTask
            let modelsResponse = try await modelsTask

            let rawTier = codeAssist?.paidTier?.name
                ?? codeAssist?.currentTier?.name
                ?? codeAssist?.currentTier?.id
                ?? "ANTIGRAVITY"
            let tierName: String
            if rawTier.lowercased().contains("google ai pro") {
                tierName = "AI PRO"
            } else if rawTier.lowercased().contains("ultra") {
                tierName = "AI ULTRA"
            } else {
                tierName = rawTier.uppercased()
            }

            var metrics = Self.parseAntigravityMetrics(
                summary: quotaSummary,
                modelsResponse: modelsResponse
            )

            if metrics.isEmpty, let projectId = codeAssist?.cloudaicompanionProject, !projectId.isEmpty {
                if let quota = try? await retrieveUserQuota(accessToken: activeToken, projectId: projectId) {
                    metrics = Self.parseMetrics(from: quota)
                }
            }

            var extraParts: [String] = []
            if let credits = codeAssist?.paidTier?.availableCredits?.first(where: { $0.creditType == "GOOGLE_ONE_AI" })?.creditAmount {
                extraParts.append("Créditos AI: \(credits)")
            }

            return ProviderQuotaSnapshot(
                provider: .gemini,
                authState: .authenticated,
                accountLabel: resolvedEmail ?? "Antigravity OAuth",
                planTier: tierName,
                metrics: metrics,
                extraInfo: extraParts.isEmpty ? nil : extraParts.joined(separator: " · ")
            )
        } catch let error as QuotaFetchError {
            if case .unauthorized = error {
                return ProviderQuotaSnapshot(
                    provider: .gemini,
                    authState: .expired,
                    accountLabel: email,
                    errorMessage: "Sesión de Antigravity/Gemini expirada. Ejecutá `agy` o reconectá."
                )
            }
            return ProviderQuotaSnapshot(
                provider: .gemini,
                authState: .error,
                accountLabel: email,
                errorMessage: error.localizedDescription
            )
        } catch {
            return ProviderQuotaSnapshot(
                provider: .gemini,
                authState: .error,
                accountLabel: email,
                errorMessage: error.localizedDescription
            )
        }
    }

    private static func usedPercent(fromRemainingFraction fraction: Double) -> Double {
        100.0 - min(max(fraction * 100.0, 0.0), 100.0)
    }

    public static func parseAntigravityMetrics(
        summary: RetrieveUserQuotaSummaryResponse?,
        modelsResponse: FetchAvailableModelsResponse
    ) -> [QuotaMetric] {
        guard let groups = summary?.groups, !groups.isEmpty else {
            return parseAvailableModelsMetrics(from: modelsResponse)
        }

        let models = modelsResponse.models ?? [:]
        var usedPoolIds: Set<String> = []
        var groupedMetrics: [(category: QuotaPoolCategory, metrics: [QuotaMetric])] = []

        for group in groups {
            let validBuckets = (group.buckets ?? []).filter { $0.remainingFraction != nil }
            guard !validBuckets.isEmpty else { continue }

            let pool = dynamicPoolDefinition(
                for: group,
                buckets: validBuckets,
                models: models,
                usedPoolIds: &usedPoolIds
            )

            var poolMetrics: [QuotaMetric] = []
            var otherMetrics: [QuotaMetric] = []

            for bucket in validBuckets {
                guard let fraction = bucket.remainingFraction else { continue }
                let usedPct = usedPercent(fromRemainingFraction: fraction)
                let resetDate = parseISO8601(bucket.resetTime)
                let bId = bucket.bucketId ?? ""

                let window = inferredWindowKind(for: bucket, category: pool.category)
                if let window {
                    let windowKey = window == .burst5h ? "5h" : "weekly"
                    poolMetrics.append(
                        pool.metric(
                            id: "\(pool.id)-\(windowKey)",
                            window: window,
                            usedPercent: usedPct,
                            resetsAt: resetDate,
                            detail: bucket.description ?? group.description
                        )
                    )
                } else {
                    otherMetrics.append(
                        QuotaMetric(
                            id: "agy-\(bId.isEmpty ? UUID().uuidString : bId)",
                            label: bucket.displayName ?? group.displayName ?? bId,
                            usedPercent: usedPct,
                            resetsAt: resetDate,
                            detail: bucket.description ?? group.description,
                            poolId: pool.id,
                            poolTitle: L10n.poolCategoryTitle(pool.category, .es),
                            poolSubtitle: pool.subtitle,
                            poolCategory: pool.category,
                            windowKind: .custom,
                            menuBarTag: pool.menuBarTag
                        )
                    )
                }
            }

            let ordered = poolMetrics.sorted { $0.windowKind == .burst5h && $1.windowKind != .burst5h } + otherMetrics
            if !ordered.isEmpty {
                groupedMetrics.append((pool.category, ordered))
            }
        }

        if groupedMetrics.isEmpty {
            return parseAvailableModelsMetrics(from: modelsResponse)
        }

        // Orden estable: Pool General (.core) -> Pools Exclusivos (.dedicated) -> Partners (.partner)
        return groupedMetrics
            .enumerated()
            .sorted { lhs, rhs in
                if lhs.element.category.sortOrder != rhs.element.category.sortOrder {
                    return lhs.element.category.sortOrder < rhs.element.category.sortOrder
                }
                return lhs.offset < rhs.offset
            }
            .flatMap(\.element.metrics)
    }

    public static func parseAvailableModelsMetrics(from response: FetchAvailableModelsResponse) -> [QuotaMetric] {
        guard let models = response.models, !models.isEmpty else { return [] }

        struct ModelBucketEntry {
            let key: String
            let displayName: String
            let fraction: Double
            let resetTime: String?
            let isPartner: Bool
        }

        var entries: [ModelBucketEntry] = []
        for (key, entry) in models.sorted(by: { $0.key < $1.key }) {
            guard let fraction = entry.quotaInfo?.remainingFraction else { continue }
            let isPartner = isPartnerModel(key: key, entry: entry)
            let isGoogle = entry.modelProvider == "MODEL_PROVIDER_GOOGLE" || key.hasPrefix("gemini-")
            guard isPartner || isGoogle else { continue }
            // Ignorar entradas internas sin nombre ni reset (ej. tab_flash_lite_preview)
            if entry.displayName == nil && entry.quotaInfo?.resetTime == nil {
                continue
            }
            let cleanName = cleanModelDisplayName(entry.displayName ?? formatModelName(key))
            entries.append(
                ModelBucketEntry(
                    key: key,
                    displayName: cleanName,
                    fraction: fraction,
                    resetTime: entry.quotaInfo?.resetTime,
                    isPartner: isPartner
                )
            )
        }

        guard !entries.isEmpty else { return [] }

        struct SignatureKey: Hashable {
            let isPartner: Bool
            let fractionKey: String
            let resetTime: String
        }

        var groupOrder: [SignatureKey] = []
        var grouped: [SignatureKey: [ModelBucketEntry]] = [:]
        for item in entries {
            let sig = SignatureKey(
                isPartner: item.isPartner,
                fractionKey: String(format: "%.4f", item.fraction),
                resetTime: item.resetTime ?? ""
            )
            if grouped[sig] == nil {
                groupOrder.append(sig)
                grouped[sig] = []
            }
            grouped[sig]?.append(item)
        }

        // Identificar el grupo Google más numeroso (o con modelos core) como Pool General (.core)
        let googleGroups = groupOrder.filter { !$0.isPartner }
        let coreSignature = googleGroups.max { lhs, rhs in
            let lCount = grouped[lhs]?.count ?? 0
            let rCount = grouped[rhs]?.count ?? 0
            if lCount != rCount { return lCount < rCount }
            return lhs.fractionKey < rhs.fractionKey
        }

        var metrics: [QuotaMetric] = []
        var usedPoolIds: Set<String> = []

        for sig in groupOrder {
            guard let items = grouped[sig], let first = items.first else { continue }
            let uniqueNames = deduplicatedStrings(items.map(\.displayName))
            let resetDate = parseISO8601(first.resetTime)
            let usedPct = usedPercent(fromRemainingFraction: first.fraction)

            let category: QuotaPoolCategory
            let poolId: String
            let shortName: String
            let menuBarTag: String?

            if sig.isPartner {
                category = .partner
                poolId = uniquePoolId("agy-3p", used: &usedPoolIds)
                shortName = conciseShortName(models: uniqueNames, fallback: "Claude · GPT")
                menuBarTag = "3P"
            } else if sig == coreSignature {
                category = .core
                poolId = uniquePoolId("agy-gemini", used: &usedPoolIds)
                shortName = conciseShortName(models: uniqueNames, fallback: "Gemini")
                menuBarTag = nil
            } else {
                category = .dedicated
                let baseName = uniqueNames.first ?? first.key
                let baseId = baseName.lowercased().contains("argon") ? "agy-argon" : "agy-\(slugify(baseName))"
                poolId = uniquePoolId(baseId, used: &usedPoolIds)
                shortName = conciseShortName(models: uniqueNames, fallback: baseName)
                menuBarTag = makeMenuBarTag(from: baseName)
            }

            let window: QuotaWindowKind = (category == .dedicated && isWeeklyResetHorizon(resetDate)) ? .weekly7d : .burst5h
            let pool = PoolDefinition(
                id: poolId,
                provider: .gemini,
                category: category,
                shortName: shortName,
                models: uniqueNames,
                sharingArchitecture: window == .weekly7d && category == .dedicated ? .independentWeeklyOnly : .standardDual,
                menuBarTag: menuBarTag
            )

            metrics.append(
                pool.metric(
                    id: "\(pool.id)-\(window == .weekly7d ? "weekly" : "5h")",
                    window: window,
                    usedPercent: usedPct,
                    resetsAt: resetDate
                )
            )
        }

        return metrics.sorted { $0.poolCategory.sortOrder < $1.poolCategory.sortOrder }
    }

    private static func dynamicPoolDefinition(
        for group: RetrieveUserQuotaSummaryResponse.QuotaGroup,
        buckets: [RetrieveUserQuotaSummaryResponse.QuotaGroup.SummaryBucket],
        models: [String: FetchAvailableModelsResponse.ModelEntry],
        usedPoolIds: inout Set<String>
    ) -> PoolDefinition {
        let bucketIds = buckets.compactMap { $0.bucketId?.lowercased() }
        let groupTitle = (group.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let combinedText = ([groupTitle, group.description ?? ""] + bucketIds)
            .joined(separator: " ")
            .lowercased()

        let isPartner = bucketIds.contains { $0.hasPrefix("3p") }
            || combinedText.contains("claude")
            || combinedText.contains("gpt")
            || combinedText.contains("openai")
            || combinedText.contains("anthropic")
            || combinedText.contains("partner")

        let isCore = !isPartner && (
            bucketIds.contains { $0 == "gemini-weekly" || $0 == "gemini-5h" }
                || groupTitle.lowercased() == "gemini models"
                || groupTitle.lowercased() == "gemini"
        )

        let category: QuotaPoolCategory
        let basePoolId: String
        let defaultTag: String?

        if isPartner {
            category = .partner
            basePoolId = "agy-3p"
            defaultTag = "3P"
        } else if isCore {
            category = .core
            basePoolId = "agy-gemini"
            defaultTag = nil
        } else {
            category = .dedicated
            if combinedText.contains("argon") {
                basePoolId = "agy-argon"
                defaultTag = "Ar"
            } else {
                let rawSlug = slugify(groupTitle.isEmpty ? (bucketIds.first ?? "dedicated") : groupTitle)
                basePoolId = "agy-\(rawSlug)"
                defaultTag = makeMenuBarTag(from: groupTitle.isEmpty ? (bucketIds.first ?? "EX") : groupTitle)
            }
        }

        let poolId = uniquePoolId(basePoolId, used: &usedPoolIds)
        var parsedModels = extractModels(fromDescription: group.description)
        if parsedModels.isEmpty {
            parsedModels = fallbackModelsFromAvailableModels(
                models,
                isPartner: isPartner,
                groupTitle: groupTitle
            )
        }
        if parsedModels.isEmpty && !groupTitle.isEmpty {
            parsedModels = [groupTitle]
        }

        let hasBurst = buckets.contains { inferredWindowKind(for: $0, category: category) == .burst5h }
        let hasWeekly = buckets.contains { inferredWindowKind(for: $0, category: category) == .weekly7d }
        let sharingArchitecture: PoolSharingArchitecture = (!hasBurst && hasWeekly && category == .dedicated)
            ? .independentWeeklyOnly
            : .standardDual

        let shortName = conciseShortName(
            models: parsedModels,
            fallback: groupTitle.isEmpty ? poolId : groupTitle
        )

        return PoolDefinition(
            id: poolId,
            provider: .gemini,
            category: category,
            shortName: shortName,
            models: parsedModels,
            sharingArchitecture: sharingArchitecture,
            menuBarTag: defaultTag
        )
    }

    private static func inferredWindowKind(
        for bucket: RetrieveUserQuotaSummaryResponse.QuotaGroup.SummaryBucket,
        category: QuotaPoolCategory
    ) -> QuotaWindowKind? {
        switch bucket.window?.lowercased() {
        case "5h":
            return .burst5h
        case "weekly":
            return .weekly7d
        default:
            let text = [bucket.bucketId, bucket.displayName]
                .compactMap { $0?.lowercased() }
                .joined(separator: " ")
            if text.contains("5h") || text.contains("five hour") {
                return .burst5h
            }
            if text.contains("weekly") || text.contains("7d") {
                return .weekly7d
            }
            return category == .dedicated ? .weekly7d : nil
        }
    }

    private static func extractModels(fromDescription description: String?) -> [String] {
        guard let description, !description.isEmpty else { return [] }
        let prefix = "models within this group:"
        guard let range = description.range(of: prefix, options: .caseInsensitive) else { return [] }
        var listPart = String(description[range.upperBound...])
        if let sentenceEnd = listPart.range(of: #"\.\s+|\n"#, options: .regularExpression) {
            listPart = String(listPart[..<sentenceEnd.lowerBound])
        }
        listPart = listPart.trimmingCharacters(in: .whitespacesAndNewlines)
        if listPart.hasSuffix(".") {
            listPart = String(listPart.dropLast())
        }
        let items = listPart
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return deduplicatedStrings(items)
    }

    private static func fallbackModelsFromAvailableModels(
        _ models: [String: FetchAvailableModelsResponse.ModelEntry],
        isPartner: Bool,
        groupTitle: String
    ) -> [String] {
        let filtered = models
            .sorted { $0.key < $1.key }
            .compactMap { key, entry -> String? in
                guard entry.quotaInfo?.remainingFraction != nil else { return nil }
                let partner = isPartnerModel(key: key, entry: entry)
                guard partner == isPartner else { return nil }
                guard let displayName = entry.displayName, !displayName.isEmpty else { return nil }
                return cleanModelDisplayName(displayName)
            }
        let unique = deduplicatedStrings(filtered)
        let lowerTitle = groupTitle.lowercased()
        let isGenericGroupTitle = lowerTitle.isEmpty
            || lowerTitle == "gemini models"
            || lowerTitle == "gemini"
            || lowerTitle.contains("claude and gpt")
        if isGenericGroupTitle {
            return unique
        }
        return unique.filter { lowerTitle.contains($0.lowercased()) || $0.lowercased().contains(lowerTitle) }
    }

    private static func isPartnerModel(key: String, entry: FetchAvailableModelsResponse.ModelEntry) -> Bool {
        let lowerKey = key.lowercased()
        if lowerKey.hasPrefix("claude-") || lowerKey.hasPrefix("gpt-") {
            return true
        }
        if let provider = entry.modelProvider, provider != "MODEL_PROVIDER_GOOGLE" {
            return true
        }
        return false
    }

    private static func cleanModelDisplayName(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" (Low)", " (Medium)", " (High)", " (XHigh)"] {
            if cleaned.hasSuffix(suffix) {
                cleaned = String(cleaned.dropLast(suffix.count))
            }
        }
        return cleaned
    }

    private static func conciseShortName(models: [String], fallback: String) -> String {
        guard !models.isEmpty else { return fallback }
        if models.count <= 3 {
            return models.joined(separator: " · ")
        }
        // Para grupos con muchos modelos (ej. Gemini Models), mostrar los principales sin saturar la opción de Settings.
        let primary = models.filter { !$0.lowercased().hasPrefix("orchestrator") }
        let selected = primary.isEmpty ? models : primary
        if selected.count <= 3 {
            return selected.joined(separator: " · ")
        }
        return selected.prefix(3).joined(separator: " · ") + " +\(selected.count - 3)"
    }

    private static func deduplicatedStrings(_ items: [String]) -> [String] {
        var seen: Set<String> = []
        return items.filter { seen.insert($0).inserted }
    }

    private static func uniquePoolId(_ base: String, used: inout Set<String>) -> String {
        if used.insert(base).inserted {
            return base
        }
        var suffix = 2
        while !used.insert("\(base)-\(suffix)").inserted {
            suffix += 1
        }
        return "\(base)-\(suffix)"
    }

    private static func slugify(_ raw: String) -> String {
        let lower = raw.lowercased()
        let allowed = lower.map { ch -> Character in
            (ch.isLetter || ch.isNumber) ? ch : "-"
        }
        let collapsed = String(allowed)
            .split(separator: "-")
            .joined(separator: "-")
        return collapsed.isEmpty ? "pool" : collapsed
    }

    private static func makeMenuBarTag(from title: String) -> String {
        let ignore: Set<String> = ["gemini", "models", "pool", "claude", "and", "gpt", "4", "3", "5"]
        let words = title
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { !ignore.contains($0.lowercased()) }
        let target = words.first ?? title.split { !$0.isLetter && !$0.isNumber }.map(String.init).first ?? "EX"
        let prefix = String(target.prefix(2))
        guard let first = prefix.first else { return "EX" }
        return String(first).uppercased() + prefix.dropFirst().lowercased()
    }

    private static func isWeeklyResetHorizon(_ date: Date?) -> Bool {
        guard let date else { return false }
        return date.timeIntervalSinceNow > 12 * 3600
    }

    public static func parseMetrics(from quota: RetrieveUserQuotaResponse) -> [QuotaMetric] {
        guard let buckets = quota.buckets, !buckets.isEmpty else { return [] }

        var grouped: [String: RetrieveUserQuotaResponse.BucketInfo] = [:]
        for bucket in buckets {
            guard bucket.remainingFraction != nil else { continue }
            let key = bucket.modelId ?? bucket.tokenType ?? "General"
            if let existing = grouped[key],
               let existingFrac = existing.remainingFraction,
               let newFrac = bucket.remainingFraction {
                if newFrac < existingFrac {
                    grouped[key] = bucket
                }
            } else {
                grouped[key] = bucket
            }
        }

        let sortedKeys = grouped.keys.sorted()
        var metrics: [QuotaMetric] = []
        for key in sortedKeys.prefix(4) {
            guard let bucket = grouped[key],
                  let remainingFraction = bucket.remainingFraction else { continue }
            let remainingPct = min(max(remainingFraction * 100.0, 0.0), 100.0)
            let usedPct = max(0.0, 100.0 - remainingPct)
            let resetDate = parseISO8601(bucket.resetTime)
            let cleanLabel = formatModelName(key)
            metrics.append(
                QuotaMetric(
                    id: "gemini-\(key)",
                    label: cleanLabel,
                    usedPercent: usedPct,
                    resetsAt: resetDate,
                    detail: bucket.remainingAmount.map { "\($0) restantes" }
                )
            )
        }

        return metrics
    }

    private static func formatModelName(_ raw: String) -> String {
        raw.replacingOccurrences(of: "models/", with: "")
            .replacingOccurrences(of: "-", with: " ")
            .capitalized
    }

    private func postAntigravity<T: Decodable>(
        endpoint: String,
        accessToken: String,
        body: Data,
        as type: T.Type
    ) async throws -> T {
        guard let url = URL(string: "\(Self.antigravityBaseURL):\(endpoint)") else {
            throw QuotaFetchError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.antigravityUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await QuotaHTTPClient.sendJSON(request, as: type)
    }

    private func loadCodeAssist(accessToken: String) async throws -> LoadCodeAssistResponse {
        let payload: [String: Any] = [
            "metadata": [
                "ideType": "ANTIGRAVITY",
                "platform": "DARWIN_AMD64",
                "pluginType": "GEMINI"
            ]
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        return try await postAntigravity(endpoint: "loadCodeAssist", accessToken: accessToken, body: body, as: LoadCodeAssistResponse.self)
    }

    private func fetchAvailableModels(
        accessToken: String,
        projectId: String? = nil
    ) async throws -> FetchAvailableModelsResponse {
        let body: Data
        if let projectId, !projectId.isEmpty {
            body = try JSONSerialization.data(withJSONObject: ["project": projectId])
        } else {
            body = Data("{}".utf8)
        }
        return try await postAntigravity(endpoint: "fetchAvailableModels", accessToken: accessToken, body: body, as: FetchAvailableModelsResponse.self)
    }

    private func retrieveUserQuotaSummary(
        accessToken: String,
        projectId: String? = nil
    ) async throws -> RetrieveUserQuotaSummaryResponse {
        let body: Data
        if let projectId, !projectId.isEmpty {
            body = try JSONSerialization.data(withJSONObject: ["project": projectId])
        } else {
            body = Data("{}".utf8)
        }
        return try await postAntigravity(endpoint: "retrieveUserQuotaSummary", accessToken: accessToken, body: body, as: RetrieveUserQuotaSummaryResponse.self)
    }

    private func retrieveUserQuota(accessToken: String, projectId: String) async throws -> RetrieveUserQuotaResponse {
        let body = try JSONSerialization.data(withJSONObject: ["project": projectId])
        return try await postAntigravity(endpoint: "retrieveUserQuota", accessToken: accessToken, body: body, as: RetrieveUserQuotaResponse.self)
    }

    public func refreshAccessToken(refreshToken: String) async throws -> StoredOAuthCreds {
        guard let url = URL(string: "https://oauth2.googleapis.com/token") else {
            throw QuotaFetchError.invalidURL
        }

        struct TokenRefreshResponse: Decodable {
            let access_token: String
            let expires_in: Double?
            let scope: String?
            let token_type: String?
        }

        var clientPairs: [(String, String)] = []
        if let envID = Self.oauthClientID, let envSecret = Self.oauthClientSecret, !envID.isEmpty, !envSecret.isEmpty {
            clientPairs.append((envID, envSecret))
        }
        clientPairs.append(contentsOf: Self.discoverLocalInstalledCLIClients())

        for (clientID, clientSecret) in clientPairs {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

            var comps = URLComponents()
            comps.queryItems = [
                URLQueryItem(name: "client_id", value: clientID),
                URLQueryItem(name: "client_secret", value: clientSecret),
                URLQueryItem(name: "refresh_token", value: refreshToken),
                URLQueryItem(name: "grant_type", value: "refresh_token")
            ]
            request.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let decoded = try? JSONDecoder().decode(TokenRefreshResponse.self, from: data) {
                let expiryMs = decoded.expires_in.map { (Date().timeIntervalSince1970 + $0) * 1000.0 }
                return StoredOAuthCreds(
                    access_token: decoded.access_token,
                    refresh_token: refreshToken,
                    token_type: decoded.token_type ?? "Bearer",
                    scope: decoded.scope,
                    expiry_date: expiryMs
                )
            }
        }

        throw QuotaFetchError.unauthorized
    }

    public static func fetchUserEmail(accessToken: String) async throws -> String? {
        guard let url = URL(string: "https://www.googleapis.com/oauth2/v2/userinfo") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }
        struct UserInfo: Decodable {
            let email: String?
        }
        return try? JSONDecoder().decode(UserInfo.self, from: data).email
    }

    public func readCredentials() -> StoredOAuthCreds? {
        let geminiDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini")
        return Self.readCredentials(
            in: geminiDir,
            keychainReader: { service, account in
                KeychainHelper.readGenericPassword(service: service, account: account)
            }
        )
    }

    public static func readCredentials(
        in geminiDirectory: URL,
        keychainReader: (String, String) -> String?,
        now: Date = Date()
    ) -> StoredOAuthCreds? {
        var candidates: [StoredOAuthCreds] = []

        // 1. Check current Antigravity CLI (`agy`) token file: ~/.gemini/antigravity-cli/antigravity-oauth-token
        let agyTokenURL = geminiDirectory.appendingPathComponent("antigravity-cli/antigravity-oauth-token")
        if let raw = try? String(contentsOf: agyTokenURL, encoding: .utf8),
           let creds = decodeAntigravityCredentials(from: raw) {
            candidates.append(creds)
        }

        // 2. Check legacy Antigravity (`agy`) Keychain entry: service="gemini", account="antigravity"
        if let raw = keychainReader("gemini", "antigravity"),
           let creds = decodeAntigravityCredentials(from: raw) {
            candidates.append(creds)
        }

        // 3. Check ~/.gemini/oauth_creds.json
        let fileURL = geminiDirectory.appendingPathComponent("oauth_creds.json")
        if let data = try? Data(contentsOf: fileURL),
           let creds = try? JSONDecoder().decode(StoredOAuthCreds.self, from: data),
           let token = creds.access_token,
           !token.isEmpty {
            candidates.append(creds)
        }

        // 4. Check Keychain "gemini-cli-oauth" (account "main-account")
        if let raw = keychainReader("gemini-cli-oauth", "main-account"),
           let data = raw.data(using: .utf8),
           let wrapper = try? JSONDecoder().decode(KeychainMCPWrapper.self, from: data),
           let token = wrapper.token,
           let accessToken = token.accessToken,
           !accessToken.isEmpty {
            candidates.append(
                StoredOAuthCreds(
                    access_token: accessToken,
                    refresh_token: token.refreshToken,
                    token_type: token.tokenType,
                    scope: token.scope,
                    expiry_date: token.expiresAt
                )
            )
        }

        return selectBestCredentials(from: candidates, now: now)
    }

    public static func decodeAntigravityCredentials(from raw: String) -> StoredOAuthCreds? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let prefix = "go-keyring-base64:"
        let payloadData: Data?
        if trimmed.hasPrefix(prefix) {
            let b64 = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            payloadData = Data(base64Encoded: b64)
        } else if trimmed.hasPrefix("{") {
            payloadData = trimmed.data(using: .utf8)
        } else {
            payloadData = Data(base64Encoded: trimmed)
        }

        guard let data = payloadData,
              let payload = try? JSONDecoder().decode(AntigravityKeyringPayload.self, from: data),
              let token = payload.token,
              let accessToken = token.access_token,
              !accessToken.isEmpty else {
            return nil
        }

        let expiryMs = parseISO8601(token.expiry).map { $0.timeIntervalSince1970 * 1000.0 }
        return StoredOAuthCreds(
            access_token: accessToken,
            refresh_token: token.refresh_token,
            token_type: token.token_type ?? "Bearer",
            expiry_date: expiryMs,
            email: payload.id_token_email
        )
    }

    private static func selectBestCredentials(from candidates: [StoredOAuthCreds], now: Date) -> StoredOAuthCreds? {
        guard !candidates.isEmpty else { return nil }
        let nowMs = now.timeIntervalSince1970 * 1000.0

        let unexpired = candidates.filter { ($0.expiry_date ?? -1) > nowMs }
        if let bestUnexpired = unexpired.max(by: { ($0.expiry_date ?? 0) < ($1.expiry_date ?? 0) }) {
            return bestUnexpired
        }

        if let unknownExpiry = candidates.first(where: { $0.expiry_date == nil }) {
            return unknownExpiry
        }

        return candidates.max(by: { ($0.expiry_date ?? -.infinity) < ($1.expiry_date ?? -.infinity) })
    }

    public static func saveCredentials(_ creds: StoredOAuthCreds, email: String? = nil) {
        let geminiDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini")
        try? FileManager.default.createDirectory(at: geminiDir, withIntermediateDirectories: true)

        let fileURL = geminiDir.appendingPathComponent("oauth_creds.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(creds) {
            try? data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        }

        if let email, !email.isEmpty {
            saveAccountEmail(email)
        }
    }

    public static func saveAccountEmail(_ email: String) {
        let accountsURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/google_accounts.json")
        var accounts = GoogleAccountsFile(active: email, old: [])
        if let existingData = try? Data(contentsOf: accountsURL),
           let existing = try? JSONDecoder().decode(GoogleAccountsFile.self, from: existingData) {
            var oldList = existing.old ?? []
            if let prev = existing.active, prev != email, !oldList.contains(prev) {
                oldList.append(prev)
            }
            accounts = GoogleAccountsFile(active: email, old: oldList)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(accounts) {
            try? data.write(to: accountsURL, options: .atomic)
        }
    }

    private func readAccountEmail() -> String? {
        let accountsURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/google_accounts.json")
        guard let data = try? Data(contentsOf: accountsURL),
              let decoded = try? JSONDecoder().decode(GoogleAccountsFile.self, from: data) else {
            return nil
        }
        return decoded.active ?? decoded.old?.first
    }

    private static func parseISO8601(_ raw: String?) -> Date? {
        QuotaDateUtils.parseISO8601(raw)
    }

    /// Reads OAuth client configuration dynamically from locally installed `gemini` CLI files on disk if present,
    /// avoiding any hardcoded OAuth client secrets in the repository.
    public static func discoverLocalInstalledCLIClients() -> [(String, String)] {
        var binaryPaths: [String] = []
        if let resolved = AuthController.resolveBinary(named: "gemini") {
            binaryPaths.append(resolved)
        }
        return extractOAuthClientPairs(from: candidateOAuthClientFiles(binaryPaths: binaryPaths))
    }

    public static func candidateOAuthClientFiles(binaryPaths: [String] = []) -> [String] {
        let relativeOAuthSuffix = "node_modules/@google/gemini-cli-core/dist/src/code_assist/oauth2.js"
        let directOAuthSuffix = "@google/gemini-cli-core/dist/src/code_assist/oauth2.js"
        let fullPackageSuffix = "node_modules/@google/gemini-cli/\(relativeOAuthSuffix)"

        var rawCandidates = [
            "/usr/local/lib/\(fullPackageSuffix)",
            "/opt/homebrew/lib/\(fullPackageSuffix)",
            "/usr/local/opt/gemini-cli/libexec/lib/\(fullPackageSuffix)",
            "/opt/homebrew/opt/gemini-cli/libexec/lib/\(fullPackageSuffix)"
        ]

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let allBinaries = binaryPaths + [
            "\(home)/.local/bin/gemini",
            "/opt/homebrew/bin/gemini",
            "/usr/local/bin/gemini",
            "/usr/bin/gemini"
        ]

        for binPath in allBinaries where FileManager.default.fileExists(atPath: binPath) {
            var current = URL(fileURLWithPath: binPath).resolvingSymlinksInPath()
            for _ in 0..<6 {
                current = current.deletingLastPathComponent()
                rawCandidates.append(current.appendingPathComponent(relativeOAuthSuffix).path)
                rawCandidates.append(current.appendingPathComponent(directOAuthSuffix).path)
                rawCandidates.append(current.appendingPathComponent("libexec/lib/\(fullPackageSuffix)").path)
                rawCandidates.append(current.appendingPathComponent("lib/\(fullPackageSuffix)").path)
                if current.path == "/" { break }
            }
        }

        return deduplicatedStrings(rawCandidates)
    }

    public static func extractOAuthClientPairs(from candidatePaths: [String]) -> [(String, String)] {
        var results: [(String, String)] = []
        var seen: Set<String> = []
        let idPattern = #"(\d{10,}-[a-z0-9]+\.apps\.googleusercontent\.com)"#
        let secretPattern = #"(GOCSPX-[A-Za-z0-9_-]+)"#

        for path in candidatePaths {
            guard let content = try? String(contentsOfFile: path, encoding: .utf8),
                  let idRange = content.range(of: idPattern, options: .regularExpression),
                  let secretRange = content.range(of: secretPattern, options: .regularExpression) else {
                continue
            }
            let clientID = String(content[idRange])
            let clientSecret = String(content[secretRange])
            let pairKey = "\(clientID)|\(clientSecret)"
            if seen.insert(pairKey).inserted {
                results.append((clientID, clientSecret))
            }
        }
        return results
    }
}
