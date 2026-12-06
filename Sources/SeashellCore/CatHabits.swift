import Foundation

/// Petting the notes cat again and again: the third pet within a few seconds
/// gets her kneading instead of the usual purr.
public struct PetStreak: Sendable {
    public static let petsToKnead = 3
    public static let window: TimeInterval = 5

    private var times: [TimeInterval] = []

    public init() {}

    /// A pet at `time` (seconds, any clock that only goes forward); true if
    /// this one sets her kneading. The streak starts again after.
    public mutating func pet(at time: TimeInterval) -> Bool {
        times = times.filter { time - $0 < Self.window } + [time]
        guard times.count >= Self.petsToKnead else { return false }
        times = []
        return true
    }
}

/// A big batch arriving on the shelves (from an iPhone, another Mac or
/// Finder) puffs the cat up; a few things just wake her.
public struct ArrivalBurst: Sendable {
    public static let bigBatch = 5
    /// A batch can turn up in parts a moment apart (Seashell notices its first
    /// file straight away and the rest just after), so what arrives within
    /// this many seconds counts together.
    public static let window: TimeInterval = 2

    private var recent: [(at: TimeInterval, count: Int)] = []

    public init() {}

    /// `count` more arrived at `time` (seconds, on a clock that doesn't jump).
    /// True when that makes a big batch, once per batch.
    public mutating func arrived(_ count: Int, at time: TimeInterval) -> Bool {
        recent.removeAll { time - $0.at > Self.window }
        let before = recent.reduce(0) { $0 + $1.count }
        recent.append((time, count))
        return before < Self.bigBatch && before + count >= Self.bigBatch
    }
}

/// What the cat has on, by the Mac's date and time: something for the month,
/// something for a special day, a nightcap late at night, and snow in winter.
public struct CatLook: Sendable, Equatable {
    /// All month long.
    public enum Month: Sendable, Equatable {
        /// A Santa hat, through December.
        case santa
        /// A small pumpkin beside its paws, through October, except on
        /// Halloween, when a jack-o'-lantern takes its place.
        case pumpkin
    }

    /// A day with something of its own.
    public enum Day: Sendable, Equatable, CaseIterable {
        /// January 1: a party blower.
        case newYear
        /// The first day of the Chinese calendar's year: a red envelope and a lantern.
        case lunarNewYear
        /// February 14: a heart balloon.
        case valentine
        /// February 29: a frog.
        case leapDay
        /// March 20: a butterfly.
        case spring
        /// April 1: a disguise.
        case aprilFools
        /// August 8, Cat Day: a crown and a fish.
        case catDay
        /// September 5, an anniversary: roses.
        case anniversary
        /// October 31: a jack-o'-lantern.
        case halloween
        /// November 1, a birthday: a party hat and a cake.
        case birthday
        /// December 24 and 25: a present.
        case christmas
        /// December 31: a sparkler.
        case newYearsEve
        /// Friday the 13th: a black cat, unless another day is on.
        case friday13
    }

    public var month: Month?
    public var day: Day?
    /// Midnight to five in the morning.
    public var isLateNight: Bool
    /// Deep winter where the Mac is: December and January, or June and July
    /// south of the equator. Snow falls on the Notes header (`NotesSnow`).
    public var snows: Bool

    public init(month: Month? = nil, day: Day? = nil, isLateNight: Bool = false, snows: Bool = false) {
        self.month = month
        self.day = day
        self.isLateNight = isLateNight
        self.snows = snows
    }

    /// Late at night, unless the day already gives it a hat (Santa's, a party
    /// hat, a crown).
    public var wearsNightcap: Bool {
        isLateNight && month != .santa && day != .birthday && day != .catDay
    }

    /// The days that celebrate each time the panel opens.
    public var celebrates: Bool { day == .birthday || day == .lunarNewYear }

    public static let lateNightEndsAt = 5

    /// `southern`: the Mac is south of the equator, by its Region (`isSouthern`).
    public static func on(_ date: Date, in timeZone: TimeZone = .current,
                          southern: Bool = isSouthern(Locale.current.region)) -> CatLook {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.month, .day, .hour, .weekday], from: date)
        let (month, day) = (parts.month ?? 0, parts.day ?? 0)
        let winter: Set<Int> = southern ? [6, 7] : [12, 1]
        var look = CatLook(isLateNight: (parts.hour ?? 12) < lateNightEndsAt, snows: winter.contains(month))
        look.month = switch month {
        case 12: .santa
        case 10 where day != 31: .pumpkin
        default: nil
        }
        look.day = switch (month, day) {
        case _ where isLunarNewYear(date, in: timeZone): .lunarNewYear
        case (1, 1): .newYear
        case (2, 14): .valentine
        case (2, 29): .leapDay
        case (3, 20): .spring
        case (4, 1): .aprilFools
        case (8, 8): .catDay
        case (9, 5): .anniversary
        case (10, 31): .halloween
        case (11, 1): .birthday
        case (12, 24), (12, 25): .christmas
        case (12, 31): .newYearsEve
        case (_, 13) where parts.weekday == 6: .friday13
        default: nil
        }
        return look
    }

    /// Whether a Region (System Settings, Language & Region) is a country or
    /// territory wholly or mostly south of the equator, where the snow comes
    /// in June and July. No Region counts as north.
    public static func isSouthern(_ region: Locale.Region?) -> Bool {
        region.map { southernRegions.contains($0.identifier) } ?? false
    }

    private static let southernRegions: Set<String> = [
        "AO", "AQ", "AR", "AS", "AU", "BI", "BO", "BR", "BV", "BW", "CC", "CD", "CK", "CL", "CX", "FJ", "FK", "GS", "HM",
        "ID", "IO", "KM", "LS", "MG", "MU", "MW", "MZ", "NA", "NC", "NF", "NR", "NU", "NZ", "PE", "PF", "PG", "PN", "PY",
        "RE", "RW", "SB", "SC", "SH", "SZ", "TF", "TK", "TL", "TO", "TV", "TZ", "UY", "VU", "WF", "WS", "YT", "ZA", "ZM", "ZW",
    ]

    /// When late night next ends (five in the morning), if it's late at night now.
    public static func lateNightEnds(after date: Date, in timeZone: TimeZone = .current) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard calendar.component(.hour, from: date) < lateNightEndsAt else { return nil }
        return calendar.date(bySettingHour: lateNightEndsAt, minute: 0, second: 0, of: date)
    }

    /// The day the Chinese calendar's year starts on.
    private static func isLunarNewYear(_ date: Date, in timeZone: TimeZone) -> Bool {
        var chinese = Calendar(identifier: .chinese)
        chinese.timeZone = timeZone
        guard let start = chinese.dateInterval(of: .year, for: date)?.start else { return false }
        return chinese.isDate(start, inSameDayAs: date)
    }
}

/// When nothing has happened for a while with the panel open, the cat grooms
/// or plays, once, at a random moment in a window that ends well before she
/// dozes off.
public enum CatIdle {
    public static let earliest: TimeInterval = 40
    public static let latest: TimeInterval = 120
    public static let dozeAfter: TimeInterval = 180

    /// Seconds into a quiet spell for the one idle move.
    public static func moment<G: RandomNumberGenerator>(using generator: inout G) -> TimeInterval {
        .random(in: earliest...latest, using: &generator)
    }

    public static func moment() -> TimeInterval {
        var generator = SystemRandomNumberGenerator()
        return moment(using: &generator)
    }
}

/// Watching a drag go by: she pounces the first time it comes within reach,
/// once a drag.
public struct CatPounce: Sendable {
    private var hasPounced = false

    public init() {}

    /// The drag is `distance` from her, and she reaches `reach`; true if she pounces now.
    public mutating func moved(distance: Double, reach: Double) -> Bool {
        guard !hasPounced, distance <= reach else { return false }
        hasPounced = true
        return true
    }

    /// The drag has gone: the next one gets a pounce too.
    public mutating func ended() {
        hasPounced = false
    }
}
