import AppKit

/// Впереди игра: чёлка молчит и не раскрывается, чтобы не вылезти посреди катки. Громкость и яркость всё равно показывает.
enum Game {
    private static let launchers: Set<String> = ["com.valvesoftware.steam", "com.epicgames.epicgameslauncher", "com.mojang.minecraftlauncher", "net.battle.app", "com.gog.galaxy"]
    private static let clouds: Set<String> = ["com.nvidia.gfnpc.mall", "com.moonlight-stream.moonlight", "com.roblox.robloxplayer"]
    /// По этим кускам пути узнаём игры, которые сами о себе маку ничего не сказали: Steam, Minecraft на Java и виндовые.
    private static let places = ["/steamapps/common/", "/minecraft/", "/wine", "/crossover/bottles/"]

    static func check(id: String, path: String, info: [String: Any]) -> Bool {
        let id = id.lowercased(), path = path.lowercased()
        if launchers.contains(id) { return false }
        if clouds.contains(id) || places.contains(where: path.contains) { return true }
        if (info["LSApplicationCategoryType"] as? String)?.hasSuffix("games") == true { return true }
        return ["LSSupportsGameMode", "GCSupportsGameMode"].contains { info[$0] as? Bool == true }
    }
    static func check(_ a: NSRunningApplication?) -> Bool {
        guard let a else { return false }
        return check(id: a.bundleIdentifier ?? "", path: (a.executableURL ?? a.bundleURL)?.path ?? "", info: a.bundleURL.flatMap { Bundle(url: $0)?.infoDictionary } ?? [:])
    }
}
