import Foundation
import ModlightEngine

/// Configuration snippets for coding agents, for this Mac's gateway or a server's. Pure text, so
/// the same code writes both; a server gets its own provider id, so both can sit side by side in
/// one opencode.json or config.toml.
struct AgentConfigs {
    /// The key the agent sends: this Mac's gateway key, or a server access key.
    var key: String
    var models: [ModlightModel]
    /// Provider id in config files and the suffix of the shell functions.
    var provider = "modlight"
    /// Display name in the agents' model lists.
    var label = "ModLight"
    /// Whether the gateway answers Codex with a list in its own format: this Mac, servers since 0.20.
    var listsModelsForCodex = true

    /// `modlight-office` for a server named "Office".
    static func providerID(forServerNamed name: String) -> String {
        let slug = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
            .lowercased().replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return slug.isEmpty ? "modlight-server" : "modlight-\(slug)"
    }

    /// The environment variable Codex reads the key from.
    var keyVariable: String { provider.uppercased().replacingOccurrences(of: "-", with: "_") + "_API_KEY" }

    /// OpenCode, current format (opencode.ai/docs/models, "Compatible"), for the global
    /// ~/.config/opencode/opencode.json. Contains the key, so never for a repository.
    func openCode(baseURL: String) -> String {
        let first = self.models.first?.name ?? "model"
        let models = self.models.map { model in
            """
                    "\(model.name)": {
                      "name": "\(model.name) (\(label))",
                      "capabilities": { "tools": \(model.supportsTools), "input": \(model.supportsImages ? #"["text", "image"]"# : #"["text"]"#), "output": ["text"] },
                      "limit": { "context": \(model.contextTokens), "output": \(min(16_384, model.contextTokens / 4)) }
                    }
            """
        }.joined(separator: ",\n")
        return """
        {
          "$schema": "https://opencode.ai/config.json",
          "model": "\(provider)/\(first)",
          "providers": {
            "\(provider)": {
              "name": "\(label)",
              "package": "@opencode/ai/providers/openai-compatible",
              "settings": {
                "baseURL": "\(baseURL)",
                "apiKey": "\(key)",
                "headerTimeout": 600000
              },
              "models": {
        \(models)
              }
            }
          }
        }
        """
    }

    /// pi, ~/.pi/agent/models.json (github.com/earendil-works/pi, docs/models.md).
    func pi(baseURL: String) -> String {
        let models = self.models.map { model in
            "        { \"id\": \"\(model.name)\", \"contextWindow\": \(model.contextTokens), \"maxTokens\": \(min(16_384, model.contextTokens / 4)) }"
        }.joined(separator: ",\n")
        return """
        {
          "$schema": "https://pi.dev/schemas/models.schema.json",
          "providers": {
            "\(provider)": {
              "baseUrl": "\(baseURL)",
              "api": "openai-completions",
              "apiKey": "\(key)",
              "models": [
        \(models)
              ]
            }
          }
        }
        """
    }

    /// Environment variables most OpenAI-compatible tools read (Aider, scripts, SDKs).
    func environment(baseURL: String) -> String {
        """
        export OPENAI_BASE_URL="\(baseURL)"
        export OPENAI_API_BASE="\(baseURL)"
        export OPENAI_API_KEY="\(key)"
        # Model: \(models.map(\.name).joined(separator: " | "))
        """
    }

    /// Claude Code needs at least this much context to work; below it compacts constantly.
    static let claudeCodeMinimumContext = 131_072
    /// Hermes refuses a model with less.
    static let hermesMinimumContext = 64_000

    /// The models Claude Code can work with, the chosen one first even if it is not one of them.
    var claudeCodeModels: [ModlightModel] {
        Array(models.prefix(1)) + models.dropFirst().filter { $0.supportsTools && $0.contextTokens >= Self.claudeCodeMinimumContext }
    }

    /// Claude Code takes one size for every model, so the smallest: more would overrun that one.
    var claudeCodeContext: Int { claudeCodeModels.map(\.contextTokens).min() ?? Self.claudeCodeMinimumContext }

    /// Claude Code in the terminal, pointed at Modlight through its Anthropic-compatible route
    /// (code.claude.com/docs/en/llm-gateway, env-vars). The normal Claude Code login stays untouched.
    /// Every model goes into `/model` through the `modelPicker` setting (since 2.1.242); Claude
    /// Code's own discovery drops names without "claude".
    private func claudeCodeCommand(baseURL: String, separator: String) -> String {
        let listed = claudeCodeModels
        let start = listed.first?.name ?? "model"
        let context = claudeCodeContext
        let root = baseURL.hasSuffix("/v1") ? String(baseURL.dropLast(3)) : baseURL
        let options = listed.map { ["model": $0.name, "label": $0.name, "description": Self.origin(of: $0)] }
        let words = [
            "ANTHROPIC_BASE_URL='\(root)'",
            "ANTHROPIC_AUTH_TOKEN='\(key)'",
            "ANTHROPIC_API_KEY=''",
            "ANTHROPIC_MODEL='\(start)'",
            "ANTHROPIC_DEFAULT_OPUS_MODEL='\(start)'",
            "ANTHROPIC_DEFAULT_SONNET_MODEL='\(start)'",
            "ANTHROPIC_DEFAULT_HAIKU_MODEL='\(start)'",
            "CLAUDE_CODE_MAX_CONTEXT_TOKENS=\(context)",
            "CLAUDE_CODE_MAX_OUTPUT_TOKENS=\(min(32_000, context / 4))",
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1",
            // Beta request fields only Anthropic's own API knows; open engines may reject them.
            "CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS=1",
        ] + (context < 1_000_000 ? [
            // Else its "Default" row assumes a million, whatever the model takes.
            "CLAUDE_CODE_DISABLE_1M_CONTEXT=1",
        ] : []) + [
            "claude --settings \(Self.quoted(Self.json(["modelPicker": ["options": options, "replaceBuiltInOptions": true]])))",
        ]
        return words.joined(separator: separator)
    }

    /// Where a model runs, for the agents' model lists.
    private static func origin(of model: ModlightModel) -> String {
        model.isPod ? String(localized: "Own graphics card, starts with the first request") : model.provider.displayName
    }

    private static func json(_ object: Any) -> String {
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// One word for the shell, whatever is in it.
    private static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }

    /// Claude Code once, for this terminal.
    func claudeCodeOnce(baseURL: String) -> String { claudeCodeCommand(baseURL: baseURL, separator: " \\\n  ") }

    /// Claude Code permanently as `claude-modlight`, for ~/.zshrc.
    func claudeCodeFunction(baseURL: String) -> String {
        """
        \(provider == "modlight" ? "claude-modlight" : "claude-\(provider)")() {
          \(claudeCodeCommand(baseURL: baseURL, separator: " \\\n  ")) "$@"
        }
        """
    }

    /// Codex CLI as a profile of its own, ~/.codex/<provider>.config.toml, which leaves
    /// ~/.codex/config.toml untouched (learn.chatgpt.com/docs/config-file/config-advanced#profiles;
    /// `wire_api = "responses"` is the only value Codex still accepts). Codex saves the model picked
    /// with `/model` as the default: with a profile in the profile, else for plain `codex` too.
    /// Codex asks an https address for its models by itself; any other has to be named, and then a
    /// server that does not know Codex's list is an error. The list brings every model's context.
    func codexProfile(baseURL: String) -> String {
        let catalog = listsModelsForCodex && !baseURL.hasPrefix("https://") ? "\nmodel_catalog_url = \"\(baseURL)/models\"" : ""
        let context = listsModelsForCodex ? "" : "\nmodel_context_window = \(models.first?.contextTokens ?? Self.claudeCodeMinimumContext)"
        return """
        model_provider = "\(provider)"
        model = "\(models.first?.name ?? "model")"\(context)

        [model_providers.\(provider)]
        name = "\(label)"
        base_url = "\(baseURL)"\(catalog)
        env_key = "\(keyVariable)"
        wire_api = "responses"
        stream_idle_timeout_ms = 900000
        """
    }

    /// The shell function that selects the profile, for ~/.zshrc.
    func codexFunction() -> String {
        """
        \(provider == "modlight" ? "codex-modlight" : "codex-\(provider)")() {
          \(keyVariable)='\(key)' codex --profile \(provider) "$@"
        }
        """
    }

    /// Hermes Agent as a provider of its own (hermes-agent.nousresearch.com/docs/integrations/providers).
    /// Hermes asks the address for its models itself and keeps the key in its .env.
    func hermesProvider(baseURL: String) -> String {
        """
        hermes config set providers.\(provider).name \(Self.quoted(label))
        hermes config set providers.\(provider).api '\(baseURL)'
        hermes config set providers.\(provider).api_key '\(key)'
        """
    }

    func hermesDefault() -> String {
        """
        hermes config set model.provider 'custom:\(provider)'
        hermes config set model.default '\(models.first?.name ?? "model")'
        """
    }

    /// OpenClaw (docs.openclaw.ai/gateway/config-tools/custom-providers). `--merge` keeps everything
    /// else in openclaw.json. The timeout covers a pod that has to start first.
    func openClawProvider(baseURL: String) -> String {
        let models: [[String: Any]] = self.models.map { model in
            var entry: [String: Any] = ["id": model.name, "name": model.name, "input": model.supportsImages ? ["text", "image"] : ["text"],
                                        "contextWindow": model.contextTokens, "maxTokens": min(16_384, model.contextTokens / 4)]
            if !model.supportsTools { entry["compat"] = ["supportsTools": false] }
            return entry
        }
        let entry: [String: Any] = ["name": label, "baseUrl": baseURL, "apiKey": key, "api": "openai-completions", "timeoutSeconds": 1800, "models": models]
        return "openclaw config set models.providers.\(provider) \(Self.quoted(Self.json(entry))) --strict-json --merge"
    }

    func openClawDefault() -> String { "openclaw models set '\(provider)/\(models.first?.name ?? "model")'" }
}
