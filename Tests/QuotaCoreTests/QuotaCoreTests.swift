import Foundation

@main
enum QuotaCoreTestRunner {
    static func main() {
        var passed = 0

        // 1. Test Claude Usage Parsing (including weekly_scoped_shares and shared 5h on Fable)
        do {
            let json = """
            {
              "five_hour": {
                "utilization": 12.5,
                "resets_at": "2026-11-14T00:00:00.306745+00:00"
              },
              "seven_day": {
                "utilization": 30.0,
                "resets_at": "2026-11-19T11:00:00.306763+00:00"
              },
              "limits": [
                {
                  "kind": "session",
                  "group": "session",
                  "percent": 12.5,
                  "resets_at": "2026-11-14T00:00:00+00:00"
                },
                {
                  "kind": "weekly_all",
                  "group": "weekly",
                  "percent": 30.0,
                  "resets_at": "2026-11-19T11:00:00+00:00"
                },
                {
                  "kind": "weekly_scoped",
                  "group": "weekly",
                  "percent": 8,
                  "resets_at": "2026-11-19T11:00:00+00:00",
                  "scope": {
                    "model": {
                      "id": null,
                      "display_name": "Fable"
                    }
                  }
                }
              ],
              "weekly_scoped_shares": [
                {
                  "limit_index": 2,
                  "used_percent_of_weekly": 4,
                  "allowance_percent_of_weekly": 50
                }
              ]
            }
            """.data(using: .utf8)!

            let decoded = try JSONDecoder().decode(ClaudeProviderClient.UsageResponse.self, from: json)
            let metrics = ClaudeProviderClient.parseMetrics(from: decoded)
            precondition(metrics.count == 3, "Expected 3 Claude metrics")
            precondition(abs(metrics[0].remainingPercent - 87.5) < 0.01, "Expected 87.5% remaining on 5h")
            precondition(abs(metrics[1].remainingPercent - 70.0) < 0.01, "Expected 70.0% remaining on 7d")
            precondition(abs(metrics[2].remainingPercent - 92.0) < 0.01, "Expected 92.0% remaining on Fable")
            precondition(metrics[2].weeklyAllowancePercentOfGeneral == 50, "Expected 50% allowance share on Fable")
            precondition(metrics[2].weeklyUsedPercentOfGeneral == 4, "Expected 4% used share on Fable")

            let claudeSnap = ProviderQuotaSnapshot(provider: .claude, authState: .authenticated, metrics: metrics)
            let claudePools = claudeSnap.pools
            precondition(claudePools.count == 2, "Expected 2 Claude pools (Pool General + Pool Exclusivo)")
            precondition(claudePools[0].category == .core && claudePools[0].title == "Pool General", "Expected Pool General first")
            precondition(claudePools[0].burst5hMetric != nil && claudePools[0].weekly7dMetric != nil, "Expected General pool to have both 5h and 7d")
            precondition(claudePools[1].category == .dedicated && claudePools[1].title == "Pool Exclusivo", "Expected Pool Exclusivo second")
            precondition(claudePools[1].sharingArchitecture == .shared5hAndScopedWeekly, "Expected Fable pool to have shared5hAndScopedWeekly architecture")
            precondition(claudePools[1].sharedBurst5hMetric?.remainingPercent == 87.5, "Expected Fable pool to link shared 5h metric from General Pool")
            passed += 1
        } catch {
            fatalError("Claude test failed: \(error)")
        }

        // 2. Test Codex Wham Usage Parsing
        do {
            let json = """
            {
              "plan_type": "plus",
              "rate_limit": {
                "allowed": true,
                "limit_reached": false,
                "primary_window": {
                  "used_percent": 5,
                  "limit_window_seconds": 18000,
                  "reset_after_seconds": 16000,
                  "reset_at": 1794614801
                },
                "secondary_window": {
                  "used_percent": 22,
                  "limit_window_seconds": 604800,
                  "reset_after_seconds": 450000,
                  "reset_at": 1795057753
                }
              }
            }
            """.data(using: .utf8)!

            let decoded = try JSONDecoder().decode(CodexProviderClient.WhamUsageResponse.self, from: json)
            let metrics = CodexProviderClient.parseMetrics(from: decoded)
            precondition(metrics.count == 2, "Expected 2 Codex metrics")
            precondition(abs(metrics[0].remainingPercent - 95.0) < 0.01, "Expected 95% remaining on 5h")
            precondition(abs(metrics[1].remainingPercent - 78.0) < 0.01, "Expected 78% remaining on 7d")

            let snapshot = ProviderQuotaSnapshot(provider: .codex, authState: .authenticated, metrics: metrics)
            precondition(ModelCatalog.selectablePools(for: snapshot).map(\.id) == ["codex-general"], "Expected no review option when the API does not report a review quota")
            precondition(ModelCatalog.pool(id: "codex-general")!.models.isEmpty, "Expected no invented model membership for the shared quota")
            precondition(L10n.poolSubtitle(for: "codex-general", fallback: "GPT-5 · o3 · Codex CLI", .es) == "Uso compartido entre modelos de Codex", "Expected cached model names to be replaced by the quota scope")

            let reviewJSON = """
            {
                "code_review_rate_limit": {
                    "primary_window": {"used_percent": 35, "limit_window_seconds": 604800, "reset_at": 1795057753}
                }
            }
            """.data(using: .utf8)!
            let reviewUsage = try JSONDecoder().decode(CodexProviderClient.WhamUsageResponse.self, from: reviewJSON)
            let reviewMetrics = CodexProviderClient.parseMetrics(from: reviewUsage)
            precondition(reviewMetrics.count == 1 && reviewMetrics[0].windowKind == .weekly7d, "Expected the review window to use its reported weekly duration")
            let reviewSnapshot = ProviderQuotaSnapshot(provider: .codex, authState: .authenticated, metrics: reviewMetrics)
            precondition(ModelCatalog.selectablePools(for: reviewSnapshot).map(\.id) == ["codex-general", "codex-review"], "Expected the separate review quota to be selectable only when reported")
            precondition(L10n.poolOptionLabel(ModelCatalog.pool(id: "codex-review")!, .es) == "Revisiones de código en GitHub", "Expected an explicit review label instead of an unnamed exclusive pool")
            precondition(L10n.poolTitle(for: "codex-review", category: .dedicated, fallback: "Pool Exclusivo", .es) == "Revisiones de código en GitHub", "Expected the dashboard to identify the optional review quota")

            let reversedJSON = """
            {
                "rate_limit": {
                    "primary_window": {"used_percent": 40, "limit_window_seconds": 604800},
                    "secondary_window": {"used_percent": 10, "limit_window_seconds": 18000}
                },
                "code_review_rate_limit": {
                    "primary_window": {"used_percent": 20, "limit_window_seconds": 3600},
                    "secondary_window": {"used_percent": 30, "limit_window_seconds": 604800}
                }
            }
            """.data(using: .utf8)!
            let reversed = try JSONDecoder().decode(CodexProviderClient.WhamUsageResponse.self, from: reversedJSON)
            let reversedMetrics = CodexProviderClient.parseMetrics(from: reversed)
            precondition(reversedMetrics.map(\.windowKind) == [.weekly7d, .burst5h, .custom, .weekly7d], "Expected reported durations to determine windows rather than primary or secondary position")
            let emptyReviewJSON = """
            {"code_review_rate_limit": {"allowed": true}}
            """.data(using: .utf8)!
            let emptyReview = try JSONDecoder().decode(CodexProviderClient.WhamUsageResponse.self, from: emptyReviewJSON)
            let emptyReviewSnapshot = ProviderQuotaSnapshot(provider: .codex, authState: .authenticated, metrics: CodexProviderClient.parseMetrics(from: emptyReview))
            precondition(ModelCatalog.selectablePools(for: emptyReviewSnapshot).map(\.id) == ["codex-general"], "Expected no phantom pool for an empty review response")
            passed += 1
        } catch {
            fatalError("Codex test failed: \(error)")
        }

        // 3. Test Gemini / Antigravity User Quota & FetchAvailableModels Parsing
        do {
            let json = """
            {
              "buckets": [
                {
                  "remainingAmount": "120",
                  "remainingFraction": 0.8,
                  "resetTime": "2026-11-14T00:00:00Z",
                  "modelId": "models/gemini-2.5-pro"
                },
                {
                  "remainingAmount": "450",
                  "remainingFraction": 0.9,
                  "resetTime": "2026-11-14T00:00:00Z",
                  "modelId": "models/gemini-2.5-flash"
                }
              ]
            }
            """.data(using: .utf8)!

            let decoded = try JSONDecoder().decode(GeminiProviderClient.RetrieveUserQuotaResponse.self, from: json)
            let metrics = GeminiProviderClient.parseMetrics(from: decoded)
            precondition(metrics.count == 2, "Expected 2 Gemini metrics")
            let pro = metrics.first(where: { $0.label == "Gemini 2.5 Pro" })
            precondition(pro != nil, "Expected Gemini 2.5 Pro metric")
            precondition(abs((pro?.remainingPercent ?? 0) - 80.0) < 0.01, "Expected 80% remaining")

            let agyModelsJson = """
            {
              "models": {
                "gemini-2.5-pro": {
                  "displayName": "Gemini 2.5 Pro",
                  "quotaInfo": {
                    "remainingFraction": 0.89,
                    "resetTime": "2026-11-14T00:07:09Z"
                  },
                  "recommended": true
                },
                "gemini-3-flash": {
                  "displayName": "Gemini 3 Flash",
                  "quotaInfo": {
                    "remainingFraction": 0.89,
                    "resetTime": "2026-11-14T00:07:09Z"
                  },
                  "recommended": true
                },
                "claude-sonnet-5-5-high": {
                  "displayName": "Claude Sonnet 5.5 (High)",
                  "quotaInfo": {
                    "remainingFraction": 1.0,
                    "resetTime": "2026-11-14T01:34:21Z"
                  },
                  "recommended": true
                }
              }
            }
            """.data(using: .utf8)!
            let agySummaryJson = """
            {
              "groups": [
                {
                  "buckets": [
                    {
                      "bucketId": "gemini-weekly",
                      "displayName": "Weekly Limit Remaining",
                      "window": "weekly",
                      "resetTime": "2026-11-19T03:15:03Z",
                      "remainingFraction": 0.60
                    },
                    {
                      "bucketId": "gemini-5h",
                      "displayName": "Five Hour Limit Remaining",
                      "window": "5h",
                      "resetTime": "2026-11-14T00:07:09Z",
                      "remainingFraction": 0.84
                    }
                  ],
                  "displayName": "Gemini Models"
                },
                {
                  "buckets": [
                    {
                      "bucketId": "gemini-argon-wtu-weekly",
                      "displayName": "Gemini 4 Argon Weekly Limit",
                      "window": "weekly",
                      "resetTime": "2026-11-20T19:16:58Z",
                      "remainingFraction": 0.497
                    }
                  ],
                  "displayName": "Gemini 4 Argon"
                },
                {
                  "buckets": [
                    {
                      "bucketId": "3p-weekly",
                      "displayName": "Weekly Limit Remaining",
                      "window": "weekly",
                      "resetTime": "2026-11-20T20:54:58Z",
                      "remainingFraction": 1.0
                    },
                    {
                      "bucketId": "3p-5h",
                      "displayName": "Five Hour Limit Remaining",
                      "window": "5h",
                      "resetTime": "2026-11-14T01:54:58Z",
                      "remainingFraction": 0.95
                    }
                  ],
                  "displayName": "Claude and GPT models"
                }
              ]
            }
            """.data(using: .utf8)!
            let summaryDecoded = try JSONDecoder().decode(GeminiProviderClient.RetrieveUserQuotaSummaryResponse.self, from: agySummaryJson)
            let agyDecoded = try JSONDecoder().decode(GeminiProviderClient.FetchAvailableModelsResponse.self, from: agyModelsJson)
            let agyMetrics = GeminiProviderClient.parseAntigravityMetrics(summary: summaryDecoded, modelsResponse: agyDecoded)
            precondition(agyMetrics.count == 5, "Expected 5 AGY pool metrics (Gemini 5h/7d + Argon 7d + Claude/GPT-OSS 5h/7d)")
            precondition(abs(agyMetrics[0].remainingPercent - 84.0) < 0.01, "Expected 84% remaining on Gemini 5h")
            precondition(abs(agyMetrics[1].remainingPercent - 60.0) < 0.01, "Expected 60% remaining on Gemini 7d")
            precondition(agyMetrics[2].poolId == "agy-argon" && (agyMetrics[2].poolSubtitle ?? "").contains("Argon"), "Expected Argon in second (Pool Exclusivo)")
            precondition(abs(agyMetrics[2].remainingPercent - 49.7) < 0.01, "Expected 49.7% remaining on Argon 7d")
            precondition(agyMetrics[3].poolId == "agy-3p", "Expected Claude & GPT-OSS in third (Pool de Partners) 5h")
            precondition(abs(agyMetrics[3].remainingPercent - 95.0) < 0.01, "Expected 95% remaining on 3P 5h")
            precondition(abs(agyMetrics[4].remainingPercent - 100.0) < 0.01, "Expected 100% remaining on 3P 7d")

            let agySnap = ProviderQuotaSnapshot(provider: .gemini, authState: .authenticated, metrics: agyMetrics)
            let agyPools = agySnap.pools
            precondition(agyPools.count == 3, "Expected 3 AGY pools (Pool General + Pool Exclusivo + Pool de Partners)")
            precondition(agyPools[0].id == "agy-gemini" && agyPools[0].category == .core && agyPools[0].title == "Pool General" && agyPools[0].burst5hMetric != nil && agyPools[0].weekly7dMetric != nil, "Expected Pool General (.core) first with 5h + 7d")
            precondition(agyPools[1].id == "agy-argon" && agyPools[1].category == .dedicated && agyPools[1].title == "Pool Exclusivo" && agyPools[1].sharingArchitecture == .independentWeeklyOnly, "Expected Pool Exclusivo (.dedicated) second with independentWeeklyOnly")
            precondition(agyPools[2].id == "agy-3p" && agyPools[2].category == .partner && agyPools[2].title == "Pool de Partners", "Expected Pool de Partners (.partner) third")

            // Test programmatic adaptation when Carbon & Argon are merged into the core Gemini group
            let mergedSummaryJson = """
            {
              "groups": [
                {
                  "buckets": [
                    {"bucketId": "gemini-weekly", "window": "weekly", "resetTime": "2026-12-01T01:59:40Z", "remainingFraction": 0.72},
                    {"bucketId": "gemini-5h", "window": "5h", "resetTime": "2026-11-26T07:57:33Z", "remainingFraction": 0.95}
                  ],
                  "displayName": "Gemini Models",
                  "description": "Models within this group: Gemini 4 Neon, Gemini 4 Carbon, Gemini 4 Argon, Gemini 4 Hydrogen, Orchestrator (Carbon), Gemini 3.8 Flash"
                },
                {
                  "buckets": [
                    {"bucketId": "3p-weekly", "window": "weekly", "remainingFraction": 1.0},
                    {"bucketId": "3p-5h", "window": "5h", "remainingFraction": 1.0}
                  ],
                  "displayName": "Claude and GPT models",
                  "description": "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5, GPT-OSS 120B"
                }
              ]
            }
            """.data(using: .utf8)!
            let mergedModelsJson = """
            {
              "models": {
                "gemini-4-carbon-high": {"displayName": "Gemini 4 Carbon (High)", "quotaInfo": {"remainingFraction": 0.95, "resetTime": "2026-11-26T07:57:33Z"}, "modelProvider": "MODEL_PROVIDER_GOOGLE"},
                "gemini-4-argon-medium": {"displayName": "Gemini 4 Argon (Medium)", "quotaInfo": {"remainingFraction": 0.95, "resetTime": "2026-11-26T07:57:33Z"}, "modelProvider": "MODEL_PROVIDER_GOOGLE"},
                "gemini-4-hydrogen-high": {"displayName": "Gemini 4 Hydrogen (High)", "quotaInfo": {"remainingFraction": 0.95, "resetTime": "2026-11-26T07:57:33Z"}, "modelProvider": "MODEL_PROVIDER_GOOGLE"},
                "claude-sonnet-5-5-high": {"displayName": "Claude Sonnet 5.5 (High)", "quotaInfo": {"remainingFraction": 1.0, "resetTime": "2026-11-26T08:30:12Z"}, "modelProvider": "MODEL_PROVIDER_ANTHROPIC"}
              }
            }
            """.data(using: .utf8)!
            let mergedSummary = try JSONDecoder().decode(GeminiProviderClient.RetrieveUserQuotaSummaryResponse.self, from: mergedSummaryJson)
            let mergedModels = try JSONDecoder().decode(GeminiProviderClient.FetchAvailableModelsResponse.self, from: mergedModelsJson)
            let mergedMetrics = GeminiProviderClient.parseAntigravityMetrics(summary: mergedSummary, modelsResponse: mergedModels)
            let mergedSnap = ProviderQuotaSnapshot(provider: .gemini, authState: .authenticated, metrics: mergedMetrics)
            precondition(mergedSnap.pools.map(\.id) == ["agy-gemini", "agy-3p"], "Expected no phantom Argon pool when Argon is merged into Gemini Models")
            precondition((mergedSnap.pools[0].subtitle ?? "").contains("Gemini 4 Carbon"), "Expected dynamic subtitle to include Gemini 4 Carbon")
            precondition((mergedSnap.pools[0].subtitle ?? "").contains("Gemini 4 Argon"), "Expected dynamic subtitle to include Gemini 4 Argon")
            precondition((mergedSnap.pools[0].subtitle ?? "").contains("Gemini 3.8 Flash"), "Expected decimal version numbers like 3.8 not to be truncated")
            precondition((mergedSnap.pools[1].subtitle ?? "").contains("Claude Opus 5.5") && (mergedSnap.pools[1].subtitle ?? "").contains("GPT-OSS 120B"), "Expected full partner model list without decimal truncation")
            precondition(ModelCatalog.selectablePools(for: mergedSnap).map(\.id) == ["agy-gemini", "agy-3p"], "Expected selectable pools to reflect reported Gemini groups")

            // Fallback without summary groups must also avoid fabricating a phantom Argon pool
            let fallbackMetrics = GeminiProviderClient.parseAvailableModelsMetrics(from: mergedModels)
            let fallbackSnap = ProviderQuotaSnapshot(provider: .gemini, authState: .authenticated, metrics: fallbackMetrics)
            precondition(fallbackSnap.pools.map(\.id) == ["agy-gemini", "agy-3p"], "Expected fallback parser to group shared Google models into one pool")

            // Future dedicated group should be detected automatically without catalog edits
            let futureSummaryJson = """
            {
              "groups": [
                {"buckets": [{"bucketId": "gemini-5h", "window": "5h", "remainingFraction": 0.9}, {"bucketId": "gemini-weekly", "window": "weekly", "remainingFraction": 0.8}], "displayName": "Gemini Models"},
                {"buckets": [{"bucketId": "gemini-nova-weekly", "window": "weekly", "remainingFraction": 0.4}], "displayName": "Gemini 5 Nova", "description": "Models within this group: Gemini 5 Nova"}
              ]
            }
            """.data(using: .utf8)!
            let futureSummary = try JSONDecoder().decode(GeminiProviderClient.RetrieveUserQuotaSummaryResponse.self, from: futureSummaryJson)
            let futureSnap = ProviderQuotaSnapshot(provider: .gemini, authState: .authenticated, metrics: GeminiProviderClient.parseAntigravityMetrics(summary: futureSummary, modelsResponse: mergedModels))
            precondition(futureSnap.pools.map(\.id) == ["agy-gemini", "agy-gemini-5-nova"], "Expected new dedicated group to be detected programmatically")
            precondition(futureSnap.pools[1].category == .dedicated && futureSnap.pools[1].sharingArchitecture == .independentWeeklyOnly, "Expected new weekly-only dedicated pool architecture")

            // Test QuotaDisplayMode & SummaryWindowMode formatting
            let m = agyMetrics[0]
            precondition(QuotaDisplayMode.remaining.format(metric: m, language: .es) == "84% disp.", "Expected 84% disp.")
            precondition(QuotaDisplayMode.used.format(metric: m, language: .es) == "16% usado", "Expected 16% usado")
            precondition(QuotaDisplayMode.both.format(metric: m, language: .es) == "84% disp. · 16% usado", "Expected 84% disp. · 16% usado")
            precondition(QuotaDisplayMode.both.formatMenuBarPercent(remainingPercent: 84) == "84% (16%u)", "Expected 84% (16%u) in menu bar for .both")

            precondition(DualWindowLayoutStyle.allCases == [.capsulePills, .stackedTwoLines], "Expected only capsulePills first and stackedTwoLines second")
            for lang in AppLanguage.allCases {
                let firstTitle = DualWindowLayoutStyle.capsulePills.localizedTitle(lang)
                let secondTitle = DualWindowLayoutStyle.stackedTwoLines.localizedTitle(lang)
                precondition(!firstTitle.hasPrefix("3.") && !secondTitle.hasPrefix("1."), "Expected no option numbers in DualWindowLayoutStyle titles")
            }

            func summary(_ prefs: QuotaPreferencesData, _ snap: ProviderQuotaSnapshot) -> String? {
                prefs.formatProviderSummary(snapshot: snap, compactMenuBar: true)?.text
            }
            func dual(_ style: DualWindowLayoutStyle, pools: [String: [String]] = [:]) -> QuotaPreferencesData {
                QuotaPreferencesData(summaryWindowMode: .weeklyAndBurst, dualWindowLayoutStyle: style, menuBarPoolsByProvider: pools)
            }
            precondition(agyPools[0].primaryMetric?.windowKind == .weekly7d, "Expected 7d to be the primary metric of a dual pool")
            precondition(summary(QuotaPreferencesData(), agySnap) == "60%", "Expected the 7d quota (60%) by default")
            precondition(summary(QuotaPreferencesData(summaryWindowMode: .burstOnly), agySnap) == "84%", "Expected 5h quota (84%) in burstOnly mode")
            precondition(summary(QuotaPreferencesData(summaryWindowMode: .burstOnly, menuBarPoolsByProvider: ["gemini": ["agy-argon"]]), agySnap) == "∞", "Expected unlimited symbol for weekly-only pool in burstOnly mode")
            precondition(summary(dual(.stackedTwoLines), agySnap) == "84% 5h · 60% 7d", "Expected 5h first for stacked mode")
            precondition(summary(dual(.capsulePills), agySnap) == "84% 5h · 60% 7d", "Expected 5h first for capsulePills mode")
            precondition(summary(dual(.capsulePills, pools: ["gemini": ["agy-3p"]]), agySnap) == "95% 5h · 100% 7d", "Expected Pool de Partners when selected for Gemini")

            // Weekly reset date threshold (< 10% by default, configurable)
            let resetDate = Date(timeIntervalSince1970: 1795700040)
            let lowWeeklyMetric = ModelCatalog.pool(id: "codex-general")!.metric(id: "codex-7d", window: .weekly7d, usedPercent: 95, resetsAt: resetDate)
            let lowBurstMetric = ModelCatalog.pool(id: "codex-general")!.metric(id: "codex-5h", window: .burst5h, usedPercent: 10, resetsAt: resetDate)
            let lowCodexSnap = ProviderQuotaSnapshot(provider: .codex, authState: .authenticated, metrics: [lowBurstMetric, lowWeeklyMetric])
            let expectedResetStr = lowWeeklyMetric.formattedCompactResetDate()!
            precondition(expectedResetStr.contains(".") && (expectedResetStr.hasSuffix("am") || expectedResetStr.hasSuffix("pm")), "Expected compact reset format like Nov.26 8:34am")
            precondition(summary(QuotaPreferencesData(), lowCodexSnap) == "5% (\(expectedResetStr))", "Expected reset date in parentheses when weekly < 10%")
            precondition(summary(dual(.capsulePills), lowCodexSnap) == "90% 5h · 5% 7d (\(expectedResetStr))", "Expected reset date next to 7d in dual window mode")
            let disabledResetPrefs = QuotaPreferencesData(showWeeklyResetBelowThreshold: false)
            precondition(summary(disabledResetPrefs, lowCodexSnap) == "5%", "Expected no reset date when option is disabled")
            let threshold70Prefs = QuotaPreferencesData(weeklyResetThresholdPercent: 70)
            precondition(summary(threshold70Prefs, agySnap) == "60% (\(agyMetrics[1].formattedCompactResetDate()!))", "Expected reset date when weekly 60% < configured threshold 70%")
            precondition(summary(QuotaPreferencesData(weeklyResetThresholdPercent: 60), agySnap) == "60%", "Expected strict < comparison for threshold")

            // Varios pools por proveedor en la barra superior
            let multiGemini = QuotaPreferencesData(menuBarPoolsByProvider: ["gemini": ["agy-argon", "agy-gemini"]])
            precondition(summary(multiGemini, agySnap) == "60% Ar 50%", "Expected General + Argon in catalog order with the Argon tag")
            precondition(multiGemini.formatProviderSummary(snapshot: agySnap, compactMenuBar: true)?.statusRemainingPercent == agyMetrics[2].remainingPercent, "Expected status to follow the lowest selected pool")

            let claudeSnap = ProviderQuotaSnapshot(
                provider: .claude,
                authState: .authenticated,
                metrics: [
                    ModelCatalog.pool(id: "claude-general")!.metric(id: "claude-5h", window: .burst5h, usedPercent: 13),
                    ModelCatalog.pool(id: "claude-general")!.metric(id: "claude-7d", window: .weekly7d, usedPercent: 30),
                    ModelCatalog.claudeScopedPool(named: "Fable").metric(id: "claude-scoped-fable", window: .weekly7d, usedPercent: 8)
                ]
            )
            let claudeBoth = ["claude": ["claude-general", "claude-fable"]]
            precondition(summary(QuotaPreferencesData(summaryWindowMode: .burstOnly, menuBarPoolsByProvider: claudeBoth), claudeSnap) == "87% F 87%↗", "Expected shared 5h link in burstOnly mode")

            let capsuleTokens = dual(.capsulePills, pools: claudeBoth).summaryTokens(for: claudeSnap)
            precondition(capsuleTokens.map(\.poolId) == ["claude-general", "claude-fable"], "Expected distinct segments in catalog order")
            precondition(capsuleTokens[0].burst5hText == "87%" && capsuleTokens[0].weekly7dText == "70%", "Expected window values to retain their identities")
            precondition(capsuleTokens[1].burst5hText == "87%" && capsuleTokens[1].weekly7dText == "92%" && capsuleTokens[1].burst5hIsShared, "Expected both windows and a shared marker in the second segment")
            precondition(summary(dual(.capsulePills, pools: claudeBoth), claudeSnap) == "87% 5h · 70% 7d F 87% 5h↗ · 92% 7d", "Expected labeled windows for multiple pool segments")
            for mode in QuotaDisplayMode.allCases {
                var prefs = dual(.capsulePills)
                prefs.quotaDisplayMode = mode
                let burst = mode.formatMenuBarPercent(remainingPercent: 84)
                let weekly = mode.formatMenuBarPercent(remainingPercent: 60)
                precondition(summary(prefs, agySnap) == "\(burst) 5h · \(weekly) 7d", "Expected 5h first for every display mode")
            }

            precondition(summary(dual(.capsulePills, pools: ["gemini": ["agy-argon"]]), agySnap) == "∞ 5h · 50% 7d", "Expected both windows with an explicit unlimited burst for Argon")
            let missingWeekly = ProviderQuotaSnapshot(provider: .codex, authState: .authenticated, metrics: [
                ModelCatalog.pool(id: "codex-general")!.metric(id: "only-burst", window: .burst5h, usedPercent: 20)
            ])
            precondition(summary(dual(.capsulePills), missingWeekly) == "80% 5h · — 7d", "Expected a missing weekly window to remain visible")
            let missingBurst = ProviderQuotaSnapshot(provider: .codex, authState: .authenticated, metrics: [
                ModelCatalog.pool(id: "codex-general")!.metric(id: "only-weekly", window: .weekly7d, usedPercent: 20)
            ])
            precondition(summary(dual(.capsulePills), missingBurst) == "— 5h · 80% 7d", "Expected a missing burst to be unavailable rather than unlimited")
            let scopedWithoutGeneral = ProviderQuotaSnapshot(provider: .claude, authState: .authenticated, metrics: [
                ModelCatalog.claudeScopedPool(named: "Fable").metric(id: "scoped-only", window: .weekly7d, usedPercent: 8)
            ])
            precondition(summary(dual(.capsulePills, pools: ["claude": ["claude-fable"]]), scopedWithoutGeneral) == "— 5h↗ · 92% 7d", "Expected a linked but unavailable burst when General is missing")
            precondition(capsuleTokens[1].burst5hDetail == L10n.shared5hNote(.es), "Expected a readable explanation of the shared window")
            precondition(AIProviderKind.claude.menuBarSymbol == "❋" && AIProviderKind.codex.menuBarSymbol == "⏣" && AIProviderKind.gemini.menuBarSymbol == "✦", "Expected the chosen provider symbols")
            precondition(MenuBarDisplayStyle.allCases.contains(.highestOnly), "Expected highestOnly menu bar style")

            // Preferencias guardadas por versiones anteriores
            let legacyJSON = """
            {"menuBarStyle": "lowestOnly", "summaryWindowMode": "fiveHourAndSevenDay", "dualWindowLayoutStyle": "parentheses7d", "preferredPoolByProvider": {"gemini": "partner"}}
            """.data(using: .utf8)!
            let legacy = try JSONDecoder().decode(QuotaPreferencesData.self, from: legacyJSON)
            precondition(legacy.menuBarStyle == .highestOnly, "Expected legacy lowestOnly style to migrate to highestOnly")
            precondition(legacy.summaryWindowMode == .weeklyAndBurst && legacy.dualWindowLayoutStyle == .capsulePills, "Expected legacy window settings to migrate")
            precondition(legacy.menuBarPoolIds(for: .gemini) == ["agy-3p"], "Expected legacy pool category to migrate to a pool id")
            precondition(legacy.menuBarPoolIds(for: .claude) == ["claude-general"], "Expected General pool by default")
            precondition(legacy.showWeeklyResetBelowThreshold == true && legacy.weeklyResetThresholdPercent == 10, "Expected default weekly reset alert settings")

            // Inferencia de pool desde el catálogo (snapshots cacheados sin datos de pool)
            precondition(QuotaMetric(id: "codex-secondary", label: "x", usedPercent: 1).poolSubtitle == ModelCatalog.pool(id: "codex-general")?.subtitle, "Expected Codex subtitle from catalog")

            precondition(L10n.generalPoolTitle(.de) == "Allgemeiner Pool", "Expected German translation for General Pool")
            precondition(L10n.exclusivePoolTitle(.es) == "Pool Exclusivo", "Expected Spanish translation for Exclusive Pool")
            precondition(L10n.partnerPoolTitle(.es) == "Pool de Partners", "Expected Spanish translation for Partner Pool")
            passed += 1
        } catch {
            fatalError("Gemini test failed: \(error)")
        }

        // 4. Test Gemini / Antigravity Credential & Symlinked CLI Discovery
        do {
            let fm = FileManager.default
            let tempRoot = fm.temporaryDirectory.appendingPathComponent("aiquota-tests-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tempRoot) }

            let geminiDir = tempRoot.appendingPathComponent(".gemini", isDirectory: true)
            let agyDir = geminiDir.appendingPathComponent("antigravity-cli", isDirectory: true)
            try fm.createDirectory(at: agyDir, withIntermediateDirectories: true)

            let now = Date(timeIntervalSince1970: 1_800_000_000) // Fixed reference timestamp
            let futureISO = "2027-01-15T12:00:00.123456-03:00"
            let pastISO = "2026-01-01T00:00:00Z"

            let agyFileJSON = """
            {
              "token": {
                "access_token": "fake-agy-file-token",
                "token_type": "Bearer",
                "refresh_token": "fake-agy-refresh",
                "expiry": "\(futureISO)",
                "expires_in": 3599
              },
              "auth_method": "consumer",
              "id_token_email": "user@example.com"
            }
            """
            let agyTokenURL = agyDir.appendingPathComponent("antigravity-oauth-token")
            try agyFileJSON.data(using: .utf8)!.write(to: agyTokenURL)

            // 4a. Reads new antigravity-cli/antigravity-oauth-token file
            let fromFile = GeminiProviderClient.readCredentials(in: geminiDir, keychainReader: { _, _ in nil }, now: now)
            precondition(fromFile?.access_token == "fake-agy-file-token", "Expected access token from antigravity-oauth-token")
            precondition(fromFile?.email == "user@example.com", "Expected email from antigravity-oauth-token")
            precondition(fromFile?.expiry_date != nil, "Expected fractional ISO8601 expiry date to parse")

            // 4b. Decodes legacy go-keyring-base64 payload and prefers newer unexpired token
            let legacyKeychainJSON = """
            {"auth_method":"consumer","id_token_email":"old@example.com","token":{"access_token":"fake-legacy-keychain","refresh_token":"r","token_type":"Bearer","expiry":"\(pastISO)"}}
            """
            let legacyKeychainValue = "go-keyring-base64:" + Data(legacyKeychainJSON.utf8).base64EncodedString()
            let decodedKeychain = GeminiProviderClient.decodeAntigravityCredentials(from: legacyKeychainValue)
            precondition(decodedKeychain?.access_token == "fake-legacy-keychain", "Expected legacy go-keyring-base64 payload to decode")

            let selectedOverExpiredKeychain = GeminiProviderClient.readCredentials(
                in: geminiDir,
                keychainReader: { service, account in
                    (service == "gemini" && account == "antigravity") ? legacyKeychainValue : nil
                },
                now: now
            )
            precondition(selectedOverExpiredKeychain?.access_token == "fake-agy-file-token", "Expected fresh antigravity-oauth-token over expired keychain entry")

            // 4c. Prefers fresh ~/.gemini/oauth_creds.json when antigravity-oauth-token is expired
            let expiredAgyJSON = """
            {"auth_method":"consumer","id_token_email":"user@example.com","token":{"access_token":"fake-expired-agy","refresh_token":"r","token_type":"Bearer","expiry":"\(pastISO)"}}
            """
            try expiredAgyJSON.data(using: .utf8)!.write(to: agyTokenURL)
            let oauthCredsJSON = """
            {"access_token":"fake-fresh-oauth-creds","refresh_token":"r2","token_type":"Bearer","expiry_date":\((now.timeIntervalSince1970 + 3600) * 1000.0)}
            """
            try oauthCredsJSON.data(using: .utf8)!.write(to: geminiDir.appendingPathComponent("oauth_creds.json"))

            let selectedFreshOAuth = GeminiProviderClient.readCredentials(in: geminiDir, keychainReader: { _, _ in nil }, now: now)
            precondition(selectedFreshOAuth?.access_token == "fake-fresh-oauth-creds", "Expected fresh oauth_creds.json to win over expired antigravity-oauth-token")

            // 4d. Resolves symlinked Homebrew Cellar gemini binary to oauth2.js
            let cellarDist = tempRoot.appendingPathComponent("Cellar/gemini-cli/0.35.3/libexec/lib/node_modules/@google/gemini-cli/dist", isDirectory: true)
            let oauthDir = tempRoot.appendingPathComponent("Cellar/gemini-cli/0.35.3/libexec/lib/node_modules/@google/gemini-cli/node_modules/@google/gemini-cli-core/dist/src/code_assist", isDirectory: true)
            let binDir = tempRoot.appendingPathComponent("bin", isDirectory: true)
            try fm.createDirectory(at: cellarDist, withIntermediateDirectories: true)
            try fm.createDirectory(at: oauthDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: binDir, withIntermediateDirectories: true)

            let entryJS = cellarDist.appendingPathComponent("index.js")
            try "console.log('gemini');".data(using: .utf8)!.write(to: entryJS)
            let symlinkBin = binDir.appendingPathComponent("gemini")
            try fm.createSymbolicLink(at: symlinkBin, withDestinationURL: entryJS)

            let syntheticClientID = "123456789012-testclient" + ".apps.googleusercontent.com"
            let syntheticSecret = "GOCSPX-" + "DummySecretForUnitTest123"
            let oauthJS = oauthDir.appendingPathComponent("oauth2.js")
            try "const OAUTH_CLIENT_ID = '\(syntheticClientID)';\nconst OAUTH_CLIENT_SECRET = '\(syntheticSecret)';\n"
                .data(using: .utf8)!
                .write(to: oauthJS)

            let candidateFiles = GeminiProviderClient.candidateOAuthClientFiles(binaryPaths: [symlinkBin.path])
            let resolvedOAuthPath = oauthJS.resolvingSymlinksInPath().path
            precondition(candidateFiles.contains(resolvedOAuthPath), "Expected Cellar symlink traversal to discover oauth2.js")
            let pairs = GeminiProviderClient.extractOAuthClientPairs(from: [resolvedOAuthPath])
            precondition(pairs.count == 1 && pairs[0].0 == syntheticClientID && pairs[0].1 == syntheticSecret, "Expected OAuth client pair extraction from symlinked CLI path")
            passed += 1
        } catch {
            fatalError("Gemini credential discovery test failed: \(error)")
        }

        print("✓ All \(passed) test suites passed!")
    }
}
