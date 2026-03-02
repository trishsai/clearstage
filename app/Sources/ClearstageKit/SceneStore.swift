import Foundation

public final class SceneStore {
    private let url: URL

    public init(directory: URL = SessionJournal.defaultDirectory) {
        url = directory.appendingPathComponent("scenes.json")
    }

    /// The built-in scenes until something has been saved.
    public func load() -> [StageScene] {
        guard let data = try? Data(contentsOf: url) else { return StageScene.defaults }
        guard let root = try? JSONSerialization.jsonObject(with: data),
              let items = (root as? [String: Any])?["scenes"] as? [Any] else {
            moveAside(url, prefix: "scenes-corrupt")
            return StageScene.defaults
        }
        let scenes = items.compactMap { ($0 as? [String: Any]).flatMap(Self.decode) }
        return scenes.isEmpty ? StageScene.defaults : scenes
    }

    public func save(_ scenes: [StageScene]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(File(version: 1, scenes: scenes)).write(to: url, options: .atomic)
    }

    private struct File: Codable { var version: Int; var scenes: [StageScene] }

    /// Reads a scene written by an older or newer version: missing fields get defaults,
    /// and a value this version does not understand is ignored rather than losing the scene.
    private static func decode(_ stored: [String: Any]) -> StageScene? {
        guard stored["name"] is String,
              let base = try? JSONEncoder().encode(StageScene(name: "Scene", symbol: "rectangle")),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any] else { return nil }
        func scene(_ object: [String: Any]) -> StageScene? {
            guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
            return try? JSONDecoder().decode(StageScene.self, from: data)
        }
        for (key, value) in stored {
            var candidate = merged
            candidate[key] = value
            if scene(candidate) != nil { merged = candidate }
        }
        return scene(merged)
    }
}
