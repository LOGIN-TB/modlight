import Foundation

/// The model list in Codex's own format. Codex asks an https gateway for `/models?client_version=…`
/// at the start and shows what it finds under `/model` (codex-rs/protocol, ModelInfo). The same
/// answer as Codex's own stand-in for an unknown model, plus the real context, held to
/// spec/cases/codex-models.json.
public enum CodexModels {
    /// Codex reads at most 1 MiB; each model carries the 21 KB of instructions.
    static let mostModels = 40

    static func entries(_ models: [ModlightModel]) -> [[String: Any]] {
        models.prefix(mostModels).enumerated().map { index, model in
            ["slug": model.name, "display_name": model.name,
             "description": model.isPod ? "On your own graphics card. If it is stopped, the first request starts it."
                : "Served by \(model.provider.displayName).",
             "supported_reasoning_levels": [Any](), "shell_type": "unified_exec", "visibility": "list", "supported_in_api": true,
             "priority": index, "availability_nux": NSNull(), "upgrade": NSNull(), "support_verbosity": false,
             "default_verbosity": NSNull(), "apply_patch_tool_type": NSNull(),
             "truncation_policy": ["mode": "bytes", "limit": 10_000] as [String: Any],
             "context_window": model.contextTokens, "max_context_window": model.contextTokens,
             "experimental_supported_tools": [Any](), "input_modalities": model.supportsImages ? ["text", "image"] : ["text"],
             // Required by older versions of Codex.
             "supports_reasoning_summaries": false, "supports_parallel_tool_calls": false]
        }
    }

    /// Codex's own instructions for unknown models (spec/data/codex-instructions.md).
    static let instructions = String(decoding: PodPlan.resource("codex-instructions", "md"), as: UTF8.self)

    /// With the instructions, which Codex requires for every model.
    static func catalog(_ models: [ModlightModel]) -> [[String: Any]] {
        entries(models).map { $0.merging(["base_instructions": instructions]) { $1 } }
    }
}
