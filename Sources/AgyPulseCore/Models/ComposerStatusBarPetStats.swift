import Foundation

/// 屋顶萌宠每日温和互动计数（仅记录正向摸头与投喂次数，跨日自动归零，不做扣分或打卡压力）
public struct ComposerStatusBarPetDailyStats: Codable, Equatable, Sendable {
    public var dateKey: String
    public var petCount: Int
    public var treatCount: Int

    public var totalInteractions: Int {
        petCount + treatCount
    }

    public init(dateKey: String, petCount: Int = 0, treatCount: Int = 0) {
        self.dateKey = dateKey
        self.petCount = max(0, petCount)
        self.treatCount = max(0, treatCount)
    }

    public static func empty(for dateKey: String) -> Self {
        Self(dateKey: dateKey, petCount: 0, treatCount: 0)
    }

    public static func currentDateKey(now: Date = Date(), calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: now)
        let year = comps.year ?? 1970
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}

/// 屋顶萌宠每日互动次数 UserDefaults 存储器
public final class ComposerStatusBarPetStatsStore: @unchecked Sendable {
    public static let defaultStorageKey = "agypulse.statusbar.pet.stats.v1"

    private let userDefaults: UserDefaults
    private let storageKey: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = ComposerStatusBarPetStatsStore.defaultStorageKey
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
    }

    /// 读取今日互动计数；若跨天则自动重置为今日 0 次
    public func load(now: Date = Date()) -> ComposerStatusBarPetDailyStats {
        let today = ComposerStatusBarPetDailyStats.currentDateKey(now: now)
        guard let data = userDefaults.data(forKey: storageKey),
              let decoded = try? decoder.decode(ComposerStatusBarPetDailyStats.self, from: data),
              decoded.dateKey == today else {
            return .empty(for: today)
        }
        return decoded
    }

    public func save(_ stats: ComposerStatusBarPetDailyStats) {
        guard let data = try? encoder.encode(stats) else { return }
        userDefaults.set(data, forKey: storageKey)
    }

    @discardableResult
    public func recordPet(now: Date = Date()) -> ComposerStatusBarPetDailyStats {
        var current = load(now: now)
        current.petCount += 1
        save(current)
        return current
    }

    @discardableResult
    public func recordTreat(now: Date = Date()) -> ComposerStatusBarPetDailyStats {
        var current = load(now: now)
        current.treatCount += 1
        save(current)
        return current
    }
}
