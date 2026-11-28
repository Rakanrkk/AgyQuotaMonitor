import Foundation

/// 按模型 ID 归类为官方对应的计费/配额池分组
public enum ModelClassifier {
    public static func classify(_ modelName: String) -> ModelGroup {
        let lower = modelName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return .other }

        if lower.contains("claude") || lower.contains("sonnet") || lower.contains("opus") || lower.contains("gpt") {
            return .partner
        }
        if lower.contains("flash") {
            return .geminiFlash
        }
        if lower.contains("gemini")
            || lower.contains("orchestrator")
            || lower.contains("neon")
            || lower.contains("carbon")
            || lower.contains("argon")
            || lower.contains("hydrogen") {
            return .geminiPro
        }
        return .other
    }
}
